//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import System_Spinner

@Suite("Spotlight Panel hotkeys")
struct SpotlightHotkeyTests {
    @Test("Hotkeys use modifier symbols")
    func modifierSymbols() {
        #expect(SpotlightHotkeyChoice.control.title == localizedString("Use Control+Space"))
        #expect(SpotlightHotkeyChoice.command.title == localizedString("Use Command+Space"))
    }

    @Test("Carbon registration activates the selected Control Space hotkey")
    @MainActor
    func registersControlSpace() {
        let preferences = Preferences.shared
        let previousEnabled = preferences.usesCustomSpotlight
        let previousChoice = preferences.customSpotlightHotkey
        defer {
            KeyboardController.shared.stopSpotlightHotkey()
            preferences.usesCustomSpotlight = previousEnabled
            preferences.customSpotlightHotkey = previousChoice
        }
        preferences.usesCustomSpotlight = true

        #expect(KeyboardController.shared.selectSpotlightHotkey(.control))
        #expect(KeyboardController.shared.activeSpotlightHotkeyChoice == .control)
        #expect(preferences.customSpotlightHotkey == SpotlightHotkeyChoice.control.rawValue)
    }

    @Test("The active system Spotlight shortcut conflicts with Command Space")
    func commandSpaceConflict() {
        let defaults = makeDefaults()
        defaults.set([
            "64": [
                "enabled": true,
                "value": ["parameters": [NSNumber(32), NSNumber(49), NSNumber(262_144)]],
            ],
        ], forKey: "AppleSymbolicHotKeys")

        #expect(KeyboardController.systemSpotlightConflict(for: .command, defaults: defaults) == .spotlight)
        #expect(KeyboardController.systemSpotlightConflict(for: .control, defaults: defaults) == nil)
    }

    @Test("Input source switching conflicts only with Control Space")
    func controlSpaceConflict() {
        let defaults = makeDefaults()
        defaults.set([
            "60": [
                "enabled": true,
                "value": ["parameters": [NSNumber(32), NSNumber(49), NSNumber(1_048_576)]],
            ],
        ], forKey: "AppleSymbolicHotKeys")

        #expect(KeyboardController.systemSpotlightConflict(for: .control, defaults: defaults) == .inputSource)
        #expect(KeyboardController.systemSpotlightConflict(for: .command, defaults: defaults) == nil)
    }

    @Test("Disabled and modified system shortcuts do not conflict")
    func inactiveConflict() {
        let defaults = makeDefaults()
        defaults.set([
            "64": [
                "enabled": false,
                "value": ["parameters": [NSNumber(32), NSNumber(49), NSNumber(262_144)]],
            ],
            "60": [
                "enabled": true,
                "value": ["parameters": [NSNumber(32), NSNumber(49), NSNumber(1_572_864)]],
            ],
        ], forKey: "AppleSymbolicHotKeys")

        #expect(KeyboardController.systemSpotlightConflict(for: .command, defaults: defaults) == nil)
        #expect(KeyboardController.systemSpotlightConflict(for: .control, defaults: defaults) == nil)
    }

    private func makeDefaults() -> UserDefaults {
        let name = "SpotlightHotkeyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
