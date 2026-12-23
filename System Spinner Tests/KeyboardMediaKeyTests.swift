//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Carbon.HIToolbox
import Testing
@testable import System_Spinner

@Suite("Keyboard media keys")
struct KeyboardMediaKeyTests {
    @Test("Brightness actions use F14 and F15")
    func brightnessKeyCodes() {
        #expect(KeyboardMediaKey.brightnessDown.hotKeys.map(\.keyCode) == [UInt32(kVK_F14)])
        #expect(KeyboardMediaKey.brightnessUp.hotKeys.map(\.keyCode) == [UInt32(kVK_F15)])
    }

    @Test("Every hotkey has a unique event identifier")
    func uniqueIdentifiers() {
        let identifiers = KeyboardMediaKey.allCases.flatMap { key in
            key.hotKeys.flatMap { [$0.identifier] + ($0.fineIdentifier.map { [$0] } ?? []) }
        }
        #expect(Set(identifiers).count == identifiers.count)
    }

    @Test("Standard and Apple HID brightness sources remain mapped")
    func brightnessSources() {
        #expect(KeyboardMediaKey.brightnessDown.sourceUsages == [0x0C00000070, 0xFF0100000021, 0xFF00000005])
        #expect(KeyboardMediaKey.brightnessUp.sourceUsages == [0x0C0000006F, 0xFF0100000020, 0xFF00000004])
    }

    @Test("A newly connected keyboard refreshes unchanged mapping groups")
    func newKeyboardRefreshesMappings() {
        let mapped: Set<UInt64> = [0x100000BBC, 0x100000BC2]
        let current = mapped.union([0x100001F86, 0x100001F87])

        #expect(KeyboardController.needsMappingUpdate(groupsChanged: false, currentServiceIDs: current, mappedServiceIDs: mapped))
    }

    @Test("A reconnected keyboard with new registry IDs refreshes mappings")
    func reconnectedKeyboardRefreshesMappings() {
        #expect(KeyboardController.needsMappingUpdate(groupsChanged: false, currentServiceIDs: [0x100002000], mappedServiceIDs: [0x100001000]))
    }

    @Test("Unchanged groups and services keep existing mappings and hotkeys")
    func unchangedKeyboardDoesNotRefreshMappings() {
        let services: Set<UInt64> = [0x100000BBC, 0x100000BC2]

        #expect(!KeyboardController.needsMappingUpdate(groupsChanged: false, currentServiceIDs: services, mappedServiceIDs: services))
    }

    @Test("Custom OSD allows brightness remapping without an external display")
    func customOSDAllowsBrightnessRemapping() {
        #expect(KeyboardController.shouldRemapBrightness(alwaysUsesCustomOSD: true, hasExternalDisplay: false))
    }

    @Test("Standard mode requires an external display for brightness remapping")
    func standardModeRequiresExternalDisplay() {
        #expect(KeyboardController.shouldRemapBrightness(alwaysUsesCustomOSD: false, hasExternalDisplay: true))
        #expect(!KeyboardController.shouldRemapBrightness(alwaysUsesCustomOSD: false, hasExternalDisplay: false))
    }

    @Test("Media key handling rejects the Spotlight hotkey signature")
    func rejectsSpotlightSignature() {
        #expect(KeyboardController.isMediaHotKey(signature: 0x5353_4E52))
        #expect(!KeyboardController.isMediaHotKey(signature: 0x5350_4F54))
    }
}
