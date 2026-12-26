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

        let controller = AppMenuController(downloadedModelsProvider: { [] })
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

}
