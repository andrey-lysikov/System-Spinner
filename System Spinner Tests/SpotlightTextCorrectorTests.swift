//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import Testing
@testable import System_Spinner

@Suite("Spotlight text corrector", .serialized)
struct SpotlightTextCorrectorTests {
    @Test("Correction results replace misspelled words")
    func correctionReplacements() async {
        let checker = StubSpellChecker()
        checker.corrections["weathr"] = "weather"

        let corrected = await SpotlightTextCorrector.correct(
            "weathr in Berlin tomorrow", checker: checker
        )
        #expect(corrected == "weather in Berlin tomorrow")
    }

    @Test("Spelling results use the first guess for the word language")
    func spellingGuessReplacements() async {
        let checker = StubSpellChecker()
        checker.language = "ru"
        checker.guesses["замтеку"] = "заметку"
        checker.spelledWords.insert("замтеку")

        let corrected = await SpotlightTextCorrector.correct(
            "создай замтеку Купить молоко", checker: checker
        )
        #expect(corrected == "создай заметку Купить молоко")
    }

    @Test("Multiple replacements apply from the end of the string to the beginning")
    func multipleReplacements() async {
        let checker = StubSpellChecker()
        checker.corrections["weathr"] = "weather"
        checker.corrections["teh"] = "the"

        let corrected = await SpotlightTextCorrector.correct(
            "weathr and teh report", checker: checker
        )
        #expect(corrected == "weather and the report")
    }

    @Test("Unchanged input passes through without replacements")
    func unchangedInput() async {
        let checker = StubSpellChecker()
        let withoutResults = await SpotlightTextCorrector.correct(
            "weather in Berlin tomorrow", checker: checker
        )
        #expect(withoutResults == "weather in Berlin tomorrow")

        checker.spelledWords.insert("weathr")
        checker.guesses["weathr"] = "weathr"
        let withMatchingGuess = await SpotlightTextCorrector.correct(
            "weathr report", checker: checker
        )
        #expect(withMatchingGuess == "weathr report")
    }
}


private final class StubSpellChecker: NSSpellChecker {
    var corrections: [String: String] = [:]
    var guesses: [String: String] = [:]
    var spelledWords: Set<String> = []
    var language: String?

    override func requestChecking(
        of string: String,
        range: NSRange,
        types: NSTextCheckingTypes,
        options: [NSSpellChecker.OptionKey : Any]?,
        inSpellDocumentWithTag tag: Int,
        completionHandler: ((Int, [NSTextCheckingResult], NSOrthography, Int) -> Void)?
    ) -> Int {
        var results: [NSTextCheckingResult] = []
        let nsString = string as NSString
        for (word, replacement) in corrections {
            let wordRange = nsString.range(of: word)
            guard wordRange.location != NSNotFound else { continue }
            results.append(
                NSTextCheckingResult.correctionCheckingResult(
                    range: wordRange, replacementString: replacement
                )
            )
        }
        for word in spelledWords {
            let wordRange = nsString.range(of: word)
            guard wordRange.location != NSNotFound else { continue }
            results.append(NSTextCheckingResult.spellCheckingResult(range: wordRange))
        }
        let orthography = NSOrthography(dominantScript: "Latn", languageMap: ["en": ["en"]])
        completionHandler?(0, results, orthography, 0)
        return 0
    }

    override func guesses(
        forWordRange range: NSRange,
        in string: String,
        language: String?,
        inSpellDocumentWithTag tag: Int
    ) -> [String]? {
        let word = (string as NSString).substring(with: range)
        return guesses[word].map { [$0] }
    }

    override func language(
        forWordRange range: NSRange,
        in string: String,
        orthography: NSOrthography?
    ) -> String? {
        language
    }

    override func closeSpellDocument(withTag tag: Int) {}
}