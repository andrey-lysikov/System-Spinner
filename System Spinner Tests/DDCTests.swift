//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Testing
@testable import System_Spinner

@Suite("DDC replies")
struct DDCTests {
    private func reply(command: UInt8 = 0x62, result: UInt8 = 0, maximum: UInt16 = 150, current: UInt16 = 75, length: UInt8 = 0x88) -> [UInt8] {
        var data: [UInt8] = [
            0x6E, length, 0x02, result, command, 0,
            UInt8(maximum >> 8), UInt8(maximum & 255),
            UInt8(current >> 8), UInt8(current & 255), 0, 0,
        ]
        var checksum = UInt8(0x50 ^ 0x6E ^ 0x88)
        for index in 2 ..< 10 {
            checksum ^= data[index]
        }
        data[10] = checksum
        return data
    }

    @Test("Valid replies decode big-endian values and alternate length")
    func validReplies() {
        #expect(DDC.parseReply(reply(), command: 0x62) == .value(.init(current: 75, maximum: 150)))
        #expect(DDC.parseReply(reply(length: 0x51), command: 0x62) == .value(.init(current: 75, maximum: 150)))
    }

    @Test("Unsupported and malformed replies are distinguished")
    func invalidReplies() {
        #expect(DDC.parseReply(reply(result: 1), command: 0x62) == .unsupported)
        var badChecksum = reply()
        badChecksum[10] ^= 1
        #expect(DDC.parseReply(badChecksum, command: 0x62) == .invalid)
        #expect(DDC.parseReply(reply(), command: 0x10) == .invalid)
        #expect(DDC.parseReply([0x6E, 0x88, 0x02], command: 0x62) == .invalid)
        #expect(DDC.parseReply(Array(reply().dropFirst()), command: 0x62) == .invalid)
    }

    @Test("Read and write requests retain their packet formats")
    func requests() {
        #expect(DDC.packet(for: [0x10]) == [0x82, 0x01, 0x10, 0xFD])
        #expect(DDC.packet(for: [0x62]) == [0x82, 0x01, 0x62, 0x8F])
        #expect(DDC.packet(for: [0x10, 0x00, 0x64]) == [0x84, 0x03, 0x10, 0x00, 0x64, 0xCC])
    }
}
