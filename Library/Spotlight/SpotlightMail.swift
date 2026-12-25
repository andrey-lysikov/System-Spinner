//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation

struct SpotlightMailHit: Decodable, Sendable {
    let id: String
    let subject: String
    let sender: String
    let mailbox: String?
    let date: String?
}

private struct SpotlightMailPayload: Decodable {
    let total: Int
    let hits: [SpotlightMailHit]
}

struct SpotlightMailBatch: Sendable {
    let total: Int
    let hits: [SpotlightMailHit]
}

final class SpotlightMailSource: SpotlightSearchSource {
    let source: SpotlightSource = .mail
    nonisolated static let detailFetchLimit = 200

    init() {}

    static func searchScript(
        query: String, limit: Int, date: Date?, endDate: Date? = nil, countOnly: Bool = false
    ) -> String {
        let count = max(1, min(limit, detailFetchLimit))
        var dateBound = ""
        if let date {
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: date)
            let lastDay = calendar.startOfDay(for: endDate ?? date)
            let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
            dateBound = """
                dateCond = { dateReceived: { _greaterThanOrEqualTo: new Date(\(Int(start.timeIntervalSince1970 * 1000))),
                  _lessThan: new Date(\(Int(end.timeIntervalSince1970 * 1000))) } };
                """
        }
        return """
            const M = Application('Mail');
            const query = \(SpotlightJXA.literal(query));
            const want = \(SpotlightJXA.literal(SpotlightLanguageParser.queryForms(query)));
            const terms = [];
            for (const s of want) {
              terms.push({ sender: { _contains: s } }, { subject: { _contains: s } });
            }
            let dateCond = null;
            \(dateBound)
            const filter = (() => {
              const textFilter = terms.length === 1 ? terms[0] : terms.length ? { _or: terms } : null;
              if (textFilter && dateCond) return { _and: [textFilter, dateCond] };
              return textFilter || dateCond;
            })();
            const COUNT_ONLY = \(countOnly ? "true" : "false");
            const WANT = \(count);
            const sources = [];
            const hits = [];
            let total = 0;
            function visit(mailbox, name, depth) {
              const matches = filter ? mailbox.messages.whose(filter) : mailbox.messages;
              if (COUNT_ONLY) {
                total += matches.length;
              } else {
                sources.push({ matches: matches, index: 0, name: name, message: null, date: '' });
              }
              if (depth < 4) {
                const children = mailbox.mailboxes();
                for (const child of children) {
                  let childName = '';
                  try { childName = String(child.name() || ''); } catch (e) {}
                  visit(child, childName, depth + 1);
                }
              }
            }
            function readHead(source) {
              source.message = null;
              source.date = '';
              try {
                const message = source.matches.at(source.index);
                const received = message.dateReceived();
                source.message = message;
                source.date = received ? new Date(received).toISOString() : '';
              } catch (e) {}
            }
            const SKIPPED_ROOTS = ['journal', 'журнал', 'conversation history', 'rss feeds', 'conflicts',
              'local failures', 'server failures', 'sync issues', 'tasks', 'notes', 'заметки'];
            function skippedRoot(name) { return SKIPPED_ROOTS.includes(String(name || '').toLowerCase()); }
            const roots = M.mailboxes();
            for (const root of roots) {
              let rootName = '';
              try { rootName = String(root.name() || ''); } catch (e) {}
              if (!skippedRoot(rootName)) visit(root, rootName, 0);
            }
            const accounts = M.accounts();
            for (const account of accounts) {
              let accountName = '';
              try { accountName = String(account.name() || ''); } catch (e) {}
              for (const root of account.mailboxes()) {
                let rootName = '';
                try { rootName = String(root.name() || ''); } catch (e) {}
                if (!skippedRoot(rootName)) visit(root, accountName + '/' + rootName, 0);
              }
            }
            if (!COUNT_ONLY) {
              for (const source of sources) readHead(source);
              while (hits.length < WANT) {
                let best = null;
                for (const source of sources) {
                  if (source.message && (!best || source.date > best.date)) best = source;
                }
                if (!best) break;
                try {
                  let msgId = '';
                  try { msgId = String(best.message.id() || ''); } catch (e) {}
                  hits.push({
                    id: msgId,
                    subject: String(best.message.subject() || ''),
                    sender: String(best.message.sender() || ''),
                    mailbox: best.name,
                    date: best.date || null
                  });
                } catch (e) {}
                best.index += 1;
                readHead(best);
              }
            }
            return JSON.stringify({ total: total, hits: hits.slice(0, WANT) });
            """
    }

    static func openScript(id: String) -> String? {
        guard let messageID = Int(id) else { return nil }
        return """
            const M = Application('Mail');
            const wanted = \(messageID);
            function visit(mailbox, depth) {
              const found = mailbox.messages.whose({ id: { _equals: wanted } })();
              if (found.length) {
                M.activate();
                M.open(found[0]);
                return true;
              }
              if (depth < 4) {
                for (const child of mailbox.mailboxes()) {
                  if (visit(child, depth + 1)) return true;
                }
              }
              return false;
            }
            for (const root of M.mailboxes()) {
              if (visit(root, 0)) return 'OK';
            }
            for (const account of M.accounts()) {
              for (const root of account.mailboxes()) {
                if (visit(root, 0)) return 'OK';
              }
            }
            return 'NONE';
            """
    }

    static func openMessage(id: String) async throws -> Bool {
        guard let script = openScript(id: id) else { return false }
        let output: String
        do {
            output = try await SpotlightJXA.run(script, timeout: 10)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw SpotlightOperationError(message: SpotlightJXA.failure(error.localizedDescription, app: "Mail"))
        }
        if output.hasPrefix("ERROR:") {
            throw SpotlightOperationError(message: SpotlightJXA.failure(output, app: "Mail"))
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines) == "OK"
    }

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        try await search(query: query, limit: limit, date: nil)
    }

    func search(query: String, limit: Int, date: Date?) async throws -> [SpotlightResult] {
        guard limit > 0 else { return [] }
        let batch = try await searchMail(query: query, date: date, limit: limit)
        return Array(Self.makeResults(from: batch.hits).prefix(limit))
    }

    func searchMail(
        query: String, date: Date?, endDate: Date? = nil,
        limit: Int = SpotlightMailSource.detailFetchLimit,
        countOnly: Bool = false, allowEmptyQuery: Bool = false
    ) async throws -> SpotlightMailBatch {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || date != nil || allowEmptyQuery else {
            return SpotlightMailBatch(total: 0, hits: [])
        }
        try Task.checkCancellation()

        let output: String
        do {
            output = try await SpotlightJXA.run(
                prelude: SpotlightJXA.textPrelude,
                Self.searchScript(query: trimmed, limit: limit, date: date, endDate: endDate, countOnly: countOnly),
                timeout: 90
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw SpotlightOperationError(message: SpotlightJXA.failure(error.localizedDescription, app: "Mail"))
        }
        try Task.checkCancellation()

        if output.hasPrefix("ERROR:") {
            throw SpotlightOperationError(message: SpotlightJXA.failure(output, app: "Mail"))
        }
        return try Self.parseBatch(output)
    }

    static func parseBatch(_ output: String) throws -> SpotlightMailBatch {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "NONE" || trimmed == "[]" {
            return SpotlightMailBatch(total: 0, hits: [])
        }
        let decoder = JSONDecoder()
        let data = Data(trimmed.utf8)
        if let payload = try? decoder.decode(SpotlightMailPayload.self, from: data) {
            return SpotlightMailBatch(total: payload.total, hits: payload.hits)
        }
        if trimmed.hasPrefix("\""), let inner = try? decoder.decode(String.self, from: data),
            let payload = try? decoder.decode(SpotlightMailPayload.self, from: Data(inner.utf8))
        {
            return SpotlightMailBatch(total: payload.total, hits: payload.hits)
        }
        throw SpotlightOperationError(message: SpotlightJXA.failure(output, app: "Mail"))
    }

    static func makeResults(from hits: [SpotlightMailHit]) -> [SpotlightResult] {
        var seen = Set<String>()
        return hits.compactMap { hit in
            let result = makeResult(from: hit)
            guard seen.insert(result.id).inserted else { return nil }
            return result
        }
    }

    static func makeResult(from hit: SpotlightMailHit) -> SpotlightResult {
        let date = parseDate(hit.date)
        let sender = SpotlightFormatting.nonEmpty(hit.sender)
        let mailbox = SpotlightFormatting.nonEmpty(hit.mailbox ?? "")
        let subject = SpotlightFormatting.nonEmpty(hit.subject) ?? sender ?? mailbox ?? localizedString("Mail")
        let detailParts = [date.flatMap { SpotlightFormatting.dateTime($0) }, mailbox].compactMap { $0 }
        return SpotlightResult(
            id: hit.id.isEmpty ? UUID().uuidString : hit.id,
            kind: .message,
            title: SpotlightFormatting.clipped(subject, to: 240),
            subtitle: SpotlightFormatting.clipped(sender ?? mailbox ?? "", to: 160),
            detail: SpotlightFormatting.clipped(detailParts.joined(separator: " • "), to: 220),
            date: date,
            url: nil,
            actionURL: nil,
            preview: .html(htmlPreview(title: subject, sender: sender, date: date, mailbox: mailbox))
        )
    }

    static func htmlPreview(title: String, sender: String?, date: Date?, mailbox: String?) -> String {
        let meta = [sender, mailbox, date.flatMap { SpotlightFormatting.dateTime($0) }]
            .compactMap { $0 }
            .joined(separator: " • ")
        let metaLine = meta.isEmpty ? "" : "<p>\(SpotlightFormatting.escapeHTML(meta))</p>"
        return """
            <!DOCTYPE html><html><head><meta charset="utf-8"><style>
            body { font: 14px -apple-system, sans-serif; margin: 16px; line-height: 1.45; color: #222; }
            h1 { font-size: 20px; margin: 0 0 6px 0; }
            p { margin: 0; color: #555; }
            </style></head><body><h1>\(SpotlightFormatting.escapeHTML(title))</h1>\(metaLine)</body></html>
            """
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }
}