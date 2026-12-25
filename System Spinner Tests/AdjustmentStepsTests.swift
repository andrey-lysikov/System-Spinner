//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Testing
@testable import System_Spinner

@Suite("Adjustment scale")
struct AdjustmentScaleTests {
    @Test("System and fine scales expose their levels and stepping")
    func scalesAndStepping() {
        let scale = Preferences.shared.adjustmentScale()
        #expect(scale.steps == 16)
        #expect(scale.levels.count == 17)
        #expect(scale.levels.first == 0)
        #expect(scale.levels.last == 100)
        #expect(scale.next(from: 93.75, isUp: true) == 100)
        #expect(scale.next(from: 50, isUp: false) == 43.75)
        #expect(scale.next(from: 0, isUp: false) == 0)
        #expect(scale.next(from: 100, isUp: true) == 100)

        let fine = Preferences.shared.adjustmentScale(fine: true)
        #expect(fine.steps == 32)
        #expect(fine.levels.count == 33)
        #expect(OSDValue(value: 50, separatorSteps: Preferences.fineAdjustmentSteps).separatorSteps == 32)
    }
}
