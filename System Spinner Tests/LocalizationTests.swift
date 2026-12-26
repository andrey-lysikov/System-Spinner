//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@Suite("Localization catalogs")
struct LocalizationTests {
    @Test("Every translatable string has all supported translations")
    func catalogsAreComplete() throws {
        let languages: Set<String> = ["ar", "de", "en", "fr", "it", "ja", "ru", "zh-Hans"]
        for name in ["Localizable", "InfoPlist"] {
            var keysByLanguage: [String: Set<String>] = [:]
            for language in languages {
                let url = try #require(
                    Bundle.main.url(forResource: name, withExtension: "strings", subdirectory: "\(language).lproj"),
                    "\(name): missing catalog for \(language)"
                )
                let catalog = try #require(NSDictionary(contentsOf: url) as? [String: String], "\(name): \(language)")
                keysByLanguage[language] = Set(catalog.keys)
                for (key, value) in catalog {
                    #expect(!value.isEmpty, "\(name): \(key) \(language)")
                }
            }
            let reference = try #require(keysByLanguage["en"])
            for language in languages {
                let keys = try #require(keysByLanguage[language])
                let missing = reference.subtracting(keys)
                #expect(missing.isEmpty, "\(name): \(language) is missing \(missing.sorted())")
                let extra = keys.subtracting(reference)
                #expect(extra.isEmpty, "\(name): \(language) has extra \(extra.sorted())")
            }
        }
    }
}
