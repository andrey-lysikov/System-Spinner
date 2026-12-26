//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation

@MainActor
final class SpotlightMailSource: SpotlightSearchSource {
    let source: SpotlightSource = .mail

    init() {}

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        try await search(query: query, limit: limit, date: nil)
    }

    func search(query: String, limit: Int, date: Date?) async throws -> [SpotlightResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || date != nil, limit > 0 else { return [] }
        let records = try await SpotlightMetadataQueryRunner.run(
            predicate: Self.predicate(for: trimmed, date: date),
            scopes: [NSMetadataQueryUserHomeScope, NSMetadataQueryLocalComputerScope],
            timeout: 8,
            maxResults: max(100, limit * 8)
        )
        let mapped = records.compactMap(Self.makeResult)
        return Array(SpotlightRelevance.rank(mapped, query: trimmed).prefix(limit))
    }

    static func predicate(for query: String, date: Date? = nil) -> NSPredicate {
        var predicates = [NSPredicate(format: "kMDItemFSName ENDSWITH[cd] %@", ".emlx")]
        if !query.isEmpty {
            predicates.append(NSPredicate(
                format: "(kMDItemAuthors CONTAINS[cd] %@) OR (kMDItemTitle CONTAINS[cd] %@) OR (kMDItemTextContent CONTAINS[cd] %@)",
                query, query, query
            ))
        }
        if let date {
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: date)
            let end = calendar.date(byAdding: .day, value: 1, to: start)!
            predicates.append(NSPredicate(format: "kMDItemContentCreationDate >= %@ AND kMDItemContentCreationDate < %@", start as NSDate, end as NSDate))
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
    }

    static func makeResult(from record: SpotlightMetadataRecord) -> SpotlightResult? {
        guard !record.path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: record.path)
        guard url.pathExtension.lowercased() == "emlx" else { return nil }

        let fallbackName = url.deletingPathExtension().lastPathComponent
        let subject = SpotlightFormatting.nonEmpty(record.subject) ?? fallbackName
        let sender = SpotlightFormatting.nonEmpty(record.sender)
        let folderPath = SpotlightFormatting.abbreviatedPath(url.deletingLastPathComponent().path)
        let details = [
            SpotlightFormatting.dateTime(record.date),
            folderPath,
        ].compactMap { $0 }

        return SpotlightResult(
            id: url.path,
            kind: .message,
            title: SpotlightFormatting.clipped(subject, to: 240),
            subtitle: sender ?? SpotlightFormatting.clipped(folderPath, to: 160),
            detail: SpotlightFormatting.clipped(details.joined(separator: " • "), to: 220),
            date: record.date,
            url: url,
            actionURL: url,
            preview: .file(url)
        )
    }
}
