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
}
