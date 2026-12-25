//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Testing
@testable import System_Spinner

@Suite("Chart series")
struct ChartPointTests {
    @Test("Unthinned histories preserve their values and time indexes")
    func unthinnedHistories() {
        let history = [1.0, 5.0, 3.0]
        let series = ChartPoint.series(from: history, limit: 10)
        #expect(series.count == 3)
        #expect(series.map(\.usage) == history)
        #expect(series.map(\.time) == [0, 1, 2])
        #expect(ChartPoint.series(from: [], limit: 100).isEmpty)
        #expect(ChartPoint.series(from: history, limit: 0).count == history.count)
    }

    @Test("Thinning bounds the count, preserves peaks and sequential time")
    func thinning() {
        let history = (0 ..< 900).map(Double.init)
        let series = ChartPoint.series(from: history, limit: 180)
        #expect(series.count <= 180)
        #expect(!series.isEmpty)

        // A spike in the middle of a quiet stretch is what the chart is for.
        var peaked = [Double](repeating: 1, count: 100)
        peaked[42] = 99
        #expect(ChartPoint.series(from: peaked, limit: 10).map(\.usage).max() == 99)

        let sequential = ChartPoint.series(from: (0 ..< 500).map(Double.init), limit: 50)
        #expect(sequential.map(\.time) == Array(0 ..< sequential.count))
    }
}
