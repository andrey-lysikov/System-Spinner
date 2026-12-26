//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import Testing
@testable import System_Spinner

@Suite("Spotlight Panel menu")
struct SpotlightMenuTests {
    @Test("The parent item toggles the mode and enables its submenu")
    @MainActor
    func parentItemTogglesMode() {
        let preferences = Preferences.shared
        let previous = preferences.usesCustomSpotlight
        defer {
            preferences.usesCustomSpotlight = previous
            KeyboardController.shared.stopSpotlightHotkey()
            SpotlightPanelController.shared.stop()
        }
        preferences.usesCustomSpotlight = false

        let controller = AppMenuController(
            permissionRequester: { _ in }
        )
        controller.rebuild()
        guard let index = controller.menu.items.firstIndex(where: { $0.title == localizedString("Spotlight Panel") }) else {
            Issue.record("Spotlight Panel item is missing")
            return
        }
        let item = controller.menu.items[index]
        #expect(item.submenu != nil)
        #expect(item.state == .off)
        item.submenu?.update()
        #expect(item.submenu?.items.filter { !$0.isSeparatorItem }.allSatisfy { !$0.isEnabled } == true)

        controller.menu.performActionForItem(at: index)
        #expect(preferences.usesCustomSpotlight)
        #expect(item.state == .on)
        #expect(item.submenu?.items.contains(where: { $0.isEnabled }) == true)

        controller.menu.performActionForItem(at: index)
        #expect(!preferences.usesCustomSpotlight)
        #expect(item.state == .off)
    }

    @Test("Enabling each feature requests only its permissions")
    @MainActor
    func featurePermissions() throws {
        let preferences = Preferences.shared
        let cases: [(String, ReferenceWritableKeyPath<Preferences, Bool>, [SpotlightPermission])] = [
            ("Terminal commands", \.spotlightCommandsEnabled, [.terminal]),
            ("Weather", \.spotlightWeatherEnabled, [.weather]),
            ("Files", \.spotlightFilesEnabled, [.files]),
            ("Contacts", \.spotlightContactsEnabled, [.contacts]),
            ("Calendar and Reminders", \.spotlightCalendarEnabled, [.events, .reminders]),
            ("Notes", \.spotlightNotesEnabled, [.notes]),
            ("Mail", \.spotlightMailEnabled, [.mail]),
            ("Actions", \.spotlightActionsEnabled, [.events, .reminders, .notes, .notifications]),
        ]
        let previousCustom = preferences.usesCustomSpotlight
        let previous = cases.map { preferences[keyPath: $0.1] }
        defer {
            preferences.usesCustomSpotlight = previousCustom
            for (entry, value) in zip(cases, previous) { preferences[keyPath: entry.1] = value }
            SpotlightPanelController.shared.stop()
        }
        preferences.usesCustomSpotlight = true
        for entry in cases { preferences[keyPath: entry.1] = false }
        var requests: [[SpotlightPermission]] = []
        let controller = AppMenuController(
            permissionRequester: { requests.append($0) }
        )
        controller.rebuild()
        let panel = try #require(controller.menu.items.first { $0.title == localizedString("Spotlight Panel") })
        let menu = try #require(panel.submenu)

        for (title, keyPath, expected) in cases {
            let localizedTitle = localizedString(String.LocalizationValue(title))
            let index = try #require(menu.items.firstIndex { $0.title == localizedTitle })
            menu.performActionForItem(at: index)
            #expect(preferences[keyPath: keyPath])
            #expect(requests.last == expected)
        }
        #expect(requests.count == cases.count)
        let enabled = SpotlightPermissions.enabledPermissions()
        for permission in SpotlightPermission.allCases {
            #expect(enabled.contains(permission))
        }
    }

}
