//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Testing
@testable import System_Spinner

@Suite("Adjustment scale")
struct AdjustmentScaleTests {
    @Test("The system scale has 16 steps")
    func defaultSteps() {
        let scale = Preferences.shared.adjustmentScale()
        #expect(scale.steps == 16)
        #expect(scale.levels.count == 17)
        #expect(scale.levels.first == 0)
        #expect(scale.levels.last == 100)
    }

    @Test("Fine adjustment has 32 steps")
    func fineSteps() {
        let scale = Preferences.shared.adjustmentScale(fine: true)
        #expect(scale.steps == 32)
        #expect(scale.levels.count == 33)
    }

    @Test("The OSD carries the fine scale")
    func osdCarriesFineScale() {
        #expect(OSDValue(value: 50, separatorSteps: Preferences.fineAdjustmentSteps).separatorSteps == 32)
    }

    @Test("Stepping up and down follows the scale")
    func stepping() {
        let scale = Preferences.shared.adjustmentScale()
        #expect(scale.next(from: 93.75, isUp: true) == 100)
        #expect(scale.next(from: 50, isUp: false) == 43.75)
        #expect(scale.next(from: 0, isUp: false) == 0)
        #expect(scale.next(from: 100, isUp: true) == 100)
    }
}
