//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import System_Spinner

@Suite("External address parsing")
struct ExternalAddressTests {
    private func parse(_ html: String) -> String? {
        NetworkMonitor.parseExternalAddress(from: Data(html.utf8))
    }

    @Test("IPv4 and IPv6 addresses are extracted and trimmed")
    func validResponses() {
        let html = "<html><head><title>Current IP Check</title></head>"
            + "<body>Current IP Address: 203.0.113.42</body></html>"
        #expect(parse(html) == "203.0.113.42")
        #expect(parse("Current IP Address:   198.51.100.7 </body>") == "198.51.100.7")
        #expect(parse("Current IP Address: 2001:db8::1</body>") == "2001:db8::1")
    }

    @Test("Missing markers, empty addresses and binary data yield nothing")
    func invalidResponses() {
        for html in [
            "<html><body>Service unavailable</body></html>",
            "",
            "Current IP: 203.0.113.42",
            "Current IP Address: </body>",
        ] {
            #expect(parse(html) == nil)
        }
        #expect(NetworkMonitor.parseExternalAddress(from: Data([0xFF, 0xFE, 0x00, 0x01])) == nil)
    }
}
