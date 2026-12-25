//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Contacts
import EventKit
import Foundation
import Testing
@testable import System_Spinner

private final class FakeSpotlightSource: SpotlightSearchSource, @unchecked Sendable {
    let source: SpotlightSource
    var results: [SpotlightResult] = []
    var error: Error?
    var delay: Duration = .zero
    var ignoresCancellation = false
    private(set) var calls: [String] = []
    private(set) var limits: [Int] = []

    init(_ source: SpotlightSource) {
        self.source = source
    }

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        calls.append(query)
        limits.append(limit)
        if delay > .zero {
            if ignoresCancellation {
                try? await Task.sleep(for: delay)
            } else {
                try await Task.sleep(for: delay)
            }
        }
        if let error { throw error }
        return results
    }
}

@Suite("Spotlight sources")
@MainActor
struct SpotlightSourcesTests {
    private func result(id: String, kind: SpotlightResultKind, title: String, date: Date? = nil) -> SpotlightResult {
        SpotlightResult(id: id, kind: kind, title: title, date: date)
    }

    @Test("Structured text and HTML escaping handle metacharacters and newlines")
    func escapingRules() {
        let raw = "a\\b;c,d\ne\r\nf"
        #expect(SpotlightFormatting.escapeStructuredText(raw) == #"a\\b\;c\,d\ne\nf"#)
        #expect(SpotlightFormatting.escapeHTML(#"<b>&"quote"</b>"#) == "&lt;b&gt;&amp;&quot;quote&quot;&lt;/b&gt;")
        #expect(SpotlightFormatting.clipped("abcdefghij", to: 5) == "abcd…")
        #expect(SpotlightFormatting.foldLine(String(repeating: "x", count: 150)).split(separator: "\r\n").count == 3)
    }

    @Test("Contact results use identifier, addressbook URL and escaped vCard preview")
    func contactPreview() {
        let contact = CNMutableContact()
        contact.givenName = "Иван, Jr."
        contact.familyName = "Петров;Второй"
        contact.organizationName = "ACME, Inc.\nLabs"
        contact.jobTitle = "Engineer"
        contact.emailAddresses = [CNLabeledValue(label: CNLabelEmailiCloud, value: "ivan@example.com" as NSString)]
        contact.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: "+7 900 123-45-67"))]

        let item = SpotlightContactsSource.makeResult(for: contact)
        #expect(item.kind == .contact)
        #expect(item.id == contact.identifier)
        #expect(item.title == "Иван, Jr. Петров;Второй")
        #expect(item.actionURL?.scheme == "addressbook")
        #expect(item.actionURL != nil)
        guard case .vCard(let card) = item.preview else {
            Issue.record("Expected vCard preview")
            return
        }
        #expect(card.hasPrefix("BEGIN:VCARD\r\nVERSION:3.0\r\n"))
        #expect(card.hasSuffix("END:VCARD\r\n"))
        #expect(card.contains("N:Петров\\;Второй;Иван\\, Jr.;;;\r\n"))
        #expect(card.contains("ACME\\, Inc.\\nLabs"))
        #expect(card.contains("EMAIL;TYPE=INTERNET:ivan@example.com\r\n"))
        #expect(card.contains("TEL;TYPE=VOICE:+7 900 123-45-67\r\n"))
        for line in card.split(separator: "\r\n", omittingEmptySubsequences: false) {
            #expect(line.count <= 74)
        }
        #expect(!card.split(separator: "\r\n").contains(where: { $0.hasPrefix("Labs") }))
    }

    @Test("Contact query keeps the full name before linguistic fallbacks")
    func contactQueryForms() {
        let forms = SpotlightLanguageParser.queryForms("Ярослав")
        #expect(forms.first == "Ярослав")
        #expect(forms.contains("ярослав"))
        #expect(forms.contains("яросл"))
        #expect(forms.contains("yarosl"))
    }

    @Test("Long vCard fields are bounded and folded")
    func longVCardBounded() {
        let snapshot = SpotlightContactSnapshot(
            identifier: "id-1", givenName: String(repeating: "И", count: 2000),
            familyName: "Фамилия", emails: Array(repeating: "mail@example.com", count: 20)
        )
        let card = SpotlightContactsSource.vCard(from: snapshot)
        #expect(card.count < 10_000)
        #expect(card.hasSuffix("END:VCARD\r\n"))
        for line in card.split(separator: "\r\n", omittingEmptySubsequences: false) {
            #expect(line.count <= 74)
        }
    }

    @Test("Event ICS preview escapes text and Calendar show script filters by uid")
    func eventICSPReview() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let end = start.addingTimeInterval(3600)
        let snapshot = SpotlightEventSnapshot(
            identifier: "ev-1", title: "Meet, ;\\ line\nnext", location: "Room 1; 2", notes: "First\nSecond,2",
            calendarTitle: "Work", start: start, end: end, isAllDay: false
        )
        let item = SpotlightCalendarSource.makeResult(from: snapshot)
        #expect(item.kind == .event)
        #expect(item.date == start)
        #expect(item.actionURL == nil)
        #expect(item.url == nil)
        #expect(SpotlightCalendarSource.eventUID(from: item.id) == "ev-1")
        let showScript = SpotlightCalendarSource.showScript(uid: "ev-1")
        #expect(showScript.contains("Application('Calendar')"))
        #expect(showScript.contains("const uid = \(SpotlightJXA.literal("ev-1"));"))
        #expect(showScript.contains("C.show(events[0])"))
        let activation = showScript.range(of: "C.activate()")?.lowerBound
        let calendars = showScript.range(of: "C.calendars()")?.lowerBound
        #expect(activation != nil && calendars != nil && activation! < calendars!)
        guard case .calendar(let ics) = item.preview else {
            Issue.record("Expected calendar preview")
            return
        }
        #expect(ics.contains("BEGIN:VEVENT\r\n"))
        #expect(ics.contains("DTSTART:") && ics.contains("DTEND:"))
        #expect(ics.contains("SUMMARY:Meet\\, \\;\\\\ line\\nnext\r\n") || ics.contains("\r\n next\r\n"))
        #expect(ics.contains("LOCATION:Room 1\\; 2\r\n"))
        #expect(ics.contains("DESCRIPTION:First\\nSecond\\,2\r\n"))
        #expect(ics.contains("END:VEVENT\r\n") && ics.contains("END:VCALENDAR\r\n"))

        let allDay = SpotlightICS.event(
            uid: "ev-2", title: "All day", location: nil, notes: nil, start: start, end: end, isAllDay: true
        )
        #expect(allDay.contains("DTSTART;VALUE=DATE:"))
        #expect(allDay.contains("DTEND;VALUE=DATE:"))
    }

    @Test("Calendar show retries a transient missing object error once")
    func calendarShowRetriesMissingObjectOnce() {
        #expect(SpotlightCalendarSource.shouldRetryShow(output: "ERROR:-1728:Can't get every calendar", attempt: 0))
        #expect(!SpotlightCalendarSource.shouldRetryShow(output: "ERROR:-1728:Can't get every calendar", attempt: 1))
        #expect(!SpotlightCalendarSource.shouldRetryShow(output: "ERROR:-1743:Not authorized", attempt: 0))
        #expect(!SpotlightCalendarSource.shouldRetryShow(output: "NONE", attempt: 0))
    }

    @Test("Recurring events keep only the next upcoming occurrence")
    func recurringEventsDeduplicate() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshots = [-2, -1, 1, 2].map { offset in
            SpotlightEventSnapshot(
                identifier: "birthday", title: "Birthday",
                start: now.addingTimeInterval(TimeInterval(offset) * 86_400),
                end: now.addingTimeInterval(TimeInterval(offset) * 86_400 + 3600)
            )
        }
        let result = SpotlightCalendarSource.deduplicate(snapshots, now: now)
        #expect(result.count == 1)
        #expect(result.first?.start == now.addingTimeInterval(86_400))
    }

    @Test("Event participant names match inflected and transliterated queries")
    func participantRelevance() {
        let snapshot = SpotlightEventSnapshot(
            identifier: "ev-person", title: "Weekly sync", participants: "Ярослав, Yaroslav",
            start: Date(timeIntervalSince1970: 1_800_000_000),
            end: Date(timeIntervalSince1970: 1_800_003_600)
        )
        #expect(SpotlightCalendarSource.score(snapshot: snapshot, query: "ярослава") > 0)
        #expect(SpotlightRelevance.score(title: "Ярослав", query: "ярослава") > 0)
        #expect(SpotlightRelevance.score(title: "Yaroslav", query: "ярослава") > 0)
        #expect(SpotlightCalendarSource.makeResult(from: snapshot).detail.contains("Ярослав"))
    }

    @Test("Multi-day events overlap the requested day and reminders combine with events")
    func dateFilteringAndPersonalResultMerging() {
        let calendar = Calendar.current
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let dayStart = calendar.startOfDay(for: day)
        #expect(SpotlightCalendarSource.overlapsDay(
            start: dayStart.addingTimeInterval(-86_400), end: dayStart.addingTimeInterval(3_600), day: day
        ))
        #expect(!SpotlightCalendarSource.overlapsDay(
            start: dayStart.addingTimeInterval(-7_200), end: dayStart, day: day
        ))
        #expect(SpotlightCalendarSource.overlapsDay(
            start: dayStart.addingTimeInterval(3_600), end: dayStart.addingTimeInterval(3_600), day: day
        ))

        let snapshots = [
            SpotlightReminderSnapshot(identifier: "milk", title: "Buy milk", due: dayStart.addingTimeInterval(3_600)),
            SpotlightReminderSnapshot(identifier: "other", title: "Other", due: dayStart.addingTimeInterval(7_200)),
            SpotlightReminderSnapshot(identifier: "tomorrow", title: "Buy milk", due: dayStart.addingTimeInterval(90_000)),
            SpotlightReminderSnapshot(identifier: "undated", title: "Buy milk"),
        ]
        let dated = SpotlightRemindersSource.filterSnapshots(snapshots, query: "", date: day)
        #expect(Set(dated.map(\.identifier)) == ["milk", "other"])
        let matching = SpotlightRemindersSource.filterSnapshots(snapshots, query: "milk", date: day)
        #expect(matching.map(\.identifier) == ["milk"])

        let event = result(id: "event", kind: .event, title: "Team meeting", date: dayStart.addingTimeInterval(7_200))
        let reminder = result(id: "reminder", kind: .reminder, title: "Buy milk", date: dayStart.addingTimeInterval(3_600))
        let merged = SpotlightCalendarSource.mergePersonalResults(
            events: [event], reminders: [reminder], query: "", reference: dayStart, limit: 10
        )
        #expect(merged.map(\.id) == ["reminder", "event"])
        let relevant = SpotlightCalendarSource.mergePersonalResults(
            events: [event], reminders: [reminder], query: "meeting", reference: dayStart, limit: 1
        )
        #expect(relevant.map(\.id) == ["event"])
    }

    @Test("Reminder ICS preview builds VTODO")
    func reminderICSPReview() {
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        let item = SpotlightRemindersSource.makeResult(
            from: SpotlightReminderSnapshot(identifier: "rem-1", title: "Buy, milk", listTitle: "Home", due: due)
        )
        #expect(item.kind == .reminder)
        #expect(item.actionURL?.path == "/System/Applications/Reminders.app")
        guard case .calendar(let ics) = item.preview else {
            Issue.record("Expected calendar preview")
            return
        }
        #expect(ics.contains("BEGIN:VTODO\r\n"))
        #expect(ics.contains("SUMMARY:Buy\\, milk\r\n"))
        #expect(ics.contains("DUE:"))
        #expect(ics.contains("STATUS:NEEDS-ACTION\r\n"))
        #expect(ics.contains("END:VTODO\r\n"))
    }

    @Test("Notes HTML preview escapes markup and stays bounded")
    func htmlPreviewEscaping() {
        let html = SpotlightNotesSource.htmlPreview(
            title: "Title <b> & \"q\"", text: "Line <script>alert(1)</script>\nNext & line"
        )
        #expect(html.contains("<meta charset=\"utf-8\">"))
        #expect(html.contains("Title &lt;b&gt; &amp; &quot;q&quot;"))
        #expect(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        #expect(html.contains("Next &amp; line"))
        #expect(!html.contains("<script>"))
        #expect(!html.contains("<b> &"))

        let huge = String(repeating: "текст & <", count: 20_000)
        let bounded = SpotlightNotesSource.htmlPreview(title: "Huge", text: huge)
        #expect(bounded.count < 15_000)
    }

    @Test("Notes URLs, JSON hits and JXA literal keep identifiers and queries intact")
    func notesURLAndScript() throws {
        let identifier = "x-coredata://F1D2-44?foo=bar/baz"
        let url = try #require(SpotlightNotesSource.actionURL(for: identifier))
        #expect(url.scheme == "notes")
        #expect(url.host == "showNote")
        #expect(!url.absoluteString.contains("x-coredata://"))
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        #expect(components?.queryItems?.first(where: { $0.name == "identifier" })?.value == identifier)

        let json = """
            [{"id":"\(identifier)","title":"Hello","folder":"Work","text":"Some text","date":"2026-12-20T10:00:00.123Z","score":9}]
            """
        let hits = try SpotlightNotesSource.parseHits(json)
        #expect(hits.count == 1)
        let item = SpotlightNotesSource.makeResult(from: try #require(hits.first))
        #expect(item.id == identifier)
        #expect(item.actionURL == url)
        #expect(item.date != nil)
        guard case .html(let html) = item.preview else {
            Issue.record("Expected html preview")
            return
        }
        #expect(html.contains("Hello") && html.contains("Some text"))

        let query = "bad\"; throw new Error('x'); //\\n"
        let script = SpotlightNotesSource.searchScript(query: query, limit: 5)
        #expect(script.contains("const query = \(SpotlightJXA.literal(query));"))
        #expect(script.contains("const want = ["))
        #expect(script.contains("plain(names[i]"))
        #expect(SpotlightJXA.literal(query) != query)
    }

    @Test("Mail results collapse duplicate message IDs")
    func mailResultsCollapseDuplicateMessageIDs() {
        let hits = [
            SpotlightMailHit(id: "123", subject: "First", sender: "Alice", mailbox: "Inbox", date: nil),
            SpotlightMailHit(id: "123", subject: "Duplicate", sender: "Alice", mailbox: "Archive", date: nil),
            SpotlightMailHit(id: "124", subject: "Second", sender: "Bob", mailbox: "Inbox", date: nil),
        ]

        let results = SpotlightMailSource.makeResults(from: hits)
        #expect(results.map(\.id) == ["123", "124"])
        #expect(results.map(\.title) == ["First", "Second"])
        let panelIDs = results.map { SpotlightPanelItem.result($0).id }
        #expect(Set(panelIDs).count == panelIDs.count)
    }

    @Test("File metadata mapping and Mail JXA filters and mapping")
    func fileAndMailMapping() throws {
        #expect(SpotlightFilesSource.nameArguments(for: "re\"port") == ["-name", "re\"port"])
        #expect(SpotlightFilesSource.contentArguments(for: "re\"port") == ["re\"port"])
        let parsed = SpotlightFilesSource.results(from: "2026-12-23 mdfind[1:2] [UserQueryParser] Loading keywords\n/Users/test/Documents/Report.swift")
        #expect(parsed.count == 1)
        #expect(parsed.first?.url?.path == "/Users/test/Documents/Report.swift")

        let mailScript = SpotlightMailSource.searchScript(query: "alice", limit: 10, date: nil)
        #expect(mailScript.contains("Application('Mail')"))
        #expect(mailScript.contains("const query = \(SpotlightJXA.literal("alice"));"))
        #expect(mailScript.contains("sender: { _contains"))
        #expect(mailScript.contains("subject: { _contains"))
        #expect(mailScript.contains("const want = ["))
        #expect(mailScript.contains("alic"))
        #expect(!SpotlightJXA.textPrelude.contains("searchStems"))
        #expect(mailScript.contains("const roots = M.mailboxes();"))
        #expect(mailScript.contains("const accounts = M.accounts();"))
        #expect(mailScript.contains("account.mailboxes()"))
        #expect(!mailScript.contains("try { roots ="))
        #expect(mailScript.contains("mailbox.messages.whose(filter)"))
        #expect(mailScript.contains("matches.at(source.index)"))
        #expect(mailScript.contains("sources.push"))
        #expect(mailScript.contains("const WANT = 10;"))
        #expect(mailScript.contains("const COUNT_ONLY = false;"))
        #expect(mailScript.contains("hits.length < WANT"))
        #expect(mailScript.contains("SKIPPED_ROOTS"))
        #expect(!mailScript.contains("whose(filter)()"))
        #expect(mailScript.contains("hits.slice(0, WANT)"))
        #expect(!mailScript.contains("dateCond = {"))
        let countMail = SpotlightMailSource.searchScript(query: "alice", limit: 10, date: nil, countOnly: true)
        #expect(countMail.contains("const COUNT_ONLY = true;"))
        #expect(countMail.contains("total += matches.length"))
        let datedMail = SpotlightMailSource.searchScript(query: "Отчёт", limit: 10, date: Date())
        #expect(datedMail.contains("dateCond = {"))
        #expect(datedMail.contains("dateReceived"))
        #expect(datedMail.contains("_and: [textFilter, dateCond]"))
        #expect(datedMail.contains("_or: terms"))
        let rangeStart = Date(timeIntervalSince1970: 1_700_000_000)
        let rangeEnd = Date(timeIntervalSince1970: 1_700_500_000)
        let rangedMail = SpotlightMailSource.searchScript(
            query: "", limit: 5, date: rangeStart, endDate: rangeEnd
        )
        let firstDay = Calendar.current.startOfDay(for: rangeStart)
        let lastDay = Calendar.current.startOfDay(for: rangeEnd)
        let nextDay = try #require(Calendar.current.date(byAdding: .day, value: 1, to: lastDay))
        #expect(rangedMail.contains(String(Int(firstDay.timeIntervalSince1970 * 1000))))
        #expect(rangedMail.contains(String(Int(nextDay.timeIntervalSince1970 * 1000))))
        #expect(rangedMail.contains("filter ? mailbox.messages.whose(filter) : mailbox.messages"))

        for application in ["Mail", "Notes", "Terminal"] {
            let probe = SpotlightPermissions.automationProbeScript(application: application)
            #expect(probe.contains("Application(\(SpotlightJXA.literal(application)))"))
            #expect(probe.contains("target.name()"))
        }

        let openMail = try #require(SpotlightMailSource.openScript(id: "123"))
        #expect(openMail.contains("const wanted = 123;"))
        #expect(openMail.contains("M.open(found[0])"))
        #expect(openMail.contains("M.activate()"))
        #expect(openMail.contains("M.accounts()"))
        #expect(openMail.contains("account.mailboxes()"))
        #expect(SpotlightMailSource.openScript(id: "not-a-message") == nil)

        let home = NSHomeDirectory()
        let filePath = home + "/Documents/report.pdf"
        let fileRecord = SpotlightMetadataRecord(
            path: filePath, fileName: "report.pdf", displayName: "Report", kind: "PDF Document",
            size: 2048, date: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let fileItem = SpotlightFilesSource.makeResult(from: fileRecord)
        #expect(fileItem.kind == .file)
        #expect(fileItem.title == "Report")
        #expect(fileItem.subtitle == "~/Documents/report.pdf")
        #expect(fileItem.detail.contains("PDF Document"))
        #expect(fileItem.url?.isFileURL == true)
        #expect(fileItem.actionURL == fileItem.url)
        #expect(fileItem.preview == fileItem.url.map { .file($0) })

        let mailDate = Date(timeIntervalSince1970: 1_700_000_500)
        let batchJSON = #"{"total": 42, "hits": [{"id": "m1", "subject": "Quarterly report", "sender": "Alice <alice@example.com>", "mailbox": "Inbox", "date": "2023-11-14T22:21:40Z"}]}"#
        let batch = try SpotlightMailSource.parseBatch(batchJSON)
        #expect(batch.total == 42)
        #expect(batch.hits.count == 1)
        #expect(try SpotlightMailSource.parseBatch("[]").total == 0)
        let mailItem = SpotlightMailSource.makeResult(from: batch.hits[0])
        #expect(mailItem.kind == .message)
        #expect(mailItem.title == "Quarterly report")
        #expect(mailItem.subtitle == "Alice <alice@example.com>")
        #expect(mailItem.date == mailDate)
        #expect(mailItem.url == nil)
        #expect(mailItem.actionURL == nil)
        guard case .html(let mailHTML) = mailItem.preview else {
            Issue.record("Expected html preview")
            return
        }
        #expect(mailHTML.contains("Quarterly report") && mailHTML.contains("Inbox"))
    }

    @Test("Relevance and coordinator ranking are weighted and stable")
    func relevanceAndGrouping() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(SpotlightRelevance.score(title: "Shopping", query: "shopping")
            > SpotlightRelevance.score(title: "Shopping list", query: "shopping"))
        #expect(SpotlightRelevance.score(title: "My shopping list", query: "shopping")
            > SpotlightRelevance.score(title: "Notes", detail: "shopping", query: "shopping"))

        let input = [
            result(id: "n1", kind: .note, title: "Other"),
            result(id: "f1", kind: .file, title: "shopping file", date: now.addingTimeInterval(-100)),
            result(id: "n2", kind: .note, title: "Shopping list"),
            result(id: "n3", kind: .note, title: "shopping"),
            result(id: "f2", kind: .file, title: "shopping file", date: now),
            result(id: "n3", kind: .note, title: "shopping"),
        ]
        let grouped = SpotlightSearchCoordinator.groupAndSort(input, query: "shopping")
        #expect(grouped.map(\.id) == ["n3", "f2", "f1", "n2", "n1"])
        let notes = grouped.filter { $0.kind == .note }.map(\.id)
        #expect(notes.first == "n3")
        let files = grouped.filter { $0.kind == .file }
        #expect(files.count == 2)
        #expect(files.first?.date == now)
        #expect(grouped.filter { $0.id == "n3" }.count == 1)
    }

    @Test("Filename matches remain visible beside personal results")
    func filenameMatchesRemainVisible() {
        let input = [
            result(id: "contact", kind: .contact, title: "Тимур Абакумов"),
            result(id: "event-1", kind: .event, title: "Планы по работам"),
            result(id: "event-2", kind: .event, title: "Демо"),
            result(id: "event-3", kind: .event, title: "Встреча"),
            result(id: "2024", kind: .file, title: "АБ Личный кабинет B2B 2024"),
            result(id: "2025", kind: .file, title: "АБ Личный кабинет B2B 2025"),
            result(id: "2026", kind: .file, title: "АБ Личный кабинет B2B 2026"),
        ]

        let sorted = SpotlightSearchCoordinator.groupAndSort(input, query: "АБ личный")
        let visible = SpotlightViewModel.mergedSearchItems(
            leadingItems: [], currentItems: [], results: sorted, query: "АБ личный"
        )
        #expect(Array(visible.map(\.id).prefix(3)) == [
            "result:file:2024", "result:file:2025", "result:file:2026",
        ])

        let exactContact = result(id: "exact", kind: .contact, title: "АБ личный")
        let weighted = SpotlightSearchCoordinator.groupAndSort(
            [input[4], exactContact], query: "АБ личный"
        )
        #expect(weighted.map(\.id) == ["exact", "2024"])
    }

    @Test("Unified linguistic parsing routes and cleans domain queries")
    func unifiedDomainQueries() async {
        let requests = [
            ("Найди заметки про квартальный отчет", SpotlightSource.notes, "квартальный отчет"),
            ("Покажи напоминания про молоко", SpotlightSource.reminders, "молоко"),
            ("Контакт Ярослава", SpotlightSource.contacts, "Ярослава"),
            ("Files about quarterly report", SpotlightSource.files, "quarterly report"),
        ]
        for (input, source, expectedQuery) in requests {
            let request = SpotlightLanguageParser.searchRequest(input)
            #expect(request.primarySource == source, "Input: \(input)")
            #expect(request.query == expectedQuery, "Input: \(input)")
        }

        let notes = FakeSpotlightSource(.notes)
        notes.results = [result(id: "n1", kind: .note, title: "Quarterly report")]
        let files = FakeSpotlightSource(.files)
        let coordinator = SpotlightSearchCoordinator(
            sources: [notes, files], enabledSources: [.notes, .files]
        )
        _ = await coordinator.search(query: "Найди заметки про квартальный отчет")
        #expect(notes.calls == ["квартальный отчет"])
        #expect(files.calls.isEmpty)
    }

    @Test("Coordinator maps preference flags to personal source categories")
    func enabledSourceMapping() {
        #expect(SpotlightSearchCoordinator.enabledSources(files: false, contacts: false, calendar: false, notes: false, mail: false).isEmpty)
        #expect(SpotlightSearchCoordinator.enabledSources(files: false, contacts: false, calendar: true, notes: false, mail: false) == [.calendar, .reminders])
        #expect(
            SpotlightSearchCoordinator.enabledSources(files: true, contacts: true, calendar: true, notes: true, mail: true)
                == Set(SpotlightSource.allCases)
        )
    }

    @Test("Coordinator publishes cumulative results as sources finish")
    func incrementalSourceResults() async {
        let files = FakeSpotlightSource(.files)
        files.results = [result(id: "file", kind: .file, title: "report")]
        let notes = FakeSpotlightSource(.notes)
        notes.delay = .milliseconds(100)
        notes.results = [result(id: "note", kind: .note, title: "Other report")]
        let coordinator = SpotlightSearchCoordinator(
            sources: [notes, files], enabledSources: [.notes, .files]
        )
        var updates: [[String]] = []

        let batch = await coordinator.search(query: "report") { update in
            updates.append(update.results.map(\.id))
        }

        #expect(updates.first == ["file"])
        #expect(updates.count == 2)
        #expect(batch.results.map(\.id) == ["file", "note"])
    }

    @Test("Single-word person searches include the remaining enabled sources")
    func prioritizedPersonSearch() async {
        let contacts = FakeSpotlightSource(.contacts)
        contacts.results = [result(id: "c1", kind: .contact, title: "Налетов")]
        let calendar = FakeSpotlightSource(.calendar)
        calendar.results = [result(id: "e1", kind: .event, title: "Встреча с Налетовым")]
        let files = FakeSpotlightSource(.files)
        let mail = FakeSpotlightSource(.mail)
        let coordinator = SpotlightSearchCoordinator(
            sources: [files, mail, contacts, calendar],
            enabledSources: [.files, .mail, .contacts, .calendar]
        )
        let batch = await coordinator.search(query: "Налетов")
        #expect(batch.results.map(\.id) == ["c1", "e1"])
        #expect(files.calls == ["Налетов"])
        #expect(mail.calls == ["Налетов"])
    }

    @Test("Coordinator skips disabled categories, enforces limit 5 and isolates errors")
    func coordinatorDisabledAndErrors() async {
        let files = FakeSpotlightSource(.files)
        files.results = (0..<12).map { result(id: "f\($0)", kind: .file, title: "File \($0)") }
        let contacts = FakeSpotlightSource(.contacts)
        contacts.error = SpotlightSearchError.permissionDenied(.contacts)
        let mail = FakeSpotlightSource(.mail)
        mail.error = SpotlightSearchError.permissionDenied(.mail)
        mail.delay = .milliseconds(5)
        contacts.delay = .milliseconds(20)
        let notes = FakeSpotlightSource(.notes)
        notes.results = [result(id: "n1", kind: .note, title: "Note")]

        let filesOnly = SpotlightSearchCoordinator(
            sources: [files, contacts, notes], enabledSources: [.files]
        )
        let batch = await filesOnly.search(query: "report")
        #expect(batch.results.count == 5)
        #expect(batch.results.allSatisfy { $0.kind == .file })
        #expect(batch.errors.isEmpty)
        #expect(files.limits == [5])
        #expect(contacts.calls.isEmpty)
        #expect(notes.calls.isEmpty)

        let noneEnabled = SpotlightSearchCoordinator(sources: [files, contacts], enabledSources: [])
        let emptyBatch = await noneEnabled.search(query: "report")
        #expect(emptyBatch.results.isEmpty)
        #expect(files.calls.count == 1)

        let withErrors = SpotlightSearchCoordinator(
            sources: [mail, files, contacts], enabledSources: [.mail, .files, .contacts]
        )
        let errorBatch = await withErrors.search(query: "report")
        #expect(errorBatch.results.count == 5)
        #expect(errorBatch.errors.count == 2)
        #expect(errorBatch.errors.first == SpotlightSearchError.permissionDenied(.contacts).localizedDescription)
        #expect(errorBatch.errors.last == SpotlightSearchError.permissionDenied(.mail).localizedDescription)
        #expect(files.calls.count == 2)

        let blankBatch = await withErrors.search(query: "   \n ")
        #expect(blankBatch.results.isEmpty)
        #expect(blankBatch.errors.isEmpty)
        #expect(files.calls.count == 2)
    }

    @Test("Cancelled coordinator searches never deliver stale results")
    func coordinatorCancellation() async {
        let slow = FakeSpotlightSource(.notes)
        slow.delay = .seconds(5)
        slow.results = [result(id: "slow", kind: .note, title: "Slow")]
        let stubborn = FakeSpotlightSource(.files)
        stubborn.delay = .milliseconds(80)
        stubborn.ignoresCancellation = true
        stubborn.results = [result(id: "stubborn", kind: .file, title: "Stubborn")]

        let coordinator = SpotlightSearchCoordinator(
            sources: [slow, stubborn], enabledSources: [.notes, .files]
        )
        let task = Task { await coordinator.search(query: "slow") }
        try? await Task.sleep(for: .milliseconds(30))
        task.cancel()
        let start = ContinuousClock.now
        let batch = await task.value
        let elapsed = ContinuousClock.now - start

        #expect(batch.results.isEmpty)
        #expect(batch.errors.isEmpty)
        #expect(elapsed < .seconds(2))
    }

    @Test("Reminder filtering uses the same linguistic forms before ranking")
    func reminderLinguisticFiltering() {
        let snapshots = [
            SpotlightReminderSnapshot(identifier: "r1", title: "Позвонить Ярославу"),
            SpotlightReminderSnapshot(identifier: "r2", title: "Купить молоко"),
        ]
        #expect(SpotlightRemindersSource.filterSnapshots(snapshots, query: "ярослава", date: nil).map(\.identifier) == ["r1"])
        #expect(SpotlightRemindersSource.filterSnapshots(snapshots, query: "молока", date: nil).map(\.identifier) == ["r2"])
    }

    @Test("Personal action validation fails locally before requesting access")
    func personalActionValidation() async {
        let badNote = await #expect(throws: SpotlightOperationError.self) {
            try await SpotlightPersonalActions.createNote(title: "   ", text: "body")
        }
        #expect(badNote?.errorDescription?.isEmpty == false)

        let badEvent = await #expect(throws: SpotlightOperationError.self) {
            let start = Date()
            return try await SpotlightPersonalActions.createEvent(
                title: "Event", start: start, end: start.addingTimeInterval(-60), isAllDay: false
            )
        }
        #expect(badEvent?.errorDescription?.isEmpty == false)

        let badReminder = await #expect(throws: SpotlightOperationError.self) {
            try await SpotlightPersonalActions.addReminder(title: "", due: nil)
        }
        #expect(badReminder?.errorDescription?.isEmpty == false)
    }

    @Test("Reminder callbacks safely arrive on the EventKit queue")
    func reminderCallbackIsolation() async throws {
        guard SpotlightEventKit.hasFullAccess(.reminder) else { return }
        _ = try await SpotlightRemindersSource().search(query: "test", limit: 1)
    }

    @Test("New reminders fall back to the first writable list")
    func reminderCalendarFallback() {
        let store = EKEventStore()
        let writable = EKCalendar(for: .reminder, eventStore: store)
        #expect(SpotlightPersonalActions.reminderCalendar(default: nil, calendars: [writable]) === writable)
        #expect(SpotlightPersonalActions.reminderCalendar(default: writable, calendars: []) === writable)
        #expect(SpotlightPersonalActions.reminderCalendar(default: nil, calendars: []) == nil)
    }
}
