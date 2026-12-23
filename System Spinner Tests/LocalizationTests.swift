//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@Suite("Localization catalogs")
struct LocalizationTests {
    @Test("Every translatable string has all supported translations")
    func catalogsAreComplete() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let languages: Set<String> = ["ar", "de", "en", "fr", "it", "ja", "ru", "zh-Hans"]
        for name in ["Localizable", "InfoPlist"] {
            let url = root.appendingPathComponent("\(name).xcstrings")
            let data = try Data(contentsOf: url)
            let catalog = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let strings = try #require(catalog["strings"] as? [String: Any])
            for (key, value) in strings {
                let entry = try #require(value as? [String: Any])
                if entry["shouldTranslate"] as? Bool == false { continue }
                let localizations = try #require(entry["localizations"] as? [String: Any], "\(name): \(key)")
                let missing = languages.subtracting(localizations.keys)
                #expect(missing.isEmpty, "\(name): \(key) is missing \(missing.sorted())")
                for language in languages {
                    let localization = try #require(localizations[language] as? [String: Any], "\(name): \(key) \(language)")
                    let unit = try #require(localization["stringUnit"] as? [String: Any], "\(name): \(key) \(language)")
                    #expect(unit["state"] as? String == "translated", "\(name): \(key) \(language)")
                    #expect(!(unit["value"] as? String ?? "").isEmpty, "\(name): \(key) \(language)")
                }
            }
        }
    }
}
