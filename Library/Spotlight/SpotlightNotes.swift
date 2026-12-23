//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation

struct SpotlightNoteHit: Decodable, Sendable {
    let id: String
    let title: String
    let folder: String?
    let text: String
    let date: String?
    let score: Double?
}

@MainActor
final class SpotlightNotesSource: SpotlightSearchSource {
    let source: SpotlightSource = .notes
    static let previewTextLimit = 4000

    init() {}

    static let prelude = #"""
        const LATIN = { а: 'a', б: 'b', в: 'v', г: 'g', д: 'd', е: 'e', ж: 'zh', з: 'z', и: 'i', й: 'y', к: 'k', л: 'l', м: 'm', н: 'n',
          о: 'o', п: 'p', р: 'r', с: 's', т: 't', у: 'u', ф: 'f', х: 'kh', ц: 'ts', ч: 'ch', ш: 'sh', щ: 'shch', ъ: '', ы: 'y', ь: '',
          э: 'e', ю: 'yu', я: 'ya' };
        function plain(s) { return (s || '').toLowerCase().replace(/ё/g, 'е'); }
        function latin(s) { return s.replace(/[а-я]/g, c => LATIN[c] || c); }
        function fold(s) { return latin(plain(s)); }
        function cut(q) {
          const words = plain(q).split(/[^\p{L}\p{N}]+/u).filter(w => w.length > 1);
          const long = words.filter(w => w.length > 2);
          return (long.length ? long : words).map(w => w.length >= 7 ? w.slice(0, -2) : w.length >= 5 ? w.slice(0, -1) : w);
        }
        function stems(q) { return cut(q).map(latin); }
        """#

    static func searchScript(query: String, limit: Int) -> String {
        let count = max(1, limit)
        return """
            const N = Application('Notes');
            const query = \(SpotlightJXA.literal(query));
            const want = stems(query);
            if (!want.length) return '[]';
            const collection = N.notes;
            const names = collection.name();
            const texts = collection.plaintext();
            const ids = collection.id();
            const hits = [];
            for (let i = 0; i < names.length && i < texts.length && i < ids.length; i++) {
              const name = fold(names[i] || ''), text = fold(texts[i] || '');
              const inName = want.filter(s => name.includes(s)).length;
              const score = want.filter(s => name.includes(s) || text.includes(s)).length;
              if (!score) continue;
              const lowered = (texts[i] || '').toLowerCase();
              const positions = plain(query).split(/\\s+/).filter(w => w.length > 1).map(w => lowered.indexOf(w)).filter(p => p >= 0);
              const at = positions.length ? Math.min.apply(null, positions) : 0;
              hits.push({ i: i, score: score * 3 + inName * 2, at: at });
            }
            hits.sort((a, b) => b.score - a.score || a.i - b.i);
            return JSON.stringify(hits.slice(0, \(count)).map(h => {
              try {
                const i = h.i, id = String(ids[i] || '');
                const n = collection.byId(id);
                const name = String(n.name() || names[i] || '');
                const folder = String(n.container().name() || '');
                const changed = n.modificationDate().toISOString();
                const raw = texts[i] || '';
                const from = Math.max(0, h.at - 160);
                return { id: id, title: name, folder: folder, text: raw.slice(from, from + \(Self.previewTextLimit)), date: changed, score: h.score };
              } catch (e) { return null; }
            }).filter(x => x !== null));
            """
    }

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        try Task.checkCancellation()

        let output: String
        do {
            output = try await SpotlightJXA.run(
                prelude: Self.prelude, Self.searchScript(query: trimmed, limit: limit), timeout: 25
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            let detail = error.localizedDescription
            if detail.contains("-1743") { throw SpotlightSearchError.permissionDenied(.notes) }
            throw SpotlightOperationError(message: String(format: localizedString("Notes search failed: %@"), detail))
        }
        try Task.checkCancellation()

        if output.hasPrefix("ERROR:") {
            if output.contains("-1743") { throw SpotlightSearchError.permissionDenied(.notes) }
            throw SpotlightOperationError(message: SpotlightJXA.failure(output, app: "Notes"))
        }
        let hits = try Self.parseHits(output)
        return hits.prefix(limit).map { Self.makeResult(from: $0) }
    }

    static func parseHits(_ output: String) throws -> [SpotlightNoteHit] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "NONE" || trimmed == "[]" { return [] }
        let data = Data(trimmed.utf8)
        let decoder = JSONDecoder()
        if let hits = try? decoder.decode([SpotlightNoteHit].self, from: data) { return hits }
        if trimmed.hasPrefix("\""), let inner = try? decoder.decode(String.self, from: data),
            let hits = try? decoder.decode([SpotlightNoteHit].self, from: Data(inner.utf8))
        {
            return hits
        }
        throw SpotlightOperationError(
            message: String(
                format: localizedString("Notes returned an unexpected response: %@"), String(trimmed.prefix(160))
            )
        )
    }

    static func actionURL(for identifier: String) -> URL? {
        guard let encoded = SpotlightFormatting.percentEncodedQueryValue(identifier) else { return nil }
        return URL(string: "notes://showNote?identifier=\(encoded)")
    }

    static func makeResult(from hit: SpotlightNoteHit) -> SpotlightResult {
        let title = SpotlightFormatting.nonEmpty(hit.title) ?? localizedString("Untitled note")
        let link = actionURL(for: hit.id)
        return SpotlightResult(
            id: hit.id,
            kind: .note,
            title: title,
            subtitle: SpotlightFormatting.nonEmpty(hit.folder ?? "") ?? localizedString("Notes"),
            detail: SpotlightFormatting.clipped(SpotlightFormatting.collapseWhitespace(hit.text), to: 200),
            date: parseDate(hit.date),
            url: nil,
            actionURL: link,
            preview: .html(htmlPreview(title: title, text: hit.text))
        )
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }

    static func noteBodyHTML(title: String, text: String) -> String {
        let lines = text.components(separatedBy: .newlines).map { line in
            line.isEmpty
                ? "<div><br></div>"
                : "<div>\(SpotlightFormatting.escapeHTML(line))</div>"
        }
        return "<div><h1>\(SpotlightFormatting.escapeHTML(title))</h1></div>" + lines.joined()
    }

    static func htmlPreview(title: String, text: String) -> String {
        let body = noteBodyHTML(
            title: title,
            text: SpotlightFormatting.clipped(text, to: previewTextLimit)
        )
        return """
            <!DOCTYPE html><html><head><meta charset="utf-8"><style>
            body { font: 14px -apple-system, sans-serif; margin: 16px; line-height: 1.45; color: #222; }
            h1 { font-size: 20px; margin: 0 0 10px 0; }
            </style></head><body>\(body)</body></html>
            """
    }
}
