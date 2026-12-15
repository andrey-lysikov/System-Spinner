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

    @Test("Current and maximum values are decoded as big-endian words")
    func validReply() {
        #expect(DDC.parseReply(reply(), command: 0x62) == .value(.init(current: 75, maximum: 150)))
    }

    @Test("Some displays replace the length with the input address")
    func alternateLength() {
        #expect(DDC.parseReply(reply(length: 0x51), command: 0x62) == .value(.init(current: 75, maximum: 150)))
    }

    @Test("An unsupported VCP code is reported separately")
    func unsupported() {
        #expect(DDC.parseReply(reply(result: 1), command: 0x62) == .unsupported)
    }

    @Test("A bad checksum is rejected")
    func badChecksum() {
        var data = reply()
        data[10] ^= 1
        #expect(DDC.parseReply(data, command: 0x62) == .invalid)
    }

    @Test("A reply for another VCP code is rejected")
    func wrongCommand() {
        #expect(DDC.parseReply(reply(), command: 0x10) == .invalid)
    }

    @Test("A short or shifted buffer is rejected")
    func invalidBuffer() {
        #expect(DDC.parseReply([0x6E, 0x88, 0x02], command: 0x62) == .invalid)
        #expect(DDC.parseReply(Array(reply().dropFirst()), command: 0x62) == .invalid)
    }

    @Test("Get VCP request contains the length, opcode, and VCP code")
    func readRequest() {
        #expect(DDC.packet(for: [0x10]) == [0x82, 0x01, 0x10, 0xFD])
        #expect(DDC.packet(for: [0x62]) == [0x82, 0x01, 0x62, 0x8F])
    }

    @Test("Set VCP request keeps its existing big-endian format")
    func writeRequest() {
        #expect(DDC.packet(for: [0x10, 0x00, 0x64]) == [0x84, 0x03, 0x10, 0x00, 0x64, 0xCC])
    }
}
