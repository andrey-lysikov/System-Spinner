//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Carbon.HIToolbox
import Testing
@testable import System_Spinner

@Suite("Keyboard media keys")
struct KeyboardMediaKeyTests {
    @Test("Key mappings define unique hotkeys and supported sources")
    func keyMappings() {
        #expect(KeyboardMediaKey.brightnessDown.hotKeys.map(\.keyCode) == [UInt32(kVK_F14)])
        #expect(KeyboardMediaKey.brightnessUp.hotKeys.map(\.keyCode) == [UInt32(kVK_F15)])
        let identifiers = KeyboardMediaKey.allCases.flatMap { key in
            key.hotKeys.flatMap { [$0.identifier] + ($0.fineIdentifier.map { [$0] } ?? []) }
        }
        #expect(Set(identifiers).count == identifiers.count)
        #expect(KeyboardMediaKey.brightnessDown.sourceUsages == [0x0C00000070, 0xFF0100000021, 0xFF00000005])
        #expect(KeyboardMediaKey.brightnessUp.sourceUsages == [0x0C0000006F, 0xFF0100000020, 0xFF00000004])
    }

    @Test("HID service changes control mapping refreshes")
    func mappingRefreshes() {
        let mapped: Set<UInt64> = [0x100000BBC, 0x100000BC2]
        let current = mapped.union([0x100001F86, 0x100001F87])
        #expect(KeyboardController.needsMappingUpdate(groupsChanged: false, currentServiceIDs: current, mappedServiceIDs: mapped))
        #expect(KeyboardController.needsMappingUpdate(groupsChanged: false, currentServiceIDs: [0x100002000], mappedServiceIDs: [0x100001000]))
        #expect(!KeyboardController.needsMappingUpdate(groupsChanged: false, currentServiceIDs: mapped, mappedServiceIDs: mapped))
    }

    @Test("Brightness remapping follows display availability and custom OSD")
    func remappingPolicy() {
        #expect(KeyboardController.shouldRemapBrightness(alwaysUsesCustomOSD: true, hasExternalDisplay: false))
        #expect(KeyboardController.shouldRemapBrightness(alwaysUsesCustomOSD: false, hasExternalDisplay: true))
        #expect(!KeyboardController.shouldRemapBrightness(alwaysUsesCustomOSD: false, hasExternalDisplay: false))
    }

    @Test("Keyboard backlight requires a keyboard and a built-in Apple display")
    func keyboardBacklightAvailability() {
        #expect(KeyboardController.isKeyboardBacklightAvailable(hasKeyboard: true, hasBuiltInAppleDisplay: true))
        #expect(!KeyboardController.isKeyboardBacklightAvailable(hasKeyboard: false, hasBuiltInAppleDisplay: true))
        #expect(!KeyboardController.isKeyboardBacklightAvailable(hasKeyboard: true, hasBuiltInAppleDisplay: false))
        #expect(!KeyboardController.isKeyboardBacklightAvailable(hasKeyboard: false, hasBuiltInAppleDisplay: false))
    }

    @Test("Media key handling rejects the Spotlight hotkey signature")
    func rejectsSpotlightSignature() {
        #expect(KeyboardController.isMediaHotKey(signature: 0x5353_4E52))
        #expect(!KeyboardController.isMediaHotKey(signature: 0x5350_4F54))
    }
}
