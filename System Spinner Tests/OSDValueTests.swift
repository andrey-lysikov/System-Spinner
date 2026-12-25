//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Testing
@testable import System_Spinner

@Suite("OSD value")
struct OSDValueTests {
    @Test("Values are clamped and icons match brightness and backlight levels")
    func valuesAndIcons() {
        for (input, expected) in [(Float(-10), Float(0)), (0, 0), (42, 42), (100, 100), (150, 100)] {
            #expect(OSDValue(value: input).value == expected)
        }
        for (value, expected) in [(Float(0), "sun.min"), (59, "sun.min"), (60, "sun.max"), (100, "sun.max")] {
            #expect(OSDValue(value: value).iconName == expected)
        }
        for (value, expected) in [(Float(0), "keyboard"), (1, "keyboard.fill"), (100, "keyboard.fill")] {
            #expect(OSDValue(value: value, kind: .keyboardBacklight).iconName == expected)
        }
    }

    @Test("Separators and slider positions follow the adjustment scale")
    func separatorsAndSlider() {
        #expect(OSDValue().separatorSteps == 16)
        for (location, expected) in [
            (CGFloat(-10), Float(0)), (10, 0), (60, 25), (110, 50),
            (160, 75), (210, 100), (300, 100),
        ] {
            #expect(OSDValue.sliderValue(at: location, width: 220, knobWidth: 20) == expected)
        }
        #expect(OSDValue.sliderValue(at: 50, width: 20, knobWidth: 20) == 0)
    }
}

@Suite("Displayed volume")
struct DisplayedVolumeTests {
    @Test("Mute overrides the level while unmuted volume retains its scale")
    func displayedVolume() {
        for level in [Float(0), 37, 100] {
            let muted = OSDValue.volume(level, isMuted: true, scale: AdjustmentScale(steps: 16))
            #expect(muted.value == 0)
            #expect(muted.iconName == "speaker.slash.fill")
            let unmuted = OSDValue.volume(level, isMuted: false, scale: AdjustmentScale(steps: 24))
            #expect(unmuted.value == level)
            #expect(unmuted.separatorSteps == 24)
        }
    }
}
