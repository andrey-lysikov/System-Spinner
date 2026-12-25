//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Testing
@testable import System_Spinner

@Suite("Metrics values")
struct MetricsSnapshotTests {
    @Test("Scalar metrics are rounded and host memory is sane")
    func scalarValues() {
        for (input, expected) in [(0.0, 0.0), (0.01, 0.1), (1.0, 1.0), (1.24, 1.3), (99.91, 100.0)] {
            #expect(roundedTenth(input) == expected)
        }
        // Read from the host through host_info; a zero would break every
        // percentage in the window.
        #expect(MemoryMonitor.totalMemory > 0)
        #expect(MemoryMonitor.totalMemory < 4096, "value is in gigabytes")
    }

    @Test("Empty metrics and unavailable sensors expose neutral values")
    func emptySnapshots() {
        let snapshot = MetricsSnapshot.empty
        #expect(snapshot.cpuUsage == 0)
        #expect(snapshot.gpuUsage == 0)
        #expect(snapshot.cpuHistory.isEmpty)
        #expect(snapshot.memoryHistory.isEmpty)
        #expect(snapshot.network.address.isEmpty)
        #expect(snapshot.memory.used == 0)

        let sensors = SensorsSnapshot.unavailable
        #expect(sensors.cpuTemperature == 0)
        #expect(sensors.fanSpeeds.isEmpty)
        #expect(sensors.power == 0)
    }
}
