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
        let controller = KeyboardController.shared
        let previousEnabled = preferences.usesCustomSpotlight
        let previousChoice = preferences.customSpotlightHotkey
        defer {
            controller.spotlightConflictProvider = nil
            controller.stopSpotlightHotkey()
            preferences.usesCustomSpotlight = previousEnabled
            preferences.customSpotlightHotkey = previousChoice
        }
        preferences.usesCustomSpotlight = true
        controller.spotlightConflictProvider = { _ in nil }

        #expect(controller.selectSpotlightHotkey(.control))
        #expect(controller.activeSpotlightHotkeyChoice == .control)
        #expect(preferences.customSpotlightHotkey == SpotlightHotkeyChoice.control.rawValue)
    }

    @Test("A hotkey owned by an active system shortcut is not registered")
    @MainActor
    func systemConflictRejectsSelection() {
        let preferences = Preferences.shared
        let controller = KeyboardController.shared
        let previousEnabled = preferences.usesCustomSpotlight
        let previousChoice = preferences.customSpotlightHotkey
        defer {
            controller.spotlightConflictProvider = nil
            controller.stopSpotlightHotkey()
            preferences.usesCustomSpotlight = previousEnabled
            preferences.customSpotlightHotkey = previousChoice
        }
        preferences.usesCustomSpotlight = true
        preferences.customSpotlightHotkey = SpotlightHotkeyChoice.control.rawValue
        controller.spotlightConflictProvider = { _ in .inputSource }

        controller.startSpotlightHotkey()
        #expect(controller.activeSpotlightHotkeyChoice == nil)
    }

    @Test("The active system Spotlight shortcut conflicts with Command Space")
    func commandSpaceConflict() {
        let defaults = makeDefaults()
        defaults.set([
            "64": [
                "enabled": true,
                "value": ["parameters": [NSNumber(32), NSNumber(49), NSNumber(1_048_576)]],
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
                "value": ["parameters": [NSNumber(32), NSNumber(49), NSNumber(262_144)]],
            ],
        ], forKey: "AppleSymbolicHotKeys")

        #expect(KeyboardController.systemSpotlightConflict(for: .control, defaults: defaults) == .inputSource)
        #expect(KeyboardController.systemSpotlightConflict(for: .command, defaults: defaults) == nil)
    }

    @Test("Remapped system shortcuts conflict with the matching selection")
    func remappedShortcutConflict() {
        let defaults = makeDefaults()
        defaults.set([
            "64": [
                "enabled": true,
                "value": ["parameters": [NSNumber(32), NSNumber(49), NSNumber(262_144)]],
            ],
            "60": [
                "enabled": true,
                "value": ["parameters": [NSNumber(32), NSNumber(49), NSNumber(1_048_576)]],
            ],
        ], forKey: "AppleSymbolicHotKeys")

        #expect(KeyboardController.systemSpotlightConflict(for: .control, defaults: defaults) == .spotlight)
        #expect(KeyboardController.systemSpotlightConflict(for: .command, defaults: defaults) == .inputSource)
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
