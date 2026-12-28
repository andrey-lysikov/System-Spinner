//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

@preconcurrency import AppKit
import Foundation

enum SpotlightTextCorrector {
    private struct Replacement {
        let range: NSRange
        let text: String
    }

    nonisolated static func correct(
        _ input: String, checker: NSSpellChecker = .shared
    ) async -> String {
        guard !input.isEmpty else { return input }
        let tag = NSSpellChecker.uniqueSpellDocumentTag()
        let range = NSRange(location: 0, length: (input as NSString).length)
        let types = NSTextCheckingResult.CheckingType.spelling.rawValue
            | NSTextCheckingResult.CheckingType.correction.rawValue

        return await withCheckedContinuation { continuation in
            _ = checker.requestChecking(
                of: input, range: range, types: types, options: nil, inSpellDocumentWithTag: tag
            ) { _, results, orthography, _ in
                var replacements: [Replacement] = []
                for result in results {
                    let original = (input as NSString).substring(with: result.range)
                    if result.resultType == .correction, let replacement = result.replacementString {
                        replacements.append(Replacement(range: result.range, text: replacement))
                    } else if result.resultType == .spelling {
                        let language = checker.language(
                            forWordRange: result.range, in: input, orthography: orthography
                        )
                        guard let guesses = checker.guesses(
                            forWordRange: result.range, in: input, language: language,
                            inSpellDocumentWithTag: tag
                        ), let guess = guesses.first, guess != original else { continue }
                        replacements.append(Replacement(range: result.range, text: guess))
                    }
                }
                checker.closeSpellDocument(withTag: tag)

                var corrected = input as NSString
                for replacement in replacements.sorted(by: {
                    $0.range.location > $1.range.location
                }) {
                    guard NSMaxRange(replacement.range) <= corrected.length else { continue }
                    corrected = corrected.replacingCharacters(
                        in: replacement.range, with: replacement.text
                    ) as NSString
                }
                continuation.resume(returning: corrected as String)
            }
        }
    }
}
