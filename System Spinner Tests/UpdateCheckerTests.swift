//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Testing
@testable import System_Spinner

@Suite("Version numbers")
struct UpdateCheckerTests {
    @Test("Tags are parsed into weighted numeric components")
    func parsing() {
        for (tag, expected) in [
            ("4.7.0", 4_007_000),
            ("5.0.0", 5_000_000),
            ("5.6", 5_006_000),
            ("v4.7.0", 4_007_000),
            ("Version 4.7.0", 4_007_000),
        ] {
            #expect(UpdateChecker.versionNumber(tag) == expected)
        }
        for tag in ["", "latest", "vX.Y.Z"] {
            #expect(UpdateChecker.versionNumber(tag) == 0)
        }
    }

    @Test("Version ordering handles component counts and multi-digit values")
    func ordering() {
        #expect(UpdateChecker.versionNumber("5.0.0") > UpdateChecker.versionNumber("4.7.0"))
        #expect(UpdateChecker.versionNumber("4.7.1") > UpdateChecker.versionNumber("4.7.0"))
        #expect(UpdateChecker.versionNumber("4.7.0") == UpdateChecker.versionNumber("4.7.0"))
        #expect(UpdateChecker.versionNumber("5.6") > UpdateChecker.versionNumber("5.5.3"))
        #expect(UpdateChecker.versionNumber("5.6.1") > UpdateChecker.versionNumber("5.6"))
        #expect(UpdateChecker.versionNumber("6.0") > UpdateChecker.versionNumber("5.6"))
        #expect(UpdateChecker.versionNumber("4.10.0") > UpdateChecker.versionNumber("4.7.0"))
        #expect(UpdateChecker.versionNumber("41.0.0") > UpdateChecker.versionNumber("4.10.0"))
        #expect(UpdateChecker.versionNumber("5.6.1.4") == UpdateChecker.versionNumber("5.6.1"))
    }
}
