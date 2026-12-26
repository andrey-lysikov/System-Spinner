//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import EventKit
import Foundation

private struct SourceBox: Sendable {
    let kind: SpotlightSource
    let source: any SpotlightSearchSource
}

private struct SourceOutcome: Sendable {
    let source: SpotlightSource
    let results: [SpotlightResult]
    let error: String?
}

struct SpotlightOperationError: LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }
}

enum SpotlightFormatting {
    static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func clipped(_ value: String, to limit: Int) -> String {
        guard limit > 0 else { return "" }
        guard value.count > limit else { return value }
        guard limit > 1 else { return String(value.prefix(limit)) }
        return String(value.prefix(limit - 1)) + "…"
    }

    static func collapseWhitespace(_ value: String) -> String {
        value.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func escapeHTML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func escapeStructuredText(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
    }

    static func foldLine(_ line: String, limit: Int = 74) -> String {
        guard line.count > limit, limit > 1 else { return line }
        var lines: [String] = []
        var index = line.startIndex
        var isFirst = true
        while index < line.endIndex {
            let width = isFirst ? limit : limit - 1
            let next = line.index(index, offsetBy: width, limitedBy: line.endIndex) ?? line.endIndex
            let chunk = String(line[index..<next])
            lines.append(isFirst ? chunk : " " + chunk)
            isFirst = false
            index = next
        }
        return lines.joined(separator: "\r\n")
    }

    static func abbreviatedPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    static func byteCountString(_ bytes: Int64?) -> String? {
        guard let bytes, bytes >= 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func dateTime(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    static func percentEncodedQueryValue(_ value: String) -> String? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return value.addingPercentEncoding(withAllowedCharacters: allowed)
    }
}

enum SpotlightRelevance {
    static func score(title: String, subtitle: String = "", detail: String = "", query: String) -> Int {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return 0 }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var total = 0
        if title.compare(needle, options: options) == .orderedSame {
            total += 1000
        } else if title.range(of: needle, options: options).map({ $0.lowerBound == title.startIndex }) == true {
            total += 500
        } else if title.range(of: needle, options: options) != nil {
            total += 350
        }
        if subtitle.range(of: needle, options: options) != nil { total += 90 }
        if detail.range(of: needle, options: options) != nil { total += 40 }

        let words = needle.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        for word in words {
            if title.range(of: word, options: options) != nil {
                total += 30
            } else if subtitle.range(of: word, options: options) != nil {
                total += 10
            }
        }
        if total == 0 {
            let folded = SpotlightLanguageParser.foldedSearchText([title, subtitle, detail].joined(separator: " "))
            if SpotlightLanguageParser.queryForms(query).contains(where: { folded.contains($0) }) {
                total = 25
            }
        }
        return total
    }

    static func rank(_ results: [SpotlightResult], query: String) -> [SpotlightResult] {
        results.enumerated().sorted { lhs, rhs in
            let leftScore = score(title: lhs.element.title, subtitle: lhs.element.subtitle, detail: lhs.element.detail, query: query)
            let rightScore = score(title: rhs.element.title, subtitle: rhs.element.subtitle, detail: rhs.element.detail, query: query)
            if leftScore != rightScore { return leftScore > rightScore }
            let leftDate = lhs.element.date ?? .distantPast
            let rightDate = rhs.element.date ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            let titleOrder = lhs.element.title.localizedStandardCompare(rhs.element.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}

@MainActor
final class SpotlightSearchCoordinator {
    static let perSourceLimit = 5

    static let kindOrder: [SpotlightResultKind] = [
        .application, .web, .file, .contact, .event, .reminder, .note, .message,
    ]

    private let preferences: Preferences
    private let injectedSources: [any SpotlightSearchSource]?
    private let enabledOverride: Set<SpotlightSource>?

    init(preferences: Preferences = .shared) {
        self.preferences = preferences
        injectedSources = nil
        enabledOverride = nil
    }

    init(
        preferences: Preferences = .shared,
        sources: [any SpotlightSearchSource],
        enabledSources: Set<SpotlightSource>? = nil
    ) {
        self.preferences = preferences
        injectedSources = sources
        enabledOverride = enabledSources
    }

    static func enabledSources(
        files: Bool, contacts: Bool, calendar: Bool, notes: Bool, mail: Bool
    ) -> Set<SpotlightSource> {
        var enabled = Set<SpotlightSource>()
        if files { enabled.insert(.files) }
        if contacts { enabled.insert(.contacts) }
        if calendar { enabled.formUnion([.calendar, .reminders]) }
        if notes { enabled.insert(.notes) }
        if mail { enabled.insert(.mail) }
        return enabled
    }

    private var preferenceEnabledSources: Set<SpotlightSource> {
        Self.enabledSources(
            files: preferences.spotlightFilesEnabled,
            contacts: preferences.spotlightContactsEnabled,
            calendar: preferences.spotlightCalendarEnabled,
            notes: preferences.spotlightNotesEnabled,
            mail: preferences.spotlightMailEnabled
        )
    }

    private func activeSources() -> [any SpotlightSearchSource] {
        let enabled = enabledOverride ?? preferenceEnabledSources
        let candidates: [any SpotlightSearchSource]
        if let injectedSources {
            candidates = injectedSources
        } else {
            var built: [any SpotlightSearchSource] = []
            if enabled.contains(.files) { built.append(SpotlightFilesSource()) }
            if enabled.contains(.contacts) { built.append(SpotlightContactsSource()) }
            if enabled.contains(.calendar) { built.append(SpotlightCalendarSource()) }
            if enabled.contains(.reminders) { built.append(SpotlightRemindersSource()) }
            if enabled.contains(.notes) { built.append(SpotlightNotesSource()) }
            if enabled.contains(.mail) { built.append(SpotlightMailSource()) }
            return built
        }
        return candidates.filter { enabled.contains($0.source) }
    }

    func search(
        query: String, onUpdate: @escaping (SpotlightSearchBatch) -> Void = { _ in }
    ) async -> SpotlightSearchBatch {
        let original = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty, !Task.isCancelled else { return SpotlightSearchBatch() }
        let request = SpotlightLanguageParser.searchRequest(original)
        let trimmed = request.query
        guard !trimmed.isEmpty else { return SpotlightSearchBatch() }

        let availableSources = activeSources()
        let sources = request.sources.map { selected in
            availableSources.filter { selected.contains($0.source) }
        } ?? availableSources
        guard !sources.isEmpty else { return SpotlightSearchBatch() }
        return await searchSources(sources, query: trimmed, onUpdate: onUpdate)
    }

    private func searchSources(
        _ sources: [any SpotlightSearchSource], query trimmed: String,
        onUpdate: @escaping (SpotlightSearchBatch) -> Void
    ) async -> SpotlightSearchBatch {
        let limit = Self.perSourceLimit

        let boxes = sources.map { SourceBox(kind: $0.source, source: $0) }
        let outcomes: [SourceOutcome] = await withTaskGroup(of: SourceOutcome.self, returning: [SourceOutcome].self) { group in
            for box in boxes {
                group.addTask {
                    if Task.isCancelled {
                        return SourceOutcome(source: box.kind, results: [], error: nil)
                    }
                    return await Self.runSource(box.source, query: trimmed, limit: limit)
                }
            }
            var collected: [SourceOutcome] = []
            for await outcome in group {
                collected.append(outcome)
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                onUpdate(Self.makeBatch(from: collected, query: trimmed))
            }
            return collected
        }

        if Task.isCancelled { return SpotlightSearchBatch() }
        return Self.makeBatch(from: outcomes, query: trimmed)
    }

    private static func makeBatch(from outcomes: [SourceOutcome], query: String) -> SpotlightSearchBatch {
        let sourceOrder = Dictionary(uniqueKeysWithValues: SpotlightSource.allCases.enumerated().map { ($1, $0) })
        var errorMessages: [(order: Int, text: String)] = []
        for outcome in outcomes {
            if let message = SpotlightFormatting.nonEmpty(outcome.error) {
                errorMessages.append((sourceOrder[outcome.source] ?? Int.max, message))
            }
        }
        errorMessages.sort { lhs, rhs in
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.text < rhs.text
        }
        var seenErrors = Set<String>()
        let errors = errorMessages.map(\.text).filter { seenErrors.insert($0).inserted }

        let results = Self.groupAndSort(outcomes.flatMap(\.results), query: query)
        return SpotlightSearchBatch(results: results, errors: errors)
    }

    nonisolated private static func runSource(
        _ source: any SpotlightSearchSource, query: String, limit: Int
    ) async -> SourceOutcome {
        let kind = source.source
        do {
            let found = try await source.search(query: query, limit: limit)
            if Task.isCancelled { return SourceOutcome(source: kind, results: [], error: nil) }
            return SourceOutcome(source: kind, results: Array(found.prefix(limit)), error: nil)
        } catch is CancellationError {
            return SourceOutcome(source: kind, results: [], error: nil)
        } catch {
            if Task.isCancelled { return SourceOutcome(source: kind, results: [], error: nil) }
            return SourceOutcome(source: kind, results: [], error: error.localizedDescription)
        }
    }

    static func groupAndSort(_ results: [SpotlightResult], query: String) -> [SpotlightResult] {
        var seen: [SpotlightResultKind: Set<String>] = [:]
        let unique = results.filter { seen[$0.kind, default: []].insert($0.id).inserted }
        return unique.enumerated().sorted { lhs, rhs in
            let left = lhs.element
            let right = rhs.element
            let leftScore = SpotlightRelevance.score(
                title: left.title, subtitle: left.subtitle, detail: left.detail, query: query
            )
            let rightScore = SpotlightRelevance.score(
                title: right.title, subtitle: right.subtitle, detail: right.detail, query: query
            )
            if leftScore != rightScore { return leftScore > rightScore }
            let leftKind = kindOrder.firstIndex(of: left.kind) ?? kindOrder.count
            let rightKind = kindOrder.firstIndex(of: right.kind) ?? kindOrder.count
            if leftKind != rightKind { return leftKind < rightKind }
            let leftDate = left.date ?? .distantPast
            let rightDate = right.date ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            let titleOrder = left.title.localizedStandardCompare(right.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}

@MainActor
enum SpotlightPersonalActions {
    static func createNote(title: String, text: String) async throws -> String {
        guard let cleanTitle = SpotlightFormatting.nonEmpty(title) else {
            throw SpotlightOperationError(message: localizedString("Enter a title for the note."))
        }
        let html = SpotlightNotesSource.noteBodyHTML(title: cleanTitle, text: text)
        let body = """
            const N = Application('Notes');
            const account = N.defaultAccount || N.accounts[0];
            const folder = account ? (account.defaultFolder || account.folders[0]) : null;
            if (!folder) throw new Error('no available notes folder');
            folder.notes.push(N.Note({ body: \(SpotlightJXA.literal(html)) }));
            return 'OK';
            """
        let output: String
        do {
            output = try await SpotlightJXA.run(prelude: "", body, timeout: 30)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let detail = error.localizedDescription
            if detail.contains("-1743") { throw SpotlightSearchError.permissionDenied(.notes) }
            throw SpotlightOperationError(
                message: String(format: localizedString("Could not create the note: %@"), detail)
            )
        }
        try Task.checkCancellation()
        if output.hasPrefix("ERROR:") {
            if output.contains("-1743") { throw SpotlightSearchError.permissionDenied(.notes) }
            throw SpotlightOperationError(message: SpotlightJXA.failure(output, app: "Notes"))
        }
        return String(format: localizedString("Created note “%@”."), cleanTitle)
    }

    static func createEvent(title: String, start: Date, end: Date, isAllDay: Bool, calendarName: String? = nil) async throws -> String {
        guard let cleanTitle = SpotlightFormatting.nonEmpty(title) else {
            throw SpotlightOperationError(message: localizedString("Enter a title for the event."))
        }
        guard end > start else {
            throw SpotlightOperationError(message: localizedString("Event end date must be after the start date."))
        }
        guard SpotlightEventKit.hasFullAccess(.event) else {
            throw SpotlightSearchError.permissionDenied(.calendar)
        }
        let store = SpotlightEventKit.store
        let calendars = store.calendars(for: .event).filter(\.allowsContentModifications)
        let target: EKCalendar?
        if let calendarName = SpotlightFormatting.nonEmpty(calendarName) {
            target = calendars.first { $0.title.localizedCaseInsensitiveCompare(calendarName) == .orderedSame }
                ?? calendars.first { $0.title.localizedCaseInsensitiveContains(calendarName) }
            guard target != nil else {
                throw SpotlightOperationError(
                    message: String(format: localizedString("No calendar is named %@."), calendarName)
                )
            }
        } else {
            target = store.defaultCalendarForNewEvents ?? calendars.first
        }
        guard let target else {
            throw SpotlightOperationError(message: localizedString("No calendar is available for new events."))
        }

        let event = EKEvent(eventStore: store)
        event.calendar = target
        event.title = cleanTitle
        event.isAllDay = isAllDay
        if isAllDay {
            let startDay = Calendar.current.startOfDay(for: start)
            event.startDate = startDay
            event.endDate = max(Calendar.current.startOfDay(for: end), startDay.addingTimeInterval(86_400))
        } else {
            event.startDate = start
            event.endDate = end
        }

        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw SpotlightOperationError(
                message: String(format: localizedString("Could not save the event: %@"), error.localizedDescription)
            )
        }
        return String(format: localizedString("Added “%@” to %@."), cleanTitle, target.title)
    }

    static func addReminder(title: String, due: Date?) async throws -> String {
        guard let cleanTitle = SpotlightFormatting.nonEmpty(title) else {
            throw SpotlightOperationError(message: localizedString("Enter a title for the reminder."))
        }
        guard SpotlightEventKit.hasFullAccess(.reminder) else {
            throw SpotlightSearchError.permissionDenied(.reminders)
        }
        let store = SpotlightEventKit.store
        guard let target = reminderCalendar(
            default: store.defaultCalendarForNewReminders(), calendars: store.calendars(for: .reminder)
        ) else {
            throw SpotlightOperationError(message: localizedString("No reminders list is available for new reminders."))
        }

        let reminder = EKReminder(eventStore: store)
        reminder.calendar = target
        reminder.title = cleanTitle
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: due
            )
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }

        do {
            try store.save(reminder, commit: true)
        } catch {
            throw SpotlightOperationError(
                message: String(format: localizedString("Could not save the reminder: %@"), error.localizedDescription)
            )
        }
        return String(format: localizedString("Added reminder “%@”."), cleanTitle)
    }

    static func reminderCalendar(default defaultCalendar: EKCalendar?, calendars: [EKCalendar]) -> EKCalendar? {
        if let defaultCalendar, defaultCalendar.allowsContentModifications { return defaultCalendar }
        return calendars.first(where: { $0.allowsContentModifications })
    }
}
