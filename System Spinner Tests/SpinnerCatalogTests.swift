//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import Testing
@testable import System_Spinner

@Suite("Spinner catalog")
struct SpinnerCatalogTests {
    @Test("Name lookup resolves known styles and handles unknown names")
    func nameLookup() {
        let known = SpinnerCatalog.style(validating: "Cat")
        #expect(known.name == "Cat")
        #expect(known.frameCount == 5)
        #expect(SpinnerCatalog.style(validating: "Removed Spinner").name == SpinnerCatalog.fallback.name)
        #expect(SpinnerCatalog.style(named: "Removed Spinner") == nil)
        #expect(SpinnerCatalog.style(named: "Loader") != nil)
    }

    @Test("Catalog styles are usable, unique and stably ordered")
    func catalogIntegrity() {
        #expect(!SpinnerCatalog.all.isEmpty)
        for style in SpinnerCatalog.all {
            #expect(style.frameCount > 0, "\(style.name) has no frames")
            #expect(style.speedCoefficient > 0, "\(style.name) has a non-positive speed")
        }
        let names = SpinnerCatalog.all.map(\.name)
        #expect(names.count == Set(names).count)
        #expect(names == SpinnerCatalog.all.map(\.name))
        #expect(names.count == SpinnerCatalog.all.count)
    }

    // A style that declares more frames than it ships loses them silently,
    // because the loader drops what it cannot resolve — which also skews the
    // speed, since that divides by the number of frames actually loaded.
    @Test("Every declared frame has an image")
    @MainActor
    func everyFrameResolves() {
        for style in SpinnerCatalog.all where !style.isDrawn {
            for index in 0 ..< style.frameCount {
                let name = style.frameName(at: index)
                #expect(NSImage(named: name) != nil, "\(name) is missing from the asset catalog")
            }
        }
    }

    @Test("Effect raw values and per-style support match preferences")
    func effects() {
        #expect(SpinnerEffect.original.rawValue == 1)
        #expect(SpinnerEffect.whiteShaded.rawValue == 2)
        #expect(SpinnerEffect.blackShaded.rawValue == 3)
        #expect(SpinnerEffect.automatic.rawValue == 4)
        #expect(SpinnerEffect(rawValue: 99) == nil)
        let supported = SpinnerStyle(name: "Supported", frameCount: 1)
        let unsupported = SpinnerStyle(name: "Unsupported", frameCount: 1, supportsEffect: false)
        for effect in SpinnerEffect.allCases {
            #expect(supported.supportedEffect(effect) == effect)
            #expect(unsupported.supportedEffect(effect) == .original)
        }
    }
}
