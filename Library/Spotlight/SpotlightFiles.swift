//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import UniformTypeIdentifiers

struct SpotlightMetadataRecord: Sendable {
    let path: String
    let fileName: String
    let displayName: String
    let kind: String
    let contentType: String
    let size: Int64?
    let date: Date?
    let sender: String
    let subject: String

    init(
        path: String,
        fileName: String = "",
        displayName: String = "",
        kind: String = "",
        contentType: String = "",
        size: Int64? = nil,
        date: Date? = nil,
        sender: String = "",
        subject: String = ""
    ) {
        self.path = path
        self.fileName = fileName
        self.displayName = displayName
        self.kind = kind
        self.contentType = contentType
        self.size = size
        self.date = date
        self.sender = sender
        self.subject = subject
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
            contentType: values?.contentType?.identifier ?? "",
            size: values?.fileSize.map(Int64.init),
            date: values?.contentModificationDate
        )
    }

    init(item: NSMetadataItem) {
        func string(_ key: String) -> String {
            if let value = item.value(forAttribute: key) as? String { return value }
            if let values = item.value(forAttribute: key) as? [String] { return values.joined(separator: ", ") }
            return ""
        }
        path = string(NSMetadataItemPathKey)
        fileName = string(NSMetadataItemFSNameKey)
        displayName = string(NSMetadataItemDisplayNameKey)
        kind = string(NSMetadataItemKindKey)
        contentType = string(NSMetadataItemContentTypeKey)
        size = (item.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.int64Value
        date = item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date
        sender = string(NSMetadataItemAuthorsKey)
        subject = string(NSMetadataItemTitleKey)
    }
}

@MainActor
enum SpotlightMetadataQueryRunner {
    private final class Session: @unchecked Sendable {
        let query = NSMetadataQuery()
        var observers: [NSObjectProtocol] = []
        var continuation: CheckedContinuation<[SpotlightMetadataRecord], Never>?
        var finished = false
    }

    static func run(
        predicate: NSPredicate,
        scopes: [Any] = [NSMetadataQueryLocalComputerScope],
        timeout: TimeInterval = 8,
        maxResults: Int = 200
    ) async throws -> [SpotlightMetadataRecord] {
        try Task.checkCancellation()
        let session = Session()
        session.query.predicate = predicate
        session.query.searchScopes = scopes
        session.query.sortDescriptors = [
            NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)
        ]

        let records = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<[SpotlightMetadataRecord], Never>) in
                session.continuation = continuation
                let observer = NotificationCenter.default.addObserver(
                    forName: .NSMetadataQueryDidFinishGathering,
                    object: session.query,
                    queue: .main
                ) { _ in
                    MainActor.assumeIsolated {
                        finish(session, maxResults: maxResults)
                    }
                }
                session.observers.append(observer)
                session.query.start()
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, timeout)) {
                    MainActor.assumeIsolated {
                        finish(session, maxResults: maxResults)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in
                finish(session, maxResults: 0)
            }
        }

        if Task.isCancelled { return [] }
        return records
    }

    private static func finish(_ session: Session, maxResults: Int) {
        guard !session.finished else { return }
        session.finished = true
        session.query.stop()
        for observer in session.observers {
            NotificationCenter.default.removeObserver(observer)
        }
        session.observers.removeAll()

        let records: [SpotlightMetadataRecord]
        if maxResults > 0 {
            records = session.query.results.prefix(maxResults).compactMap { object -> SpotlightMetadataRecord? in
                guard let item = object as? NSMetadataItem else { return nil }
                return SpotlightMetadataRecord(item: item)
            }
        } else {
            records = []
        }
        session.continuation?.resume(returning: records)
        session.continuation = nil
    }
}

@MainActor
enum SpotlightFileAccess {
    private static var didRequest = false

    static func requestStandardFolders() {
        guard !didRequest else { return }
        didRequest = true
        for name in ["Documents", "Desktop", "Downloads"] {
            let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(name, isDirectory: true)
            _ = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        }
    }
}

@MainActor
final class SpotlightFilesSource: SpotlightSearchSource {
    let source: SpotlightSource = .files

    init() {}

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        SpotlightFileAccess.requestStandardFolders()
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
        output.split(separator: "\n").map(String.init).filter { $0.hasPrefix("/") }.compactMap { path in
            makeResult(from: SpotlightMetadataRecord(atPath: path))
        }
    }

    static func makeResult(from record: SpotlightMetadataRecord) -> SpotlightResult? {
        guard !record.path.isEmpty else { return nil }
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
