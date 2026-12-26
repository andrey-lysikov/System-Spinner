//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import Testing
@testable import System_Spinner

@Suite("Spotlight text corrector", .serialized)
struct SpotlightTextCorrectorTests {
    @Test("System spelling fixes English and Russian command words")
    @MainActor
    func systemSpellingCorrections() async {
        let checker = NSSpellChecker.shared
        let previousAutomatic = checker.automaticallyIdentifiesLanguages
        let previousLanguage = checker.value(forKey: "language") as? String ?? "en"
        defer {
            checker.automaticallyIdentifiesLanguages = previousAutomatic
            _ = checker.setLanguage(previousLanguage)
        }
        checker.automaticallyIdentifiesLanguages = false

        #expect(checker.setLanguage("en"))
        let english = await SpotlightTextCorrector.correct("weathr in Berlin tomorrow")
        #expect(english == "weather in Berlin tomorrow")

        #expect(checker.setLanguage("ru"))
        let russian = await SpotlightTextCorrector.correct("создай замтеку Купить молоко")
        #expect(russian == "создай заметку Купить молоко")
    }
}
