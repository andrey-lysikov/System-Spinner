//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import Synchronization
import AppKit

private var appDefaults: UserDefaults {
    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
        return UserDefaults(suiteName: "SystemSpinner.Tests") ?? .standard
    }
    return .standard
}

@propertyWrapper
final class Stored<Value: Sendable>: Sendable {
    private let key: String
    private let cached: Mutex<Value>

    init(_ key: String, _ defaultValue: Value) {
        self.key = key
        cached = Mutex(appDefaults.object(forKey: key) as? Value ?? defaultValue)
    }

    var wrappedValue: Value {
        get { cached.withLock { $0 } }
        set {
            cached.withLock { $0 = newValue }
            appDefaults.set(newValue, forKey: key)
        }
    }
}

extension String {
    init(cBuffer: [CChar]) {
        let bytes = cBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        self = String(decoding: bytes, as: UTF8.self)
    }
}

enum AccentPalette {
    private static var hasSpecificSystemAccent: Bool {
        UserDefaults.standard.object(forKey: "AppleAccentColor") != nil
    }

    static var normal: NSColor {
        hasSpecificSystemAccent ? .controlAccentColor : .labelColor
    }

    static var critical: NSColor {
        hasSpecificSystemAccent ? .controlAccentColor : .systemRed
    }

    static var iconTint: NSColor? {
        hasSpecificSystemAccent ? .controlAccentColor : nil
    }
}

struct SpinnerStyle {
    let name: String
    let frameCount: Int
    let supportsEffect: Bool
    let speedCoefficient: Int
    let isDrawn: Bool

    init(name: String, frameCount: Int, supportsEffect: Bool = true, speedCoefficient: Int = 1, isDrawn: Bool = false) {
        self.name = name
        self.frameCount = frameCount
        self.supportsEffect = supportsEffect
        self.speedCoefficient = speedCoefficient
        self.isDrawn = isDrawn
    }

    func frameName(at index: Int) -> String {
        frameCount == 1 ? name : "\(name) \(index)"
    }

    func supportedEffect(_ effect: SpinnerEffect) -> SpinnerEffect {
        supportsEffect ? effect : .original
    }
}

enum SpinnerEffect: Int, CaseIterable {
    case original = 1
    case whiteShaded = 2
    case blackShaded = 3
    case automatic = 4

    var title: String {
        switch self {
        case .original: return localizedString("Original")
        case .whiteShaded: return localizedString("White shaded")
        case .blackShaded: return localizedString("Black shaded")
        case .automatic: return localizedString("Automatic Dark/White mode")
        }
    }
}

enum SpinnerCatalog {
    static let all: [SpinnerStyle] = [
        SpinnerStyle(name: "Blue Ball", frameCount: 19),
        SpinnerStyle(name: "Cat", frameCount: 5, speedCoefficient: 2),
        SpinnerStyle(name: "Circles Two", frameCount: 9),
        SpinnerStyle(name: "Cirrcles", frameCount: 8, supportsEffect: false),
        SpinnerStyle(name: "Color Balls", frameCount: 17),
        SpinnerStyle(name: "Color Well", frameCount: 20, supportsEffect: false),
        SpinnerStyle(name: "Delay", frameCount: 17),
        SpinnerStyle(name: "Dots", frameCount: 12, supportsEffect: false),
        SpinnerStyle(name: "Football", frameCount: 24, supportsEffect: false),
        SpinnerStyle(name: "Grey Loader", frameCount: 18, supportsEffect: false),
        SpinnerStyle(name: "Loader", frameCount: 8, supportsEffect: false),
        SpinnerStyle(name: "Pie", frameCount: 6, supportsEffect: false),
        SpinnerStyle(name: "Pikachu", frameCount: 4, speedCoefficient: 2),
        SpinnerStyle(name: "Rainbow Pie", frameCount: 15, supportsEffect: false),
        SpinnerStyle(name: "Recharges", frameCount: 8),
        SpinnerStyle(name: "Rotation Color Well", frameCount: 24, supportsEffect: false, speedCoefficient: 2),
        SpinnerStyle(name: "Sun & Moon", frameCount: 24, supportsEffect: false, isDrawn: true),
        SpinnerStyle(name: "Waves", frameCount: 17),
        SpinnerStyle(name: "Wheel", frameCount: 24),
        SpinnerStyle(name: "App Icon", frameCount: 1),
    ]

    static let fallback = all.first { $0.name == "Loader" } ?? all[0]

    static func style(named name: String) -> SpinnerStyle? {
        all.first { $0.name == name }
    }

    static func style(validating name: String) -> SpinnerStyle {
        style(named: name) ?? fallback
    }
}

struct AdjustmentScale: Equatable {
    let steps: Int

    init(steps: Int) {
        self.steps = max(steps, 1)
    }

    var levels: [Float] {
        [0] + (1 ... steps).map { Float($0) * 100 / Float(steps) }
    }

    func next(from value: Float, isUp: Bool) -> Float {
        let levels = levels
        let nearest = levels.indices.min { abs(levels[$0] - value) < abs(levels[$1] - value) } ?? 0
        let index = min(max(nearest + (isUp ? 1 : -1), 0), levels.count - 1)
        return min(max(levels[index], 0), 100)
    }
}

final class Preferences: @unchecked Sendable {
    static let shared = Preferences()

    @Stored("spinnerActive", "Loader")
    var spinnerName: String

    @Stored("enableStatusText", false)
    var showsCPUInMenuBar: Bool

    @Stored("useLocalization", true)
    var usesSystemLanguage: Bool

    @Stored("spinnersEffectSelected", 1)
    var spinnerEffect: Int

    @Stored("spinnersRotationInvert", false)
    var invertsRotation: Bool

    @Stored("alwaysUseCustomOSD", false)
    var alwaysUsesCustomOSD: Bool

    static let defaultAdjustmentSteps = 16
    static let fineAdjustmentSteps = 32

    func adjustmentScale(fine: Bool = false) -> AdjustmentScale {
        AdjustmentScale(steps: fine ? Self.fineAdjustmentSteps : Self.defaultAdjustmentSteps)
    }

    @Stored("showExternalAddress", true)
    var showsExternalAddress: Bool

    @Stored("keyboardBacklightKeys", false)
    var usesKeyboardBacklightKeys: Bool

    @Stored("customSpotlightEnabled", false)
    var usesCustomSpotlight: Bool

    @Stored("customSpotlightHotkey", "command")
    var customSpotlightHotkey: String

    @Stored("customSpotlightPanelGeometry", [Double]())
    var customSpotlightPanelGeometry: [Double]

    @Stored("customSpotlightApplications", true)
    var spotlightApplicationsEnabled: Bool

    @Stored("customSpotlightCommands", true)
    var spotlightCommandsEnabled: Bool

    @Stored("customSpotlightCalculator", true)
    var spotlightCalculatorEnabled: Bool

    @Stored("customSpotlightConverters", true)
    var spotlightConvertersEnabled: Bool

    @Stored("customSpotlightTime", true)
    var spotlightTimeEnabled: Bool

    @Stored("customSpotlightWeather", true)
    var spotlightWeatherEnabled: Bool

    @Stored("customSpotlightWebSearch", true)
    var spotlightWebSearchEnabled: Bool

    @Stored("customSpotlightFiles", true)
    var spotlightFilesEnabled: Bool

    @Stored("customSpotlightContacts", true)
    var spotlightContactsEnabled: Bool

    @Stored("customSpotlightCalendar", true)
    var spotlightCalendarEnabled: Bool

    @Stored("customSpotlightNotes", true)
    var spotlightNotesEnabled: Bool

    @Stored("customSpotlightMail", true)
    var spotlightMailEnabled: Bool

    @Stored("customSpotlightActions", true)
    var spotlightActionsEnabled: Bool

    @Stored("lastVersionCheckTime", 0.0)
    private var lastVersionCheckTime: TimeInterval

    var lastVersionCheck: Date? {
        get { lastVersionCheckTime > 0 ? Date(timeIntervalSince1970: lastVersionCheckTime) : nil }
        set { lastVersionCheckTime = newValue?.timeIntervalSince1970 ?? 0 }
    }

    func keyboardBacklight(forKeyboard identifier: UInt64) -> Float? {
        UserDefaults.standard.object(forKey: "keyboardBacklight.\(identifier)") as? Float
            ?? UserDefaults.standard.object(forKey: "keyboardBacklight") as? Float
    }

    func setKeyboardBacklight(_ value: Float, forKeyboard identifier: UInt64) {
        UserDefaults.standard.set(value, forKey: "keyboardBacklight.\(identifier)")
    }

}

private let englishLocalizationPath = Bundle.main.path(forResource: "en", ofType: "lproj")

func localizedString(_ key: String.LocalizationValue) -> String {
    if Preferences.shared.usesSystemLanguage {
        return String(localized: key)
    }

    let bundle = englishLocalizationPath.flatMap(Bundle.init(path:)) ?? .main
    return String(localized: key, bundle: bundle, locale: Locale(identifier: "en"))
}
