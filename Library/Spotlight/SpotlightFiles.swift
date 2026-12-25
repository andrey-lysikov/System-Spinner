//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import UniformTypeIdentifiers

struct SpotlightMetadataRecord: Sendable {
    let path: String
    let fileName: String
    let displayName: String
    let kind: String
    let size: Int64?
    let date: Date?

    init(
        path: String,
        fileName: String = "",
        displayName: String = "",
        kind: String = "",
        size: Int64? = nil,
        date: Date? = nil
    ) {
        self.path = path
        self.fileName = fileName
        self.displayName = displayName
        self.kind = kind
        self.size = size
        self.date = date
    }

    init(atPath path: String) {
        let url = URL(fileURLWithPath: path)
        let values = try? url.resourceValues(forKeys: [
            .localizedNameKey, .contentTypeKey, .fileSizeKey, .contentModificationDateKey,
        ])
        self.init(
            path: path,
            fileName: url.lastPathComponent,
            displayName: values?.localizedName ?? url.lastPathComponent,
            kind: values?.contentType?.localizedDescription ?? "",
            size: values?.fileSize.map(Int64.init),
            date: values?.contentModificationDate
        )
    }
}

enum SpotlightFileAccess {
    static func requestStandardFolders() {
        for name in ["Documents", "Desktop", "Downloads"] {
            let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(name, isDirectory: true)
            _ = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        }
    }
}

final class SpotlightFilesSource: SpotlightSearchSource {
    let source: SpotlightSource = .files

    init() {}

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        let binary = URL(fileURLWithPath: "/usr/bin/mdfind")
        var mapped: [SpotlightResult] = []
        var seen = Set<String>()
        for form in SpotlightLanguageParser.queryForms(trimmed) {
            if mapped.count >= limit { break }
            let nameOutput = try await SpotlightProcess.run(binary, Self.nameArguments(for: form), timeout: 8)
            mapped.append(contentsOf: Self.results(from: nameOutput).filter { seen.insert($0.id).inserted })
            if mapped.count < limit {
                let contentOutput = try await SpotlightProcess.run(binary, Self.contentArguments(for: form), timeout: 8)
                mapped.append(contentsOf: Self.results(from: contentOutput).filter { seen.insert($0.id).inserted })
            }
        }
        return Array(SpotlightRelevance.rank(mapped, query: trimmed).prefix(limit))
    }

    static func nameArguments(for query: String) -> [String] {
        ["-name", query]
    }

    static func contentArguments(for query: String) -> [String] {
        [query]
    }

    static func results(from output: String) -> [SpotlightResult] {
        output.split(separator: "\n").map(String.init).filter { $0.hasPrefix("/") }.map { path in
            makeResult(from: SpotlightMetadataRecord(atPath: path))
        }
    }

    static func makeResult(from record: SpotlightMetadataRecord) -> SpotlightResult {
        let url = URL(fileURLWithPath: record.path)
        let title = SpotlightFormatting.nonEmpty(record.displayName)
            ?? SpotlightFormatting.nonEmpty(record.fileName)
            ?? url.lastPathComponent
        let pathText = SpotlightFormatting.abbreviatedPath(record.path)
        let details = [
            SpotlightFormatting.nonEmpty(record.kind),
            SpotlightFormatting.byteCountString(record.size),
            SpotlightFormatting.dateTime(record.date),
        ].compactMap { $0 }
        return SpotlightResult(
            id: url.path,
            kind: .file,
            title: title,
            subtitle: pathText,
            detail: details.isEmpty ? pathText : details.joined(separator: " • "),
            date: record.date,
            url: url,
            actionURL: url,
            preview: .file(url)
        )
    }
}
