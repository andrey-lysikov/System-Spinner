//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Carbon.HIToolbox
import Foundation

enum SpotlightHotkeyChoice: String, CaseIterable, Sendable {
    case control
    case command

    var keyCode: UInt32 { UInt32(kVK_Space) }

    var carbonModifiers: UInt32 {
        switch self {
        case .control: UInt32(controlKey)
        case .command: UInt32(cmdKey)
        }
    }

    var title: String {
        switch self {
        case .control: localizedString("Use Control+Space")
        case .command: localizedString("Use Command+Space")
        }
    }
}

enum SpotlightResultKind: String, Sendable {
    case application
    case file
    case contact
    case event
    case reminder
    case note
    case message
    case web
}

enum SpotlightPreview: Equatable, Hashable, Sendable {
    case file(URL)
    case html(String)
    case text(String)
    case vCard(String)
    case calendar(String)
}

struct SpotlightResult: Identifiable, Hashable, Sendable {
    let id: String
    let kind: SpotlightResultKind
    let title: String
    let subtitle: String
    let detail: String
    let date: Date?
    let url: URL?
    let actionURL: URL?
    let preview: SpotlightPreview?

    init(
        id: String,
        kind: SpotlightResultKind,
        title: String,
        subtitle: String = "",
        detail: String = "",
        date: Date? = nil,
        url: URL? = nil,
        actionURL: URL? = nil,
        preview: SpotlightPreview? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
        self.date = date
        self.url = url
        self.actionURL = actionURL
        self.preview = preview
    }
}

enum SpotlightSource: String, CaseIterable, Sendable {
    case files
    case contacts
    case calendar
    case reminders
    case notes
    case mail
}

enum SpotlightSearchError: LocalizedError {
    case permissionDenied(SpotlightSource)
    case unavailable(SpotlightSource)

    var errorDescription: String? {
        switch self {
        case .permissionDenied(let source):
            String(format: localizedString("Allow access to %@ in Privacy & Security, then search again."), source.title)
        case .unavailable(let source):
            String(format: localizedString("%@ is currently unavailable."), source.title)
        }
    }
}

extension SpotlightSource {
    var title: String {
        switch self {
        case .files: localizedString("Files")
        case .contacts: localizedString("Contacts")
        case .calendar: localizedString("Calendar")
        case .reminders: localizedString("Reminders")
        case .notes: localizedString("Notes")
        case .mail: localizedString("Mail")
        }
    }
}

protocol SpotlightSearchSource: Sendable {
    var source: SpotlightSource { get }
    func search(query: String, limit: Int) async throws -> [SpotlightResult]
}

struct SpotlightSearchBatch {
    var results: [SpotlightResult] = []
    var errors: [String] = []
}

enum SpotlightIntent: Equatable {
    case calculation(expression: String, value: String)
    case calculationPipeline(SpotlightCalculationPlan)
    case conversion(amount: Double, from: String, to: String)
    case application(String)
    case unitConversion(amount: Double, from: String, to: String, value: Double)
    case worldClock(zone: String)
    case dateAnswer(String)
    case weather(location: String?, date: Date)
    case mailSearch(query: String, date: Date?, endDate: Date?, countOnly: Bool, limit: Int?)
    case calendarSearch(query: String, date: Date?, endDate: Date?, countOnly: Bool)
    case webSearch(String)
    case timer(minutes: Double)
    case fileSearch(String)
    case openWebsite(String)
    case openSystemSettings(String)
    case copyText(String)
    case note(title: String, text: String)
    case event(title: String, start: Date, end: Date, isAllDay: Bool)
    case calendarEvent(title: String, start: Date, end: Date, isAllDay: Bool, calendarName: String)
    case reminder(title: String, due: Date?)
    case systemCommand(String)
}
