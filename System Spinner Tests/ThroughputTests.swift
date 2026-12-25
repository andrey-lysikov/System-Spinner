//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Testing
@testable import System_Spinner

private let kilobyte = 1024.0
private let megabyte = kilobyte * kilobyte
private let gigabyte = megabyte * kilobyte
private let terabyte = gigabyte * kilobyte

@Suite("Network throughput")
struct ThroughputTests {
    @Test("Units and displayed values follow the byte rate")
    func formatting() {
        let kilobytes = Throughput(bytesPerSecond: 2 * kilobyte)
        #expect(kilobytes.unit == .kilobytes)
        #expect(kilobytes.value == 2)
        #expect(Throughput.zero.unit == .kilobytes)
        #expect(Throughput.zero.value == 0)
        for (bytes, expected) in [
            (1.0, Throughput.Unit.kilobytes),
            (kilobyte, .kilobytes),
            (megabyte, .megabytes),
            (gigabyte, .gigabytes),
            (terabyte, .terabytes),
        ] {
            #expect(Throughput(bytesPerSecond: bytes).unit == expected)
        }
        let megabytes = Throughput(bytesPerSecond: 3 * megabyte)
        #expect(megabytes.unit == .megabytes)
        #expect(megabytes.value == 3)
    }

    @Test("Raw byte rate is kept as given")
    func keepsRawRate() {
        let throughput = Throughput(bytesPerSecond: 1536)
        #expect(throughput.bytesPerSecond == 1536)
        #expect(throughput.value == 1.5)
    }
}
