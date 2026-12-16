//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Testing
@testable import System_Spinner

@Suite("OSD value")
struct OSDValueTests {
    @Test("Value is clamped to the 0...100 range", arguments: [
        (Float(-10), Float(0)),
        (0, 0),
        (42, 42),
        (100, 100),
        (150, 100),
    ])
    func clamping(input: Float, expected: Float) {
        #expect(OSDValue(value: input).value == expected)
    }

    @Test("Brightness icon switches at 60", arguments: [
        (Float(0), "sun.min"),
        (59, "sun.min"),
        (60, "sun.max"),
        (100, "sun.max"),
    ])
    func brightnessIcon(value: Float, expected: String) {
        #expect(OSDValue(value: value).iconName == expected)
    }

    @Test("Keyboard backlight icon reflects whether it is on", arguments: [
        (Float(0), "keyboard"),
        (1, "keyboard.fill"),
        (100, "keyboard.fill"),
    ])
    func keyboardBacklightIcon(value: Float, expected: String) {
        #expect(OSDValue(value: value, kind: .keyboardBacklight).iconName == expected)
    }

    @Test("Default separator count matches the default preference")
    func defaultSeparators() {
        #expect(OSDValue().separatorSteps == 16)
    }

    @Test("Slider position maps to the full value range", arguments: [
        (CGFloat(-10), Float(0)),
        (10, 0),
        (60, 25),
        (110, 50),
        (160, 75),
        (210, 100),
        (300, 100),
    ])
    func sliderPosition(location: CGFloat, expected: Float) {
        #expect(OSDValue.sliderValue(at: location, width: 220, knobWidth: 20) == expected)
    }

    @Test("A slider without travel stays at zero")
    func sliderWithoutTravel() {
        #expect(OSDValue.sliderValue(at: 50, width: 20, knobWidth: 20) == 0)
    }
}

@Suite("Displayed volume")
struct DisplayedVolumeTests {
    @Test("A muted output is shown as silent whatever its level", arguments: [Float(0), 37, 100])
    func mutedIsSilent(level: Float) {
        let scale = AdjustmentScale(steps: 16)
        #expect(OSDValue.volume(level, isMuted: true, scale: scale).value == 0)
        #expect(OSDValue.volume(level, isMuted: true, scale: scale).iconName == "speaker.slash.fill")
    }

    @Test("An unmuted output is shown at its level", arguments: [
        (Float(0), Float(0)),
        (37, 37),
        (100, 100),
    ])
    func unmutedShowsLevel(level: Float, expected: Float) {
        let scale = AdjustmentScale(steps: 24)
        #expect(OSDValue.volume(level, isMuted: false, scale: scale).value == expected)
        #expect(OSDValue.volume(level, isMuted: false, scale: scale).separatorSteps == 24)
    }
}
