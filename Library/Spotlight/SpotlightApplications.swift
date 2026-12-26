//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import Observation

struct SpotlightApplication: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    var id: String { url.path }
    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }

    init(url: URL, name: String) {
        self.url = url
        self.name = name
    }
}

@MainActor
@Observable
final class SpotlightApplicationIndex {
    private(set) var applications: [SpotlightApplication] = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(applications: [SpotlightApplication] = []) {
        self.applications = applications
    }

    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            let found = await Task.detached(priority: .utility) { Self.scan() }.value
            guard !Task.isCancelled, let self else { return }
            self.applications = found
        }
    }

    func match(_ query: String) -> (application: SpotlightApplication, completion: String)? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let folded = fold(trimmed)
        let forms = SpotlightLanguageParser.queryForms(trimmed).map { fold($0) }
        guard !folded.isEmpty else { return nil }
        let candidates = applications.compactMap { app -> (Int, SpotlightApplication)? in
            let names = [app.name] + aliases(for: app.name)
            var rank: Int?
            for name in names {
                let candidate = fold(name)
                let linguisticCandidate = SpotlightLanguageParser.foldedSearchText(name)
                for form in forms {
                    if candidate == form || linguisticCandidate == form { rank = min(rank ?? 100, 0) }
                    else if candidate.hasPrefix(form) || linguisticCandidate.hasPrefix(form) {
                        rank = min(rank ?? 100, 1)
                    } else if candidate.split(separator: " ").contains(where: { $0.hasPrefix(form) }) {
                        rank = min(rank ?? 100, 2)
                    } else if initials(of: candidate).hasPrefix(form) { rank = min(rank ?? 100, 3) }
                }
            }
            return rank.map { ($0, app) }
        }
        guard let best = candidates.sorted(by: { lhs, rhs in
            lhs.0 != rhs.0 ? lhs.0 < rhs.0 : lhs.1.name.localizedStandardCompare(rhs.1.name) == .orderedAscending
        }).first?.1 else { return nil }
        let completion = best.name.count >= trimmed.count && fold(best.name).hasPrefix(folded)
            ? String(best.name.dropFirst(trimmed.count))
            : ""
        return (best, completion)
    }

    func launch(_ application: SpotlightApplication, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: application.url, configuration: configuration) { _, error in
            Task { @MainActor in completion(error == nil) }
        }
    }

    private func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .replacingOccurrences(of: "ё", with: "е").lowercased()
    }

    private func initials(of name: String) -> String {
        name.split(separator: " ").compactMap(\.first).map(String.init).joined()
    }

    private func aliases(for name: String) -> [String] {
        Self.aliases[name] ?? []
    }

    private static let aliases: [String: [String]] = [
        "Safari": ["сафари"], "Terminal": ["терминал"], "Calculator": ["калькулятор"],
        "Calendar": ["календарь"], "Notes": ["заметки", "заметка"], "Reminders": ["напоминания", "напоминание"],
        "Mail": ["почта"], "Messages": ["сообщения"], "Music": ["музыка"], "Photos": ["фото"],
        "System Settings": ["настройки", "системные настройки", "system preferences"],
        "Visual Studio Code": ["vscode", "vs code", "код"], "Finder": ["файндер", "фаиндер"],
        "App Store": ["аппстор", "апп стор"], "Activity Monitor": ["мониторинг системы"],
        "TextEdit": ["текстовый редактор"], "Preview": ["просмотр"], "Maps": ["карты"],
    ]

    nonisolated private static func scan() -> [SpotlightApplication] {
        let manager = FileManager.default
        var roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        ]
        roots += roots.map { $0.appendingPathComponent("Utilities", isDirectory: true) }
        var result: [String: SpotlightApplication] = [:]
        for root in roots {
            guard let enumerator = manager.enumerator(
                at: root, includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator {
                guard url.pathExtension == "app" else { continue }
                let bundle = Bundle(url: url)
                let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? url.deletingPathExtension().lastPathComponent
                result[url.path] = SpotlightApplication(url: url, name: name)
                enumerator.skipDescendants()
            }
        }
        return result.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
