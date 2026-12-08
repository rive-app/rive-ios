// Copyright © 2026 Rive. All rights reserved.

import CoreText
import XCTest
@testable import RiveRuntime

/// Exercises the deprecated configuration APIs as an application that has not
/// migrated yet, then verifies that assigning `Rive.fontFallback` replaces them.
@available(*, deprecated, message: "Tests the deprecated RiveFont fallback API.")
final class FontFallbackCompatibilityTests: XCTestCase {
    private final class Provider: NSObject, RiveFallbackFontProvider {
        let font: UIFont
        let allowsSuggestedFonts: Bool
        let languageHint: LanguageHint?
        private let reads = Locked(0)

        init(_ font: UIFont, allowsSuggestedFonts: Bool = false, languageHint: LanguageHint? = nil) {
            self.font = font
            self.allowsSuggestedFonts = allowsSuggestedFonts
            self.languageHint = languageHint
        }

        var fallbackFont: UIFont {
            reads.withLock { $0 += 1 }
            return font
        }

        var readCount: Int { reads.value }
    }

    private final class Requests {
        private let styles = Locked<[RiveFontStyle]>([])

        var snapshot: [RiveFontStyle] { styles.value }

        /// A legacy callback that records each style and supplies no fonts,
        /// which stops fallback.
        var stopping: RiveFallbackFontsCallback {
            { style in
                self.styles.withLock { $0.append(style) }
                return []
            }
        }
    }

    /// Runs `body` as an application that has assigned neither
    /// `Rive.fontFallback` nor a legacy setting, and restores the policy
    /// and that state afterwards.
    @MainActor
    private func withInitialFallback(_ body: () throws -> Void) rethrows {
        let previous = Rive.fontFallback
        Rive.fontFallback = .initial
#if RIVE_APPLE_TESTING
        FontFallbackBridge.resetLegacySettingsForTesting()
#endif
        defer {
            RiveFont.fallbackFonts = []
            Rive.fontFallback = previous
#if RIVE_APPLE_TESTING
            FontFallbackBridge.resetLegacySettingsForTesting()
#endif
        }
        try body()
    }

    /// Runs `body` as an application that hasn't assigned `Rive.fontFallback`
    /// and has assigned a legacy setting, so that the legacy settings choose
    /// fallback fonts.
    @MainActor
    private func withLegacyFallbacks(_ body: () throws -> Void) rethrows {
        try withInitialFallback {
            RiveFont.fallbackFonts = []
            try body()
        }
    }

    /// A legacy provider whose font has the Han character the tests shape.
    private func supportingProvider() throws -> Provider {
        Provider(suggestedFont(from: try primaryFont() as CTFont, for: "直", language: "ja"))
    }

    /// The glyph IDs that character shapes to in the primary font.
    private func glyphs() throws -> [UInt] {
        FontFallbackTestSupport.glyphs(for: "直", font: try primaryFont(), language: "ja")
    }

    /// Fails unless fallback found a glyph for that character.
    private func assertSupportedGlyph(file: StaticString = #filePath, line: UInt = #line) throws {
        let actual = try glyphs()
        XCTAssertEqual(actual.count, 1, file: file, line: line)
        XCTAssertNotEqual(try XCTUnwrap(actual.first), 0, file: file, line: line)
    }

    @MainActor
    func testLegacyFontArrayStillSelectsFontsWithoutMigration() throws {
        try withLegacyFallbacks {
            let provider = try supportingProvider()
            let unused = Provider(try primaryFont())
            RiveFont.fallbackFonts = [provider, unused]

            let actual = FontFallbackTestSupport.shapedGlyphs(
                for: "直", font: try primaryFont(), language: "ja"
            )
            let control = FontFallbackTestSupport.shapedGlyphs(
                for: "直", font: provider.font, language: "ja"
            )
            XCTAssertEqual(provider.readCount, 1)
            XCTAssertEqual(unused.readCount, 0)
            XCTAssertEqual(actual.map(\.outline), control.map(\.outline))
            XCTAssertNotEqual(try XCTUnwrap(actual.first).glyph, 0)
        }
    }

    @MainActor
    func testLegacyProvidersAreTriedInOrderBeforeSystemShaping() throws {
        try withLegacyFallbacks {
            let missing = Provider(try primaryFont())
            let supporting = try supportingProvider()
            let unused = try supportingProvider()
            RiveFont.fallbackFonts = [missing, supporting, unused]

            let actual = FontFallbackTestSupport.shapedGlyphs(
                for: "直", font: try primaryFont(), language: "ja"
            )
            let control = FontFallbackTestSupport.shapedGlyphs(
                for: "直", font: supporting.font, language: "ja"
            )
            XCTAssertEqual(missing.readCount, 1)
            XCTAssertEqual(supporting.readCount, 1)
            XCTAssertEqual(unused.readCount, 0)
            XCTAssertEqual(actual.map(\.outline), control.map(\.outline))
            XCTAssertNotEqual(try XCTUnwrap(actual.first).glyph, 0)
        }
    }

    @MainActor
    func testRepeatedLegacyProviderStillReachesASupportingProvider() throws {
        try withLegacyFallbacks {
            // A repeated provider must not end the search before the provider
            // that has the character.
            let primary = try primaryFont()
            RiveFont.fallbackFonts = [Provider(primary), Provider(primary), try supportingProvider()]
            try assertSupportedGlyph()
        }
    }

#if RIVE_APPLE_TESTING
    @MainActor
    func testLegacyLanguageHintPrecedesDevicePreferencesButNotAuthoredLanguage() throws {
        try withLegacyFallbacks {
            let primary = try primaryFont()
            RiveFont.fallbackFonts = [Provider(primary, allowsSuggestedFonts: true)]
            let japanese = FontFallbackTestSupport.search(
                for: "直", font: primary, language: "ja", systemLanguages: ["zh-Hans"]
            )
            let chinese = FontFallbackTestSupport.search(
                for: "直", font: primary, language: "zh-Hans", systemLanguages: ["ja"]
            )
            let japaneseOutlines = japanese.shapedGlyphs.map(\.outline)
            let chineseOutlines = chinese.shapedGlyphs.map(\.outline)
            XCTAssertEqual(japanese.glyphs.count, 1)
            XCTAssertEqual(chinese.glyphs.count, 1)
            XCTAssertNotEqual(try XCTUnwrap(japanese.glyphs.first), 0)
            XCTAssertNotEqual(try XCTUnwrap(chinese.glyphs.first), 0)
            XCTAssertNotEqual(japaneseOutlines, chineseOutlines, "Regional controls must differ")

            RiveFont.fallbackFonts = [
                Provider(primary, allowsSuggestedFonts: true, languageHint: { "ja" })
            ]
            let hinted = FontFallbackTestSupport.search(
                for: "直", font: primary, systemLanguages: ["zh-Hans"]
            )
            let authored = FontFallbackTestSupport.search(
                for: "直", font: primary, language: "zh-Hans", systemLanguages: ["ja"]
            )
            XCTAssertEqual(hinted.shapedGlyphs.map(\.outline), japaneseOutlines)
            XCTAssertEqual(authored.shapedGlyphs.map(\.outline), chineseOutlines)
        }
    }
#endif

    @MainActor
    func testLegacyCallbackStillReceivesLanguagesAndCanStopFallback() throws {
        try withLegacyFallbacks {
            let requests = Requests()
            RiveFont.fallbackFontsCallback = requests.stopping

            XCTAssertEqual(try glyphs(), [0])
            XCTAssertEqual(requests.snapshot.count, 1)
            let style = try XCTUnwrap(requests.snapshot.first)
            XCTAssertEqual(style.languages.first, "ja")
            for language in Locale.preferredLanguages {
                XCTAssertTrue(style.languages.contains(language))
            }
        }
    }

    @MainActor
    func testLegacyProviderRetriesWithTheSystemShaper() throws {
        try withLegacyFallbacks {
            // This font lacks Han glyphs. The legacy algorithm tries it with
            // HarfBuzz, then retries with Core Text's system shaper.
            let provider = Provider(try primaryFont())
            RiveFont.fallbackFonts = [provider]

            try assertSupportedGlyph()
            XCTAssertEqual(provider.readCount, 2)
            // A glyph ID belongs to the font Core Text chose, so it must draw
            // in that font and not in the provider's.
            let glyph = try XCTUnwrap(FontFallbackTestSupport.shapedGlyphs(
                for: "直", font: try primaryFont(), language: "ja"
            ).first)
            XCTAssertTrue(glyph.drawsOutline)
        }
    }

    // The provider lacks these characters, so each one reaches its system
    // shaper retry. The legacy path makes a new font for every request, so
    // Core Text shapes each character on its own and picks a font for it.

    @MainActor
    func testSystemShaperRetryKeepsEachGlyphsFont() throws {
        try withLegacyFallbacks {
            RiveFont.fallbackFonts = [Provider(try primaryFont())]
            let glyphs = FontFallbackTestSupport.shapedGlyphs(
                for: "直😀骨", font: try primaryFont(), language: "ja"
            )
            XCTAssertEqual(glyphs.map(\.textIndex), [0, 1, 2])
            XCTAssertEqual(glyphs.map(\.hasColorGlyphs), [false, true, false])
            XCTAssertTrue(glyphs.allSatisfy(\.drawsOutline))
        }
    }

    @MainActor
    func testSystemShaperRetryKeepsRightToLeftIndicesInLogicalOrder() throws {
        try withLegacyFallbacks {
            RiveFont.fallbackFonts = [Provider(try primaryFont())]
            let glyphs = FontFallbackTestSupport.shapedGlyphs(
                for: "ا😀ب", font: try primaryFont(), language: "ar"
            )
            XCTAssertEqual(glyphs.map(\.textIndex), [0, 1, 2])
            XCTAssertEqual(glyphs.map(\.hasColorGlyphs), [false, true, false])
        }
    }

    @MainActor
    func testExplicitAutomaticOverridesLegacyCallbacksInEitherOrder() throws {
        try withLegacyFallbacks {
            let requests = Requests()
            RiveFont.fallbackFontsCallback = requests.stopping
            Rive.fontFallback = .automatic
            try assertSupportedGlyph()

            RiveFont.fallbackFontsCallback = requests.stopping
            try assertSupportedGlyph()
            XCTAssertTrue(requests.snapshot.isEmpty)
        }
    }

    @MainActor
    func testCustomPolicyOverridesLegacyFontArraysInEitherOrder() throws {
        try withLegacyFallbacks {
            let provider = try supportingProvider()
            RiveFont.fallbackFonts = [provider]
            Rive.fontFallback = .custom { _ in .stop }
            XCTAssertEqual(try glyphs(), [0])

            RiveFont.fallbackFonts = [provider]
            XCTAssertEqual(try glyphs(), [0])
            XCTAssertEqual(provider.readCount, 0)
        }
    }

#if RIVE_APPLE_TESTING
    @MainActor
    func testFallbackIsAutomaticUntilALegacySettingIsAssigned() throws {
        try withInitialFallback {
            let primary = try primaryFont()

            // Nothing is assigned, so automatic fallback answers the request
            // and counts it. Requests the legacy settings answer aren't counted.
            let automatic = FontFallbackTestSupport.search(
                for: "直", font: primary, language: "ja", systemLanguages: ["en"]
            )
            XCTAssertEqual(automatic.glyphs.count, 1)
            XCTAssertNotEqual(try XCTUnwrap(automatic.glyphs.first), 0)
            XCTAssertEqual(automatic.requestCount, 1)

            RiveFont.fallbackFonts = []
            let legacy = FontFallbackTestSupport.search(
                for: "直", font: primary, language: "ja", systemLanguages: ["en"]
            )
            XCTAssertNotEqual(try XCTUnwrap(legacy.glyphs.first), 0)
            XCTAssertEqual(legacy.requestCount, 0)

            let requests = Requests()
            RiveFont.fallbackFontsCallback = requests.stopping
            XCTAssertEqual(try glyphs(), [0])
            XCTAssertEqual(requests.snapshot.count, 1)

            Rive.fontFallback = .automatic
            try assertSupportedGlyph()
            Rive.fontFallback = .initial
            XCTAssertEqual(try glyphs(), [0])
            XCTAssertEqual(requests.snapshot.count, 2)
        }
    }
#endif

    @MainActor
    func testAssigningAPolicyReshapesTextOnlyWhenFallbackFontsCanChange() {
        withInitialFallback {
            let initial = FontFallbackTestSupport.fallbackFontsGeneration
            Rive.fontFallback = .automatic
            Rive.fontFallback = .automatic
            Rive.fontFallback = .initial
            XCTAssertEqual(FontFallbackTestSupport.fallbackFontsGeneration, initial)

            // A custom policy counts as a change when assigned and replaced.
            Rive.fontFallback = .custom { _ in .automatic }
            let custom = FontFallbackTestSupport.fallbackFontsGeneration
            XCTAssertNotEqual(custom, initial)
            Rive.fontFallback = .custom { _ in .automatic }
            let replaced = FontFallbackTestSupport.fallbackFontsGeneration
            XCTAssertNotEqual(replaced, custom)
            Rive.fontFallback = .automatic
            let automatic = FontFallbackTestSupport.fallbackFontsGeneration
            XCTAssertNotEqual(automatic, replaced)

            // With a legacy setting assigned, the initial value hands the
            // choice back to the legacy settings.
            RiveFont.fallbackFonts = []
            let assigned = FontFallbackTestSupport.fallbackFontsGeneration
            Rive.fontFallback = .initial
            XCTAssertNotEqual(FontFallbackTestSupport.fallbackFontsGeneration, assigned)
        }
    }

    @MainActor
    func testAssigningALegacySettingReshapesTextOnlyWhenTheSettingsChooseFonts() {
        withInitialFallback {
            // While a policy is assigned, the legacy settings don't affect
            // rendering, so assigning them leaves shaped text as it is.
            Rive.fontFallback = .automatic
            let automatic = FontFallbackTestSupport.fallbackFontsGeneration
            RiveFont.fallbackFonts = []
            RiveFont.fallbackFontsCallback = { _ in [] }
            XCTAssertEqual(FontFallbackTestSupport.fallbackFontsGeneration, automatic)

            // Once the legacy settings choose fonts, each assignment reshapes
            // text with the new settings.
            Rive.fontFallback = .initial
            let legacy = FontFallbackTestSupport.fallbackFontsGeneration
            RiveFont.fallbackFonts = []
            let array = FontFallbackTestSupport.fallbackFontsGeneration
            XCTAssertNotEqual(array, legacy)
            RiveFont.fallbackFontsCallback = { _ in [] }
            XCTAssertNotEqual(FontFallbackTestSupport.fallbackFontsGeneration, array)
        }
    }

    @MainActor
    func testAssigningTheInitialPolicyRestoresTheLegacySettings() throws {
        try withLegacyFallbacks {
            let initial = Rive.fontFallback
            let requests = Requests()
            RiveFont.fallbackFontsCallback = requests.stopping
            XCTAssertEqual(try glyphs(), [0])
            XCTAssertEqual(requests.snapshot.count, 1)

            Rive.fontFallback = .automatic
            try assertSupportedGlyph()
            XCTAssertEqual(requests.snapshot.count, 1)

            // The initial value stands for the default. Legacy settings have
            // been assigned, so that is the legacy settings as they are now,
            // including changes made while another policy was assigned.
            let provider = try supportingProvider()
            RiveFont.fallbackFonts = [provider]
            Rive.fontFallback = initial
            try assertSupportedGlyph()
            XCTAssertEqual(provider.readCount, 1)
            XCTAssertEqual(requests.snapshot.count, 1)
        }
    }
}

private extension FontFallbackGlyph {
    /// Whether the glyph's path has any verbs. `outline` holds the verb count
    /// and then the verbs, so it is longer than the count alone.
    var drawsOutline: Bool {
        outline.count > MemoryLayout<UInt64>.size
    }
}
