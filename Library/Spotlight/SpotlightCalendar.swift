//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import EventKit
import Foundation

@MainActor
enum SpotlightEventKit {
    static let store = EKEventStore()

    nonisolated static func hasFullAccess(_ type: EKEntityType) -> Bool {
        EKEventStore.authorizationStatus(for: type) == .fullAccess
    }

    static func ensureAccess(_ type: EKEntityType) async -> Bool {
        if hasFullAccess(type) { return true }
        do {
            if type == .event {
                _ = try await store.requestFullAccessToEvents()
            } else {
                _ = try await store.requestFullAccessToReminders()
            }
        } catch {}
        return hasFullAccess(type)
    }
}

enum SpotlightICS {
    static func utcStamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d%02d%02dT%02d%02d%02dZ",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
            parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0
        )
    }

    static func dayStamp(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func event(
        uid: String, title: String, location: String?, notes: String?,
        start: Date, end: Date, isAllDay: Bool
    ) -> String {
        func text(_ value: String?, _ limit: Int) -> String? {
            guard let value = SpotlightFormatting.nonEmpty(value) else { return nil }
            return SpotlightFormatting.escapeStructuredText(SpotlightFormatting.clipped(value, to: limit))
        }
        var lines = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//System Spinner//Spotlight//EN",
            "CALSCALE:GREGORIAN",
            "BEGIN:VEVENT",
            "UID:\(SpotlightFormatting.escapeStructuredText(uid))",
            "DTSTAMP:\(utcStamp(Date()))",
        ]
        if isAllDay {
            let startDay = Calendar.current.startOfDay(for: start)
            let rawEndDay = Calendar.current.startOfDay(for: end)
            let endDay = rawEndDay > startDay ? rawEndDay : startDay.addingTimeInterval(86_400)
            lines.append("DTSTART;VALUE=DATE:\(dayStamp(startDay))")
            lines.append("DTEND;VALUE=DATE:\(dayStamp(endDay))")
        } else {
            lines.append("DTSTART:\(utcStamp(start))")
            lines.append("DTEND:\(utcStamp(max(end, start)))")
        }
        lines.append("SUMMARY:\(text(title, 300) ?? "")")
        if let locationLine = text(location, 500) { lines.append("LOCATION:\(locationLine)") }
        if let notesLine = text(notes, 4000) { lines.append("DESCRIPTION:\(notesLine)") }
        lines.append("END:VEVENT")
        lines.append("END:VCALENDAR")
        return lines.map { SpotlightFormatting.foldLine($0) }.joined(separator: "\r\n") + "\r\n"
    }

    static func reminder(uid: String, title: String, notes: String?, due: Date?) -> String {
        func text(_ value: String?, _ limit: Int) -> String? {
            guard let value = SpotlightFormatting.nonEmpty(value) else { return nil }
            return SpotlightFormatting.escapeStructuredText(SpotlightFormatting.clipped(value, to: limit))
        }
        var lines = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//System Spinner//Spotlight//EN",
            "CALSCALE:GREGORIAN",
            "BEGIN:VTODO",
            "UID:\(SpotlightFormatting.escapeStructuredText(uid))",
            "DTSTAMP:\(utcStamp(Date()))",
            "SUMMARY:\(text(title, 300) ?? "")",
        ]
        if let due { lines.append("DUE:\(utcStamp(due))") }
        if let notesLine = text(notes, 4000) { lines.append("DESCRIPTION:\(notesLine)") }
        lines.append("STATUS:NEEDS-ACTION")
        lines.append("END:VTODO")
        lines.append("END:VCALENDAR")
        return lines.map { SpotlightFormatting.foldLine($0) }.joined(separator: "\r\n") + "\r\n"
    }
}

struct SpotlightEventSnapshot: Sendable {
    let identifier: String
    let title: String
    let location: String
    let notes: String
    let participants: String
    let calendarTitle: String
    let start: Date
    let end: Date
    let isAllDay: Bool

    init(
        identifier: String, title: String, location: String = "", notes: String = "",
        participants: String = "", calendarTitle: String = "", start: Date, end: Date, isAllDay: Bool = false
    ) {
        self.identifier = identifier
        self.title = title
        self.location = location
        self.notes = notes
        self.participants = participants
        self.calendarTitle = calendarTitle
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
    }

    init(event: EKEvent) {
        identifier = event.calendarItemIdentifier
        title = event.title ?? ""
        location = event.location ?? ""
        notes = event.notes ?? ""
        var people = (event.attendees ?? []).compactMap { participant in
            SpotlightFormatting.nonEmpty(participant.name ?? "")
        }
        if let organizer = event.organizer,
           let name = SpotlightFormatting.nonEmpty(organizer.name ?? "")
        {
            people.append(name)
        }
        participants = people.joined(separator: ", ")
        calendarTitle = event.calendar.map(\.title) ?? ""
        start = event.startDate
        end = event.endDate ?? event.startDate
        isAllDay = event.isAllDay
    }
}

private struct SpotlightReminderFetch: @unchecked Sendable {
    let store: EKEventStore
    let predicate: NSPredicate
}

struct SpotlightReminderSnapshot: Sendable {
    let identifier: String
    let title: String
    let listTitle: String
    let notes: String
    let due: Date?
    let creationDate: Date?

    init(identifier: String, title: String, listTitle: String = "", notes: String = "", due: Date? = nil, creationDate: Date? = nil) {
        self.identifier = identifier
        self.title = title
        self.listTitle = listTitle
        self.notes = notes
        self.due = due
        self.creationDate = creationDate
    }

    init(reminder: EKReminder) {
        identifier = reminder.calendarItemIdentifier
        title = reminder.title ?? ""
        listTitle = reminder.calendar.map(\.title) ?? ""
        notes = reminder.notes ?? ""
        due = reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
        creationDate = reminder.creationDate
    }
}

final class SpotlightCalendarSource: SpotlightSearchSource {
    let source: SpotlightSource = .calendar

    init() {}

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        try await search(query: query, limit: limit, date: nil)
    }

    func search(query: String, limit: Int, date: Date?, endDate: Date? = nil) async throws -> [SpotlightResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || date != nil, limit > 0 else { return [] }
        guard SpotlightEventKit.hasFullAccess(.event) else {
            throw SpotlightSearchError.permissionDenied(.calendar)
        }
        try Task.checkCancellation()

        let now = Date()
        let calendar = Calendar.current
        let start: Date
        let end: Date
        if let date {
            start = calendar.startOfDay(for: date)
            let lastDay = calendar.startOfDay(for: endDate ?? date)
            end = calendar.date(byAdding: .day, value: 1, to: lastDay)!
        } else {
            start = calendar.date(byAdding: .year, value: -1, to: now) ?? now.addingTimeInterval(-31_536_000)
            end = calendar.date(byAdding: .year, value: 2, to: now) ?? now.addingTimeInterval(63_072_000)
        }
        let store = EKEventStore()
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))

        let reference = date ?? now
        let snapshots = events.compactMap { event -> SpotlightEventSnapshot? in
            if let date {
                let eventStart = event.startDate ?? start
                let eventEnd = event.endDate ?? eventStart
                if endDate != nil {
                    guard eventStart < end, eventEnd > start else { return nil }
                } else if !Self.overlapsDay(
                    start: eventStart, end: eventEnd, day: date, calendar: calendar
                ) { return nil }
            }
            let snapshot = SpotlightEventSnapshot(event: event)
            return trimmed.isEmpty || Self.score(snapshot: snapshot, query: trimmed) > 0 ? snapshot : nil
        }
        let matched = Self.deduplicate(snapshots, now: reference).map { snapshot in
            (
                snapshot: snapshot,
                score: Self.score(snapshot: snapshot, query: trimmed),
                proximity: abs(snapshot.start.timeIntervalSince(reference))
            )
        }

        let ordered = matched.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.proximity != rhs.proximity { return lhs.proximity < rhs.proximity }
            if lhs.snapshot.start != rhs.snapshot.start { return lhs.snapshot.start < rhs.snapshot.start }
            return lhs.snapshot.title.localizedStandardCompare(rhs.snapshot.title) == .orderedAscending
        }

        return Array(ordered.prefix(limit).map { Self.makeResult(from: $0.snapshot) })
    }

    static func score(snapshot: SpotlightEventSnapshot, query: String) -> Int {
        SpotlightRelevance.score(
            title: snapshot.title, subtitle: snapshot.location,
            detail: [snapshot.notes, snapshot.participants].joined(separator: " "), query: query
        )
    }

    static func overlapsDay(start: Date, end: Date, day: Date, calendar: Calendar = .current) -> Bool {
        let dayStart = calendar.startOfDay(for: day)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return false }
        if start == end { return start >= dayStart && start < dayEnd }
        return start < dayEnd && end > dayStart
    }

    static func mergePersonalResults(
        events: [SpotlightResult], reminders: [SpotlightResult], query: String, reference: Date, limit: Int
    ) -> [SpotlightResult] {
        let ranked = (events + reminders).sorted { lhs, rhs in
            let leftScore = SpotlightRelevance.score(
                title: lhs.title, subtitle: lhs.subtitle, detail: lhs.detail, query: query
            )
            let rightScore = SpotlightRelevance.score(
                title: rhs.title, subtitle: rhs.subtitle, detail: rhs.detail, query: query
            )
            if leftScore != rightScore { return leftScore > rightScore }
            let leftDate = lhs.date ?? .distantFuture
            let rightDate = rhs.date ?? .distantFuture
            let leftProximity = abs(leftDate.timeIntervalSince(reference))
            let rightProximity = abs(rightDate.timeIntervalSince(reference))
            if leftProximity != rightProximity { return leftProximity < rightProximity }
            if leftDate != rightDate { return leftDate < rightDate }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        return Array(ranked.prefix(limit))
    }

    static func deduplicate(_ events: [SpotlightEventSnapshot], now: Date) -> [SpotlightEventSnapshot] {
        var bySeries: [String: SpotlightEventSnapshot] = [:]
        for event in events {
            let key = event.identifier.isEmpty
                ? "\(event.title)#\(event.start.timeIntervalSince1970)"
                : event.identifier
            guard let current = bySeries[key] else {
                bySeries[key] = event
                continue
            }
            let candidateIsUpcoming = event.start >= now
            let currentIsUpcoming = current.start >= now
            if candidateIsUpcoming != currentIsUpcoming {
                bySeries[key] = candidateIsUpcoming ? event : current
            } else if candidateIsUpcoming {
                bySeries[key] = event.start < current.start ? event : current
            } else {
                bySeries[key] = event.start > current.start ? event : current
            }
        }
        return bySeries.values.sorted { $0.start < $1.start }
    }

    static func makeResult(from snapshot: SpotlightEventSnapshot) -> SpotlightResult {
        let title = SpotlightFormatting.nonEmpty(snapshot.title) ?? localizedString("Untitled event")
        let dateText = Self.dateText(start: snapshot.start, end: snapshot.end, isAllDay: snapshot.isAllDay)
        let details = [
            SpotlightFormatting.nonEmpty(snapshot.location),
            SpotlightFormatting.nonEmpty(snapshot.calendarTitle),
            SpotlightFormatting.nonEmpty(snapshot.participants),
            SpotlightFormatting.nonEmpty(snapshot.notes).map { SpotlightFormatting.clipped($0, to: 120) },
        ].compactMap { $0 }
        return SpotlightResult(
            id: "\(snapshot.identifier)#\(Int(snapshot.start.timeIntervalSince1970))",
            kind: .event,
            title: title,
            subtitle: dateText,
            detail: SpotlightFormatting.clipped(details.joined(separator: " • "), to: 260),
            date: snapshot.start,
            url: nil,
            actionURL: nil,
            preview: .calendar(
                SpotlightICS.event(
                    uid: snapshot.identifier.isEmpty ? UUID().uuidString : snapshot.identifier,
                    title: title, location: snapshot.location, notes: snapshot.notes,
                    start: snapshot.start, end: snapshot.end, isAllDay: snapshot.isAllDay
                )
            )
        )
    }

    private static func dateText(start: Date, end: Date, isAllDay: Bool) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = isAllDay ? .none : .short
        let startString = formatter.string(from: start)
        if isAllDay {
            let calendar = Calendar.current
            if calendar.isDate(start, inSameDayAs: end)
                || calendar.isDate(start, inSameDayAs: end.addingTimeInterval(-1))
            {
                return startString
            }
            return "\(startString) – \(formatter.string(from: end))"
        }
        let timeFormatter = DateFormatter()
        timeFormatter.dateStyle = .none
        timeFormatter.timeStyle = .short
        return "\(startString) – \(timeFormatter.string(from: end))"
    }

    static func eventUID(from resultID: String) -> String? {
        guard let separator = resultID.firstIndex(of: "#") else { return nil }
        let uid = String(resultID[resultID.startIndex..<separator])
        return uid.isEmpty ? nil : uid
    }

    static func showScript(uid: String) -> String {
        """
            const C = Application('Calendar');
            C.activate();
            const uid = \(SpotlightJXA.literal(uid));
            for (const calendar of C.calendars()) {
              try {
                const events = calendar.events.whose({ uid: { _equals: uid } })();
                if (events.length) {
                  C.show(events[0]);
                  return 'OK';
                }
              } catch (e) {}
            }
            return 'NONE';
            """
    }

    static func shouldRetryShow(output: String, attempt: Int) -> Bool {
        attempt == 0 && output.hasPrefix("ERROR:") && output.contains("-1728")
    }

    static func showEvent(uid: String) async throws -> Bool {
        for attempt in 0..<2 {
            let output: String
            do {
                output = try await SpotlightJXA.run(showScript(uid: uid), timeout: 10)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                throw SpotlightOperationError(message: SpotlightJXA.failure(error.localizedDescription, app: "Calendar"))
            }
            if shouldRetryShow(output: output, attempt: attempt) {
                try await Task.sleep(for: .milliseconds(350))
                continue
            }
            if output.hasPrefix("ERROR:") {
                if output.contains("-1743") { throw SpotlightSearchError.permissionDenied(.calendar) }
                throw SpotlightOperationError(message: SpotlightJXA.failure(output, app: "Calendar"))
            }
            return output.trimmingCharacters(in: .whitespacesAndNewlines) == "OK"
        }
        return false
    }
}

final class SpotlightRemindersSource: SpotlightSearchSource {
    let source: SpotlightSource = .reminders

    init() {}

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        try await search(query: query, limit: limit, date: nil)
    }

    func search(query: String, limit: Int, date: Date?, endDate: Date? = nil) async throws -> [SpotlightResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || date != nil, limit > 0 else { return [] }
        guard SpotlightEventKit.hasFullAccess(.reminder) else {
            throw SpotlightSearchError.permissionDenied(.reminders)
        }
        try Task.checkCancellation()

        let store = EKEventStore()
        let calendar = Calendar.current
        let dayStart = date.map { calendar.startOfDay(for: $0) }
        let lastDay = (endDate ?? date).map { calendar.startOfDay(for: $0) }
        let dayEnd = lastDay.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: dayStart, ending: dayEnd, calendars: nil
        )
        let snapshots = await Self.fetchSnapshots(SpotlightReminderFetch(store: store, predicate: predicate))
        let found = Self.filterSnapshots(snapshots, query: trimmed, date: date, endDate: endDate, calendar: calendar)
        try Task.checkCancellation()

        let ranked: [(snapshot: SpotlightReminderSnapshot, score: Int)] = found.map { snapshot in
            let score = SpotlightRelevance.score(
                title: snapshot.title, subtitle: snapshot.listTitle, detail: snapshot.notes, query: trimmed
            )
            return (snapshot, score)
        }.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let leftDue = lhs.snapshot.due ?? .distantFuture
            let rightDue = rhs.snapshot.due ?? .distantFuture
            if leftDue != rightDue { return leftDue < rightDue }
            return lhs.snapshot.title.localizedStandardCompare(rhs.snapshot.title) == .orderedAscending
        }

        return Array(ranked.prefix(limit).map { Self.makeResult(from: $0.snapshot) })
    }

    static func filterSnapshots(
        _ snapshots: [SpotlightReminderSnapshot], query: String, date: Date?, endDate: Date? = nil,
        calendar: Calendar = .current
    ) -> [SpotlightReminderSnapshot] {
        snapshots.filter { snapshot in
            if let date {
                guard let due = snapshot.due else { return false }
                if let endDate {
                    let start = calendar.startOfDay(for: date)
                    let lastDay = calendar.startOfDay(for: endDate)
                    guard let end = calendar.date(byAdding: .day, value: 1, to: lastDay) else { return false }
                    guard due >= start && due < end else { return false }
                } else {
                    guard calendar.isDate(due, inSameDayAs: date) else { return false }
                }
            }
            if query.isEmpty { return true }
            let text = SpotlightLanguageParser.foldedSearchText([snapshot.title, snapshot.notes].joined(separator: " "))
            return SpotlightLanguageParser.queryForms(query).contains(where: { text.contains($0) })
        }
    }

    nonisolated private static func fetchSnapshots(_ request: SpotlightReminderFetch) async -> [SpotlightReminderSnapshot] {
        await withCheckedContinuation { continuation in
            request.store.fetchReminders(matching: request.predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).map(SpotlightReminderSnapshot.init(reminder:)))
            }
        }
    }

    static func makeResult(from snapshot: SpotlightReminderSnapshot) -> SpotlightResult {
        let title = SpotlightFormatting.nonEmpty(snapshot.title) ?? localizedString("Untitled reminder")
        let dueText = SpotlightFormatting.dateTime(snapshot.due)
        let subtitle = dueText ?? (SpotlightFormatting.nonEmpty(snapshot.listTitle) ?? localizedString("Reminders"))
        let details = [
            SpotlightFormatting.nonEmpty(snapshot.listTitle),
            SpotlightFormatting.nonEmpty(snapshot.notes).map { SpotlightFormatting.clipped($0, to: 160) },
        ].compactMap { $0 }
        return SpotlightResult(
            id: snapshot.identifier,
            kind: .reminder,
            title: title,
            subtitle: subtitle,
            detail: SpotlightFormatting.clipped(details.joined(separator: " • "), to: 240),
            date: snapshot.due ?? snapshot.creationDate,
            url: URL(fileURLWithPath: "/System/Applications/Reminders.app"),
            actionURL: URL(fileURLWithPath: "/System/Applications/Reminders.app"),
            preview: .calendar(
                SpotlightICS.reminder(
                    uid: snapshot.identifier, title: title, notes: snapshot.notes, due: snapshot.due
                )
            )
        )
    }
}
