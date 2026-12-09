import XCTest
import CoreText
@testable import RiveRuntime

final class RiveFontFallbackTests: XCTestCase {
    private var previousFontFallback: Rive.FontFallback?

    override func setUp() async throws {
        try await super.setUp()
        previousFontFallback = await MainActor.run { Rive.fontFallback }
    }

    override func tearDown() async throws {
        if let previousFontFallback {
            await MainActor.run { Rive.fontFallback = previousFontFallback }
        }
        try await super.tearDown()
    }

    /// Weights on the OpenType scale, each with the named weight a request
    /// reports for it and the weight the system font is drawn at.
    private static let coreWeightCases: [(raw: Double, weight: Rive.FontFallback.Weight, drawn: Double)] = [
        (100, .thin, 100), (200, .ultraLight, 200), (300, .light, 300),
        (400, .regular, 400), (500, .medium, 500), (600, .semibold, 600),
        (700, .bold, 700), (800, .heavy, 800), (900, .black, 900),
        // Rounded to the nearest hundred.
        (149, .thin, 100), (150, .ultraLight, 200),
        (449, .regular, 400), (450, .medium, 500),
        (849, .heavy, 800), (850, .black, 900),
        (625.5, .semibold, 600),
        (0, .thin, 100), (1000, .black, 900),
    ]

#if RIVE_APPLE_TESTING
    private static let languagePreferenceLists = [
        ["ja"],
        ["ja", "en-US", "zh-Hans", "zh-Hant", "ko", "fr", "de", "es", "pt-BR",
         "it", "nl", "sv", "pl", "ru", "uk", "ar", "he", "hi", "th", "vi"],
    ]

    /// An emoji followed by two Han characters. Each is its own cluster, so a
    /// search over it makes one request per character; the Han characters need
    /// the language cascade to choose Japanese or Chinese forms.
    private static let mixedFallbackText = "😀直骨"

    /// Runs `body` with fallback fonts shaped by Core Text alone.
    private func withCoreTextFallbackShaping<T>(_ body: () throws -> T) rethrows -> T {
        FontFallbackTestSupport.setShapesFallbackWithCoreText(true)
        defer { FontFallbackTestSupport.setShapesFallbackWithCoreText(false) }
        return try body()
    }

#endif

    @MainActor
    func testLegacyArtboardReceivesAuthoredAndInheritedLanguages() throws {
        let requests = FontFallbackRequests()
        Rive.fontFallback = requests.recording()

        let file = try RiveFile(testfileName: "text_language")
        let artboard = try file.artboard()
        artboard.advance(by: 0)

        let japanese = try XCTUnwrap(requests.snapshot.first { $0.textLanguage == "ja" })
        let chinese = try XCTUnwrap(requests.snapshot.first { $0.textLanguage == "zh-Hans" })
        XCTAssertEqual(japanese.languages.first, "ja")
        XCTAssertEqual(chinese.languages.first, "zh-Hans")
        XCTAssertEqual(japanese.script, "Hani")
        XCTAssertEqual(japanese.missingScalar, "直".unicodeScalars.first)
        XCTAssertTrue(japanese.rawWeight > 0)
        for language in Locale.preferredLanguages {
            XCTAssertTrue(japanese.languages.map(\.identifier).contains(language))
        }
    }

    @MainActor
    func testStopLeavesMissingGlyphAndAutomaticFindsOne() throws {
        let font = try primaryFont()

        Rive.fontFallback = .custom { _ in .stop }
        let stopped = FontFallbackTestSupport.glyphs(for: "直", font: font, language: "ja")
        XCTAssertEqual(stopped, [0])

        Rive.fontFallback = .automatic
        let automatic = FontFallbackTestSupport.glyphs(for: "直", font: font, language: "ja")
        XCTAssertEqual(automatic.count, 1)
        XCTAssertNotEqual(automatic.first, 0)
    }

    @MainActor
    func testAutomaticCascadePreservesEachGlyphsFont() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()

        // These missing glyphs share one Han script run. Each cluster gets
        // its own suggested font: a CJK font and a color emoji font.
        let glyphs = FontFallbackTestSupport.shapedGlyphs(for: "直😀骨", font: font, language: "ja")
        XCTAssertEqual(glyphs.count, 3)
        let han = try XCTUnwrap(glyphs.first { $0.textIndex == 0 })
        let emoji = try XCTUnwrap(glyphs.first { $0.textIndex == 1 })
        XCTAssertFalse(han.hasColorGlyphs)
        XCTAssertTrue(emoji.hasColorGlyphs)
        XCTAssertTrue(glyphs.allSatisfy { $0.glyph != 0 })
    }

    @MainActor
    func testSystemEmojiHasDrawableColorImage() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()

        // The system emoji font stores its bitmaps in a format only Core Text
        // reads, so the runtime has to get the pixels from Core Text.
        let glyphs = FontFallbackTestSupport.shapedGlyphs(for: "😀", font: font, language: "")
        let emoji = try assertDrawableColorImage(glyphs)
        // Drawn at 160 pixels, the font's largest bitmap, with no padding
        // added around it. Other fonts and systems may store smaller ones.
        for pixels in [emoji.colorImagePixelSize.width, emoji.colorImagePixelSize.height] {
            XCTAssertLessThanOrEqual(pixels, 160)
            XCTAssertGreaterThan(pixels, 100)
        }
        // About one em square, as the font's metrics describe the glyph.
        XCTAssertEqual(emoji.colorImageExtent.width, 1, accuracy: 0.5)
        XCTAssertEqual(emoji.colorImageExtent.height, 1, accuracy: 0.5)
    }

    @MainActor
    func testSystemEmojiTakesTheBitmapThatFitsItsDrawnSize() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()

        // The system emoji font stores each emoji at several sizes. Drawing
        // a small one from the largest would rasterize and keep far more
        // pixels than it shows.
        var widths: [CGFloat] = []
        for pixelsPerEm: CGFloat in [16, 40, 64, 160, 1000] {
            let glyphs = FontFallbackTestSupport.shapedGlyphs(for: "😀", font: font, pixelsPerEm: pixelsPerEm)
            let emoji = try assertDrawableColorImage(glyphs)
            let width = emoji.colorImagePixelSize.width
            // Large enough to draw sharply, up to the largest the font has.
            XCTAssertGreaterThanOrEqual(width, min(pixelsPerEm, 160) * 0.95)
            // The same size on the page whatever bitmap it comes from.
            XCTAssertEqual(emoji.colorImageExtent.width, 1, accuracy: 0.5)
            widths.append(width)
        }
        // A smaller bitmap for a smaller size, where the font has one.
        XCTAssertEqual(widths, widths.sorted())
        XCTAssertLessThan(try XCTUnwrap(widths.first), try XCTUnwrap(widths.last) / 2)
    }

    @MainActor
    func testSystemEmojiMeasuresTheInkOfItsBitmap() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()

        // A text trimmed to its ink measures each glyph's, so an emoji has to
        // report the top and bottom of the bitmap it draws.
        let glyphs = FontFallbackTestSupport.shapedGlyphs(for: "😀", font: font, language: "")
        let emoji = try assertDrawableColorImage(glyphs)
        XCTAssertLessThan(emoji.inkTop, emoji.inkBottom)
        XCTAssertEqual(emoji.inkBottom - emoji.inkTop, emoji.colorImageExtent.height, accuracy: 0.02)
    }

    /// Asserts that the first of `glyphs` is a color glyph whose image layer
    /// holds pixels to draw.
    ///
    /// - Parameter glyphs: The glyphs a text was shaped into.
    /// - Returns: The first glyph.
    @MainActor
    @discardableResult
    private func assertDrawableColorImage(
        _ glyphs: [FontFallbackGlyph],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> FontFallbackGlyph {
        let glyph = try XCTUnwrap(glyphs.first, file: file, line: line)
        XCTAssertNotEqual(glyph.glyph, 0, file: file, line: line)
        XCTAssertTrue(glyph.isColorGlyph, file: file, line: line)
        let pixels = try XCTUnwrap(glyph.colorImagePixels, file: file, line: line)
        // Four bytes a pixel, with no padding between rows.
        let size = glyph.colorImagePixelSize
        XCTAssertEqual(pixels.count, Int(size.width) * Int(size.height) * 4, file: file, line: line)
        // Something is drawn: the bitmap isn't left transparent.
        let alphas = stride(from: 3, to: pixels.count, by: 4).lazy.map { pixels[$0] }
        XCTAssertTrue(alphas.contains { $0 != 0 }, file: file, line: line)
        return glyph
    }

    @MainActor
    func testReshapingReusesTheFontsEmojiDrawWith() throws {
        let font = try primaryFont()
        let systemFont = Rive.FontFallback.Source.font(UIFont.systemFont(ofSize: 20))
        let policies: [Rive.FontFallback] = [
            Rive.fontFallback,
            .automatic,
            .custom { _ in .prefer(.system()) },
            .custom { _ in .prefer(systemFont) },
        ]

        // A font keeps the emoji bitmaps it has drawn, so a text that
        // reshapes has to get the same fonts back to not draw them again.
        for policy in policies {
            Rive.fontFallback = policy
            for text in ["A😀", "⏱ 12 🔥", "1️⃣", "👍🏽", "👨‍👩‍👧", "直😀骨"] {
                XCTAssertTrue(FontFallbackTestSupport.shapingTwiceReusesRunFonts(for: text, font: font))
            }
        }
    }

    @MainActor
    func testSystemEmojiHasDrawableColorImageOnASecondThread() throws {
        let font = try primaryFont()
        let emojiFont = try XCTUnwrap(UIFont(name: "AppleColorEmoji", size: 32))
        let source = Rive.FontFallback.Source.font(emojiFont)
        Rive.fontFallback = .custom { _ in .prefer(source) }

        // The first thread to shape with a fallback font keeps it. Each worker
        // shapes on its own thread, so a second worker draws with a copy.
        let first = FontFallbackTestSupport.shapedGlyphs(for: "😀", font: font, language: "")
        XCTAssertNotNil(first.first?.colorImagePixels)

        let shaped = expectation(description: "Shaped on a second thread")
        // Carries the glyphs the other thread shaped back to the test.
        let second = Locked<[FontFallbackGlyph]>([])
        Thread.detachNewThread {
            let glyphs = FontFallbackTestSupport.shapedGlyphs(for: "😀", font: font, language: "")
            second.withLock { $0 = glyphs }
            shaped.fulfill()
        }
        wait(for: [shaped], timeout: 1)

        try assertDrawableColorImage(second.value)
    }

    @MainActor
    func testSystemEmojiHasDrawableColorImageInAFontVariant() throws {
        let emojiFont = try XCTUnwrap(UIFont(name: "AppleColorEmoji", size: 32))

        // A text style with an axis or a feature set draws with a variant of
        // its font, which has to keep the font's way of drawing emoji.
        let glyphs = FontFallbackTestSupport.shapedGlyphs(for: "😀", variantOf: emojiFont)
        try assertDrawableColorImage(glyphs)
    }

    @MainActor
    func testWeightVariantOfASystemShapedFontDrawsAtItsWeight() throws {
        let font = UIFont.systemFont(ofSize: 32)

        // A variant holds the same Core Text font as the font it comes from,
        // which doesn't take the variant's axes, so its outlines can't come
        // from there. Two variants are compared, so both are drawn the same
        // way and only the weight tells them apart.
        let regular = try XCTUnwrap(
            FontFallbackTestSupport.outline(for: "H", systemShapedFont: font, variantWeight: 400)
        )
        let heavy = try XCTUnwrap(
            FontFallbackTestSupport.outline(for: "H", systemShapedFont: font, variantWeight: 900)
        )
        XCTAssertNotEqual(regular, heavy)
    }

    @MainActor
    func testAutomaticCascadeUsesScalarIndicesAfterSupplementaryCharacter() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()
        let text = "A直😀骨"

        // A stays in the original font, so the fallback starts at scalar 1.
        // The final Han character follows a surrogate pair in UTF-16.
        let glyphs = FontFallbackTestSupport.shapedGlyphs(for: text, font: font, language: "ja")
        XCTAssertEqual(glyphs.map(\.textIndex), [0, 1, 2, 3])
    }

    @MainActor
    func testAutomaticCascadeKeepsRTLFontsAndIndicesInLogicalOrder() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()

        // The emoji inherits the Arabic script and right-to-left direction.
        // Rive stores glyphs in logical order for its later line layout.
        let glyphs = FontFallbackTestSupport.shapedGlyphs(for: "ا😀ب", font: font, language: "ar")
        XCTAssertEqual(glyphs.map(\.textIndex), [0, 1, 2])
        let emoji = try XCTUnwrap(glyphs.first { $0.textIndex == 1 })
        XCTAssertTrue(emoji.hasColorGlyphs)
        for glyph in glyphs {
            XCTAssertNotEqual(glyph.glyph, 0)
            XCTAssertEqual(glyph.offsetX, 0, accuracy: 0.001)
        }
    }

    @MainActor
    func testSuggestedFontFollowsTheClustersEmojiPresentation() throws {
        Rive.fontFallback = .automatic
        // Only the whole cluster tells Core Text which presentation the
        // variation selector asks for.
        let emoji = FontFallbackTestSupport.shapedGlyphs(
            for: "\u{263A}\u{FE0F}", font: try primaryFont(), language: "en"
        )
        let text = FontFallbackTestSupport.shapedGlyphs(
            for: "\u{263A}\u{FE0E}", font: try primaryFont(), language: "en"
        )
        XCTAssertNotEqual(try XCTUnwrap(emoji.first).glyph, 0)
        XCTAssertTrue(try XCTUnwrap(emoji.first).hasColorGlyphs)
        XCTAssertNotEqual(try XCTUnwrap(text.first).glyph, 0)
        XCTAssertFalse(try XCTUnwrap(text.first).hasColorGlyphs)
    }

    @MainActor
    func testEmojiSelectorMovesATextCharacterToAColorFont() throws {
        Rive.fontFallback = .automatic
        // The copyright sign is text by default, and the primary font draws
        // it. U+FE0F asks for its emoji presentation (UTS #51).
        let marked = FontFallbackTestSupport.shapedGlyphs(
            for: "\u{A9}\u{FE0F}", font: try primaryFont(), language: "en"
        )
        let plain = FontFallbackTestSupport.shapedGlyphs(
            for: "\u{A9}", font: try primaryFont(), language: "en"
        )
        XCTAssertTrue(try XCTUnwrap(marked.first).hasColorGlyphs)
        XCTAssertNotEqual(try XCTUnwrap(plain.first).glyph, 0)
        XCTAssertFalse(try XCTUnwrap(plain.first).hasColorGlyphs)
    }

    @MainActor
    func testEmojiSelectorMovesToAColorFontPastAPolicyFontWithoutColor() throws {
        // A font that draws the heart as text, found among the installed
        // fonts so that the test doesn't depend on a font's name.
        let authored = try XCTUnwrap(
            UIFont.familyNames.sorted().lazy
                .flatMap { UIFont.fontNames(forFamilyName: $0) }
                .compactMap { UIFont(name: $0, size: 32) }
                .first { font in
                    var glyph = CGGlyph(0)
                    return CTFontGetGlyphsForCharacters(font as CTFont, [0x2764], &glyph, 1)
                        && !CTFontGetSymbolicTraits(font as CTFont).contains(.traitColorGlyphs)
                }
        )
        let heart = "\u{2764}\u{FE0F}"

        Rive.fontFallback = .automatic
        let automatic = FontFallbackTestSupport.shapedGlyphs(for: heart, font: authored, language: "en")
        XCTAssertTrue(try XCTUnwrap(automatic.first).hasColorGlyphs)

        // The policy's font has no color glyphs, so it can't answer whether
        // the selector moves the heart to a color font. Automatic fallback
        // answers, as for anything else the font can't render.
        let policyFont = try primaryFont()
        Rive.fontFallback = .custom { _ in .prefer(.font(policyFont)) }
        let preferred = FontFallbackTestSupport.shapedGlyphs(for: heart, font: authored, language: "en")
        XCTAssertTrue(try XCTUnwrap(preferred.first).hasColorGlyphs)
        XCTAssertEqual(preferred.map(\.glyph), automatic.map(\.glyph))
    }

    @MainActor
    func testKeycapIsOneColorClusterPastAPolicyFontWithoutColor() throws {
        let keycap = "1\u{FE0F}\u{20E3}"

        Rive.fontFallback = .automatic
        let automatic = FontFallbackTestSupport.shapedGlyphs(for: keycap, font: try primaryFont(), language: "en")
        XCTAssertTrue(automatic.allSatisfy(\.hasColorGlyphs))
        XCTAssertTrue(automatic.allSatisfy { $0.textIndex == 0 && $0.glyph != 0 })

        let policyFont = try primaryFont()
        Rive.fontFallback = .custom { _ in .prefer(.font(policyFont)) }
        let preferred = FontFallbackTestSupport.shapedGlyphs(for: keycap, font: try primaryFont(), language: "en")
        XCTAssertEqual(preferred.map(\.glyph), automatic.map(\.glyph))
        XCTAssertEqual(preferred.map(\.textIndex), automatic.map(\.textIndex))
        XCTAssertTrue(preferred.allSatisfy(\.hasColorGlyphs))
    }

    @MainActor
    func testEmojiSelectorOnAMissingCharacterSkipsAPolicyFontWithoutColor() throws {
        // The primary font lacks the heart. The policy's font draws it as
        // text, which isn't the presentation U+FE0F asks for.
        let policyFont = try XCTUnwrap(
            UIFont.familyNames.sorted().lazy
                .flatMap { UIFont.fontNames(forFamilyName: $0) }
                .compactMap { UIFont(name: $0, size: 32) }
                .first { font in
                    var glyph = CGGlyph(0)
                    return CTFontGetGlyphsForCharacters(font as CTFont, [0x2764], &glyph, 1)
                        && !CTFontGetSymbolicTraits(font as CTFont).contains(.traitColorGlyphs)
                }
        )
        Rive.fontFallback = .custom { _ in .prefer(.font(policyFont)) }
        let marked = FontFallbackTestSupport.shapedGlyphs(
            for: "\u{2764}\u{FE0F}", font: try primaryFont(), language: "en"
        )
        let plain = FontFallbackTestSupport.shapedGlyphs(
            for: "\u{2764}", font: try primaryFont(), language: "en"
        )
        XCTAssertTrue(marked.allSatisfy { $0.textIndex == 0 })
        XCTAssertTrue(marked.allSatisfy(\.hasColorGlyphs))
        XCTAssertNotEqual(try XCTUnwrap(plain.first).glyph, 0)
        XCTAssertFalse(try XCTUnwrap(plain.first).hasColorGlyphs)
    }

    // No font has both an emoji and a combining accent, so HarfBuzz leaves a
    // glyph missing in this cluster and Core Text shapes it, picking a second
    // font from the cascade for the accent.

    @MainActor
    func testCascadeFontsAreReusedWhenReshaping() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()
        let first = FontFallbackTestSupport.fallbackFonts(for: "😀\u{0301}", font: font, language: "en")
        XCTAssertEqual(Set(first).count, 2)
        XCTAssertEqual(FontFallbackTestSupport.fallbackFonts(for: "😀\u{0301}", font: font, language: "en"), first)
    }

    @MainActor
    func testCascadeFontsBelongToTheThreadThatShapes() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()
        // A font's glyph path cache belongs to one thread, so a second thread
        // must get its own copy of each font Core Text picked.
        let here = FontFallbackTestSupport.fallbackFonts(for: "😀\u{0301}", font: font, language: "en")
        XCTAssertEqual(Set(here).count, 2)
        let shaped = expectation(description: "shaped on another thread")
        // Carries the fonts the other thread shaped with back to the test.
        let elsewhere = Locked<[FontFallbackFontToken]>([])
        Thread.detachNewThread {
            let fonts = FontFallbackTestSupport.fallbackFonts(for: "😀\u{0301}", font: font, language: "en")
            elsewhere.withLock { $0 = fonts }
            shaped.fulfill()
        }
        wait(for: [shaped], timeout: 1)
        XCTAssertEqual(elsewhere.value.count, here.count)
        XCTAssertTrue(Set(elsewhere.value).isDisjoint(with: here))
    }

#if RIVE_APPLE_TESTING
    @MainActor
    func testCoreTextFallbackUsesScalarIndicesAfterSupplementaryCharacters() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()
        // Three emoji share one fallback font, so Core Text shapes them
        // together. Each starts at its scalar index, not its UTF-16 index.
        let emoji = withCoreTextFallbackShaping {
            FontFallbackTestSupport.shapedGlyphs(for: "😀😁😂", font: font, language: "ja")
        }
        XCTAssertEqual(emoji.map(\.textIndex), [0, 1, 2])
    }

    @MainActor
    func testAutomaticCascadePreservesLTRCombiningMarkPositions() throws {
        // Thai tone marks stack above the vowel rather than on the baseline.
        try assertFallbackPositionsMatchCoreText("กิ้", language: "th", rightToLeft: false)
    }

    @MainActor
    func testAutomaticCascadePreservesRTLCombiningMarkPositionsAcrossFonts() throws {
        // Arabic marks need both X and Y offsets. The emoji also checks that
        // positioning remains correct when the system changes fonts mid-span.
        try assertFallbackPositionsMatchCoreText("بِّ😀تُ", language: "ar", rightToLeft: true)
    }
#endif

    /// One sentence per script whose characters combine into graphemes: vowel
    /// signs, some drawn before their consonant, and marks.
    private static let combiningScriptSamples = [
        "किताबें लिखी गईं और पढ़ी गईं",
        "বাংলা ভাষায় লেখা কিছু কথা",
        "தமிழ் மொழியில் எழுதிய சொற்கள்",
        "กิ้งก่าเดินไปที่น้ำ",
        "بِّتُ الْكِتَابَ فِي الْبَيْتِ",
        "שָׁלוֹם עֲלֵיכֶם וּבְרָכָה",
    ]

    @MainActor
    func testAutomaticWrappingKeepsEachGraphemeOnOneLine() throws {
        try assertWrappingKeepsEachGraphemeOnOneLine(policy: .automatic)
    }

    @MainActor
    func testSystemSourceWrappingKeepsEachGraphemeOnOneLine() throws {
        try assertWrappingKeepsEachGraphemeOnOneLine(policy: .custom { _ in .prefer(.system()) })
    }

#if RIVE_APPLE_TESTING
    @MainActor
    func testCoreTextWrappingKeepsEachGraphemeOnOneLine() throws {
        try withCoreTextFallbackShaping {
            try assertWrappingKeepsEachGraphemeOnOneLine(policy: .automatic)
        }
    }
#endif

    /// Wraps each of `combiningScriptSamples` at every 8 px under `policy`
    /// and fails if any grapheme's glyphs land on more than one line.
    @MainActor
    private func assertWrappingKeepsEachGraphemeOnOneLine(
        policy: Rive.FontFallback,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        Rive.fontFallback = policy
        let font = try primaryFont()

        for text in Self.combiningScriptSamples {
            // The grapheme each Unicode scalar belongs to.
            let graphemeOfScalar = text.enumerated().flatMap {
                repeatElement($0.offset, count: $0.element.unicodeScalars.count)
            }
            let unwrapped = FontFallbackTestSupport.lineTextIndices(
                for: text, font: font, language: "", width: 100_000
            )
            XCTAssertEqual(unwrapped.count, 1, text, file: file, line: line)

            // Narrow enough to wrap almost every grapheme onto its own line.
            for width in stride(from: CGFloat(8), through: 600, by: 8) {
                let lines = FontFallbackTestSupport.lineTextIndices(
                    for: text, font: font, language: "", width: width
                )
                var lineOfGrapheme: [Int: Int] = [:]
                for (lineIndex, indices) in lines.enumerated() {
                    for index in indices {
                        let grapheme = graphemeOfScalar[index.intValue]
                        if let previous = lineOfGrapheme.updateValue(lineIndex, forKey: grapheme),
                           previous != lineIndex {
                            XCTFail("Grapheme \(grapheme) of \"\(text)\" wraps at width \(width)", file: file, line: line)
                            return
                        }
                    }
                }
            }
        }
    }

    @MainActor
    func testConcurrentShapingMatchesSerialShaping() throws {
        try assertConcurrentShapingMatchesSerialShaping()
    }

#if RIVE_APPLE_TESTING
    @MainActor
    func testConcurrentCoreTextShapingMatchesSerialShaping() throws {
        // Core Text picks cascade fonts within a span, and every thread
        // shaping with the suggested font shares them.
        try withCoreTextFallbackShaping {
            try assertConcurrentShapingMatchesSerialShaping()
        }
    }
#endif

    /// Shapes and draws several texts on many threads at once under automatic
    /// fallback, and fails if any differs from shaping on one thread.
    @MainActor
    private func assertConcurrentShapingMatchesSerialShaping(
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()
        let texts = ["直😀骨", "سلام", "กิ้งก่า", "किताब", "안녕하세요", "שָׁלוֹם"]

        // Shaping threads share fallback fonts through one cache. Each thread
        // must get what a single thread gets. Reading a glyph also draws it.
        func shape(_ text: String) -> [[Int]] {
            FontFallbackTestSupport.shapedGlyphs(for: text, font: font, language: "").map {
                [Int($0.glyph), Int($0.textIndex), $0.hasColorGlyphs ? 1 : 0, $0.outline.count]
            }
        }
        let expected = texts.map(shape)
        let mismatches = Locked<[String]>([])
        DispatchQueue.concurrentPerform(iterations: 8) { thread in
            for round in 0..<10 {
                let index = (thread + round) % texts.count
                if shape(texts[index]) != expected[index] {
                    mismatches.withLock { $0.append(texts[index]) }
                }
            }
        }
        XCTAssertEqual(mismatches.value, [], file: file, line: line)
    }

    @MainActor
    func testAutomaticFallbackJoinsArabicLettersAcrossClusters() throws {
        Rive.fontFallback = .automatic
        let primary = try primaryFont()
        let text = "سلام"
        // Each letter is its own cluster. Shaped one at a time they would draw
        // in their isolated forms, without the lam-alef ligature, instead of
        // joining into the word the suggested font shapes on its own.
        let actual = FontFallbackTestSupport.positionedGlyphs(for: text, font: primary, language: "ar")
        let suggested = suggestedFont(
            from: FontFallbackFonts.automaticFont(rawWeight: 400), for: text, language: "ar"
        )
        let control = FontFallbackTestSupport.positionedGlyphs(for: text, font: suggested, language: "ar")
        // The glyphs show the joining. The control font is measured at its
        // default axis values and the fallback font at the ones Core Text
        // draws, so positions are compared with Core Text's instead, in
        // `testAutomaticFallbackPositionsArabicAsCoreTextDoes`.
        XCTAssertEqual(actual.map(\.glyph), control.map(\.glyph))
        XCTAssertEqual(actual.count, 3)
    }

    @MainActor
    func testPreferredFontJoinsArabicLettersAcrossClusters() throws {
        let arabic = try XCTUnwrap(UIFont(name: "GeezaPro", size: 32))
        Rive.fontFallback = .custom { _ in .prefer(.font(arabic)) }
        let primary = try primaryFont()
        let text = "سلام"

        let fonts = FontFallbackTestSupport.fallbackFonts(for: text, font: primary, language: "ar")
        let actual = FontFallbackTestSupport.positionedGlyphs(for: text, font: primary, language: "ar")
        let control = FontFallbackTestSupport.positionedGlyphs(for: text, font: arabic, language: "ar")

        XCTAssertEqual(fonts.count, 1)
        XCTAssertEqual(actual.map(\.glyph), control.map(\.glyph))
    }

#if RIVE_APPLE_TESTING
    @MainActor
    func testCoreTextFallbackPositionsAClusterThatSpansTwoFonts() throws {
        // The emoji font has no acute accent, so Core Text draws each emoji
        // cluster in two runs.
        try assertFallbackPositionsMatchCoreText(
            "بِ😀\u{0301}تُ", language: "ar", rightToLeft: true
        )
    }

    @MainActor
    func testCoreTextFallbackPositionsConsecutiveClustersThatSpanTwoFonts() throws {
        try assertFallbackPositionsMatchCoreText(
            "بِ😀\u{0301}😀\u{0301}😀\u{0301}تُ", language: "ar", rightToLeft: true
        )
    }

    @MainActor
    func testCoreTextFallbackGivesEachGlyphItsClusterStart() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()
        let glyphs = withCoreTextFallbackShaping {
            FontFallbackTestSupport.shapedGlyphs(for: "😀\u{0301}😀\u{0301}😀\u{0301}", font: font, language: "ar")
        }
        XCTAssertEqual(glyphs.count, 6)
        XCTAssertEqual(Set(glyphs.map(\.textIndex)), [0, 2, 4])
    }

    @MainActor
    func testCoreTextFallbackJoinsArabicLettersAcrossClusters() throws {
        try assertFallbackPositionsMatchCoreText(
            "سلام", language: "ar", rightToLeft: true, exercisesMarks: false
        )
    }

    /// Fails unless fallback's glyphs and positions for `text` match Core
    /// Text's own layout.
    ///
    /// - Parameter exercisesMarks: Whether the text has marks whose offsets the
    ///   comparison must cover.
    @MainActor
    private func assertFallbackPositionsMatchCoreText(
        _ text: String,
        language: String,
        rightToLeft: Bool,
        exercisesMarks: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let requests = FontFallbackRequests()
        Rive.fontFallback = requests.recording()
        let primary = try primaryFont()
        let actual = withCoreTextFallbackShaping {
            FontFallbackTestSupport.positionedGlyphs(for: text, font: primary, language: language)
        }
        // Core requests a font for each missing cluster on its own.
        XCTAssertEqual(requests.snapshot.count, text.count, file: file, line: line)

        // Match the chosen font and its normalized size, but take expected
        // positions directly from Core Text, without Rive's offset conversion.
        let suggested = suggestedFont(
            from: FontFallbackFonts.automaticFont(rawWeight: 400), for: text, language: language
        )
        let normalizedFont = CTFontCreateCopyWithAttributes(suggested as CTFont, 2048, nil, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): normalizedFont,
            NSAttributedString.Key(kCTLanguageAttributeName as String): language,
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let options = [kCTTypesetterOptionForcedEmbeddingLevel: rightToLeft ? 1 : 0] as CFDictionary
        let typesetter = try XCTUnwrap(CTTypesetterCreateWithAttributedStringAndOptions(attributed, options))
        let control = CTTypesetterCreateLine(typesetter, CFRange(location: 0, length: 0))
        let scale = primary.pointSize / CTFontGetSize(normalizedFont)
        var expected: [(glyph: CGGlyph, position: CGPoint)] = []
        for run in CTLineGetGlyphRuns(control) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            for index in 0..<count {
                // Core Text uses Y-up coordinates; Rive uses Y-down.
                let position = CGPoint(x: positions[index].x * scale, y: -positions[index].y * scale)
                expected.append((glyphs[index], position))
            }
        }

        // Some OS versions place these marks without offsets. Rive must still
        // match Core Text below, but the fixture then can't cover offsets.
        let controlOffsetsMarks = expected.contains { abs($0.position.y) > 0.001 }
        if exercisesMarks && controlOffsetsMarks {
            XCTAssertTrue(actual.contains { abs($0.offsetY) > 0.001 }, file: file, line: line)
            if rightToLeft {
                XCTAssertGreaterThan(abs(try XCTUnwrap(expected.first).position.x), 0.001, file: file, line: line)
                XCTAssertTrue(actual.contains { abs($0.offsetX) > 0.001 }, file: file, line: line)
            }
        }
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        // The final run's advance also matters, even with no following glyph.
        let actualWidth = actual.reduce(0) { $0 + $1.advance }
        let expectedWidth = CGFloat(CTLineGetTypographicBounds(control, nil, nil, nil)) * scale
        XCTAssertEqual(actualWidth, expectedWidth, accuracy: 0.001, file: file, line: line)
        for (glyph, reference) in zip(actual, expected) {
            XCTAssertEqual(glyph.glyph, UInt(reference.glyph), file: file, line: line)
            XCTAssertEqual(glyph.position.x, reference.position.x, accuracy: 0.001, file: file, line: line)
            XCTAssertEqual(glyph.position.y, reference.position.y, accuracy: 0.001, file: file, line: line)
        }
        if exercisesMarks && !controlOffsetsMarks {
            throw XCTSkip("Core Text places these marks without offsets on this OS version.")
        }
    }
#endif

    @MainActor
    func testMissingSourceFontContinuesAutomatically() throws {
        let font = try primaryFont()
        let requests = FontFallbackRequests()
        Rive.fontFallback = requests.recording { _ in .prefer(.font(font)) }

        let glyphs = FontFallbackTestSupport.glyphs(for: "直", font: font, language: "ja")
        XCTAssertEqual(glyphs.count, 1)
        XCTAssertNotEqual(glyphs.first, 0)
        XCTAssertEqual(requests.snapshot.count, 1)
    }

#if RIVE_APPLE_TESTING
    @MainActor
    func testMissingSourceFontPreservesStartingWeightForAutomaticFallback() throws {
        let regular = try primaryFont()
        let bold = try XCTUnwrap(UIFont(name: "Helvetica-Bold", size: 32))
        Rive.fontFallback = .automatic
        let regularControl = FontFallbackTestSupport.search(
            for: "直", font: regular, language: "ja", systemLanguages: ["ja"]
        )
        let boldControl = FontFallbackTestSupport.search(
            for: "直", font: bold, language: "ja", systemLanguages: ["ja"]
        )
        let regularOutlines = regularControl.shapedGlyphs.map(\.outline)
        let boldOutlines = boldControl.shapedGlyphs.map(\.outline)
        XCTAssertNotEqual(regularOutlines, boldOutlines, "Weight controls must have different outlines")

        for (primary, sourceFont, expected) in [
            (bold, regular, boldOutlines),
            (regular, bold, regularOutlines),
        ] {
            let requests = FontFallbackRequests()
            let source = Rive.FontFallback.Source.font(sourceFont)
            Rive.fontFallback = requests.recording { _ in .prefer(source) }

            let actual = FontFallbackTestSupport.search(
                for: "直", font: primary, language: "ja", systemLanguages: ["ja"]
            )
            XCTAssertEqual(actual.glyphs.count, 1)
            XCTAssertNotEqual(actual.glyphs.first, 0)
            // The source font cannot cover Han. Its weight must not replace
            // the starting font's weight when automatic fallback takes over.
            XCTAssertEqual(actual.shapedGlyphs.map(\.outline), expected)
            XCTAssertEqual(actual.requestCount, 2)
            XCTAssertEqual(actual.suggestionCount, 1)
            XCTAssertEqual(requests.snapshot.count, 1)
        }
    }

    @MainActor
    func testSupportingSourceFontKeepsItsOwnWeight() throws {
        let regular = try primaryFont()
        let bold = try XCTUnwrap(UIFont(name: "Helvetica-Bold", size: 32))
        func supportingFont(rawWeight: Double) -> UIFont {
            suggestedFont(from: FontFallbackFonts.automaticFont(rawWeight: rawWeight), for: "直", language: "ja")
        }
        let regularSupporting = supportingFont(rawWeight: 400)
        let boldSupporting = supportingFont(rawWeight: 700)

        // Shape each supporting font directly as a control. Stopping fallback
        // ensures these controls actually cover the requested character.
        Rive.fontFallback = .custom { _ in .stop }
        let regularControl = FontFallbackTestSupport.shapedGlyphs(
            for: "直", font: regularSupporting, language: "ja"
        )
        let boldControl = FontFallbackTestSupport.shapedGlyphs(
            for: "直", font: boldSupporting, language: "ja"
        )
        for control in [regularControl, boldControl] {
            XCTAssertEqual(control.count, 1)
            XCTAssertNotEqual(control.first?.glyph, 0)
        }
        let regularOutlines = regularControl.map(\.outline)
        let boldOutlines = boldControl.map(\.outline)
        XCTAssertNotEqual(regularOutlines, boldOutlines, "Source font weight controls must differ")

        for (primary, sourceFont, expected) in [
            (bold, regularSupporting, regularOutlines),
            (regular, boldSupporting, boldOutlines),
        ] {
            let requests = FontFallbackRequests()
            let source = Rive.FontFallback.Source.font(sourceFont)
            Rive.fontFallback = requests.recording { _ in .prefer(source) }
            let actual = FontFallbackTestSupport.search(
                for: "直", font: primary, language: "ja", systemLanguages: ["ja"]
            )
            XCTAssertEqual(actual.shapedGlyphs.map(\.outline), expected)
            XCTAssertEqual(actual.requestCount, 1)
            XCTAssertEqual(actual.suggestionCount, 0)
            XCTAssertEqual(requests.snapshot.count, 1)
        }
    }

    @MainActor
    func testReentrantSearchesKeepTheirStartingWeightsWithASharedSource() throws {
        let regular = try primaryFont()
        let bold = try XCTUnwrap(UIFont(name: "Helvetica-Bold", size: 32))
        Rive.fontFallback = .automatic
        let regularOutlines = FontFallbackTestSupport.shapedGlyphs(
            for: "直", font: regular, language: "ja"
        ).map(\.outline)
        let boldOutlines = FontFallbackTestSupport.shapedGlyphs(
            for: "直", font: bold, language: "ja"
        ).map(\.outline)
        XCTAssertNotEqual(regularOutlines, boldOutlines, "Weight controls must differ")

        let requests = FontFallbackRequests()
        let source = Rive.FontFallback.Source.font(regular)
        Rive.fontFallback = requests.recording { request in
            if request.weight == .bold {
                // Starting another search inside the resolver must not replace
                // the outer search's weight, even when both return one source.
                let nested = FontFallbackTestSupport.shapedGlyphs(
                    for: "直", font: regular, language: "ja"
                )
                XCTAssertEqual(nested.map(\.outline), regularOutlines)
            }
            return .prefer(source)
        }

        let actual = FontFallbackTestSupport.shapedGlyphs(for: "直", font: bold, language: "ja")
        XCTAssertEqual(actual.map(\.outline), boldOutlines)
        XCTAssertEqual(requests.snapshot.map(\.rawWeight), [700, 400])
    }

    @MainActor
    func testSupportedPrimaryFontDoesNotStartFallbackSearch() throws {
        let font = try primaryFont()
        let requests = FontFallbackRequests()
        Rive.fontFallback = requests.recording { _ in .stop }

        for languages in Self.languagePreferenceLists {
            let result = FontFallbackTestSupport.search(for: "A", font: font, systemLanguages: languages)
            XCTAssertEqual(result.glyphs.count, 1)
            XCTAssertNotEqual(result.glyphs.first, 0)
            XCTAssertEqual(result.requestCount, 0)
            XCTAssertEqual(result.suggestionCount, 0)
        }
        XCTAssertTrue(requests.snapshot.isEmpty)
    }

    @MainActor
    func testSupportingSourceFontTakesOneRequestRegardlessOfLanguageCount() throws {
        let font = try primaryFont()
        // Resolve a supporting font for this OS without depending on its name.
        // Fixture setup happens outside the measured runtime shaping work.
        let supportingFont = suggestedFont(from: font as CTFont, for: "直", language: "ja")
        let source = Rive.FontFallback.Source.font(supportingFont)

        for languages in Self.languagePreferenceLists {
            let requests = FontFallbackRequests()
            Rive.fontFallback = requests.recording { _ in .prefer(source) }

            let result = FontFallbackTestSupport.search(for: "直", font: font, systemLanguages: languages)
            XCTAssertEqual(result.glyphs.count, 1)
            XCTAssertNotEqual(result.glyphs.first, 0)
            XCTAssertEqual(result.requestCount, 1)
            XCTAssertEqual(result.suggestionCount, 0)
            XCTAssertEqual(requests.snapshot.count, 1)
            XCTAssertEqual(requests.snapshot.first?.languages.map(\.identifier), languages)
            XCTAssertNil(requests.snapshot.first?.textLanguage)
        }
    }

    @MainActor
    func testAutomaticFontSearchMakesOneSuggestionRegardlessOfLanguageCount() throws {
        let font = try primaryFont()

        for languages in Self.languagePreferenceLists {
            let requests = FontFallbackRequests()
            Rive.fontFallback = requests.recording()

            let result = FontFallbackTestSupport.search(for: "直", font: font, systemLanguages: languages)
            XCTAssertEqual(result.glyphs.count, 1)
            XCTAssertNotEqual(result.glyphs.first, 0)
            XCTAssertEqual(result.requestCount, 1)
            XCTAssertEqual(result.suggestionCount, 1)
            XCTAssertEqual(requests.snapshot.count, 1)
            XCTAssertEqual(requests.snapshot.first?.languages.map(\.identifier), languages)
            XCTAssertNil(requests.snapshot.first?.textLanguage)
        }
    }

    @MainActor
    func testSystemOptionsSuggestASupportingFontBeforeShaping() throws {
        let font = try primaryFont()
        let options = Rive.FontFallback.SystemFontOptions(design: .serif, weight: .semibold)
        Rive.fontFallback = .custom { _ in .prefer(.system(options)) }

        let result = FontFallbackTestSupport.search(for: "直", font: font, systemLanguages: ["ja"])
        XCTAssertEqual(result.glyphs.count, 1)
        XCTAssertNotEqual(result.glyphs.first, 0)
        // Match a supporting font on the first attempt instead of trying the
        // unsupported system base and relying on a second, automatic attempt.
        XCTAssertEqual(result.requestCount, 1)
        XCTAssertEqual(result.suggestionCount, 1)
    }

    @MainActor
    func testAutomaticFallbackUsesSecondaryLanguagePreference() throws {
        try assertSecondaryLanguagePreference(text: "直", policy: .automatic)
    }

    @MainActor
    func testSystemFallbackUsesSecondaryLanguagePreference() throws {
        try assertSecondaryLanguagePreference(text: "直", policy: .custom { _ in .prefer(.system()) })
    }

    @MainActor
    func testAutomaticCascadeKeepsLanguagePreferencesAfterEmojiSuggestion() throws {
        // Exercise one already-itemized Han fallback span. The suggestion for
        // its first missing scalar is an emoji font, and the remaining Han
        // characters must still use the configured language cascade.
        try assertSecondaryLanguagePreference(text: Self.mixedFallbackText, policy: .automatic, preitemizedHanRun: true)
    }

    /// Fails unless a later device language still chooses between Japanese
    /// and Chinese forms of `text` under `policy`.
    @MainActor
    private func assertSecondaryLanguagePreference(
        text: String,
        policy: Rive.FontFallback,
        preitemizedHanRun: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        Rive.fontFallback = policy
        let font = try primaryFont(file: file, line: line)

        // Use the OS's own regional forms as controls instead of fixing font
        // names or comparing glyph IDs that mean different things per font.
        let search: ([String]) -> FontFallbackSearchResult = { languages in
            FontFallbackTestSupport.search(
                for: text, font: font, systemLanguages: languages, preitemizedHanRun: preitemizedHanRun
            )
        }
        let japanese = search(["ja"])
        let chinese = search(["zh-Hans"])
        let englishThenJapanese = search(["en-US", "ja", "zh-Hans"])
        let englishThenChinese = search(["en-US", "zh-Hans", "ja"])

        // Core requests a font for each missing cluster on its own.
        for result in [japanese, chinese, englishThenJapanese, englishThenChinese] {
            XCTAssertEqual(result.glyphs.count, text.unicodeScalars.count, file: file, line: line)
            XCTAssertTrue(result.glyphs.allSatisfy { $0 != 0 }, file: file, line: line)
            XCTAssertEqual(result.requestCount, UInt64(text.count), file: file, line: line)
            // One suggestion per request, whatever the number of languages.
            XCTAssertEqual(result.suggestionCount, result.requestCount, file: file, line: line)
            assertHanOutlinesAreDrawn(result.shapedGlyphs, in: text, file: file, line: line)
        }
        let japaneseOutlines = japanese.shapedGlyphs.map(\.outline)
        let chineseOutlines = chinese.shapedGlyphs.map(\.outline)
        XCTAssertTrue(japaneseOutlines != chineseOutlines, "Regional controls must have different Han outlines", file: file, line: line)
        XCTAssertTrue(
            englishThenJapanese.shapedGlyphs.map(\.outline) == japaneseOutlines,
            "A secondary Japanese preference must select the Japanese forms", file: file, line: line
        )
        XCTAssertTrue(
            englishThenChinese.shapedGlyphs.map(\.outline) == chineseOutlines,
            "A secondary Chinese preference must select the Chinese forms", file: file, line: line
        )
    }

    /// Fails if a Han character in `text` has no outline, which would make
    /// comparing outlines meaningless.
    private func assertHanOutlinesAreDrawn(
        _ glyphs: [FontFallbackGlyph],
        in text: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let scalars = Array(text.unicodeScalars)
        let han = glyphs.filter { scalars[Int($0.textIndex)].properties.isIdeographic }
        XCTAssertEqual(han.count, scalars.filter(\.properties.isIdeographic).count, file: file, line: line)
        XCTAssertTrue(han.allSatisfy { !$0.outline.isEmpty }, file: file, line: line)
    }

    @MainActor
    func testAuthoredLanguageTakesPriorityOverSystemCascadePreferences() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()
        let japanese = FontFallbackTestSupport.search(for: "直", font: font, systemLanguages: ["ja"])
        let requests = FontFallbackRequests()
        Rive.fontFallback = requests.recording()
        let authored = FontFallbackTestSupport.search(
            for: "直", font: font, language: "ja",
            systemLanguages: ["en-US", "ja", "zh-Hans", "ja", "en-US"]
        )

        XCTAssertEqual(requests.snapshot.count, 1)
        let request = try XCTUnwrap(requests.snapshot.first)
        XCTAssertEqual(request.textLanguage, "ja")
        XCTAssertEqual(request.languages, ["ja", "en-US", "zh-Hans"])
        XCTAssertEqual(authored.glyphs.count, 1)
        XCTAssertNotEqual(authored.glyphs.first, 0)
        XCTAssertTrue(authored.shapedGlyphs.map(\.outline) == japanese.shapedGlyphs.map(\.outline))
        assertHanOutlinesAreDrawn(authored.shapedGlyphs, in: "直")
        XCTAssertEqual(authored.requestCount, 1)
        XCTAssertEqual(authored.suggestionCount, 1)
    }

    @MainActor
    func testSystemLanguageHintPrecedesDevicePreferencesButNotAuthoredLanguage() throws {
        let font = try primaryFont()
        Rive.fontFallback = .custom { _ in .prefer(.system()) }
        let japanese = FontFallbackTestSupport.search(for: "直", font: font, systemLanguages: ["ja"])
        let chinese = FontFallbackTestSupport.search(for: "直", font: font, systemLanguages: ["zh-Hans"])

        let options = Rive.FontFallback.SystemFontOptions(languageHint: "ja")
        Rive.fontFallback = .custom { _ in .prefer(.system(options)) }
        let hinted = FontFallbackTestSupport.search(
            for: "直", font: font, systemLanguages: ["en-US", "zh-Hans"]
        )
        let authored = FontFallbackTestSupport.search(
            for: "直", font: font, language: "zh-Hans", systemLanguages: ["en-US", "ja"]
        )

        XCTAssertTrue(japanese.shapedGlyphs.map(\.outline) != chinese.shapedGlyphs.map(\.outline))
        XCTAssertTrue(hinted.shapedGlyphs.map(\.outline) == japanese.shapedGlyphs.map(\.outline))
        XCTAssertTrue(authored.shapedGlyphs.map(\.outline) == chinese.shapedGlyphs.map(\.outline))
        for result in [japanese, chinese, hinted, authored] {
            assertHanOutlinesAreDrawn(result.shapedGlyphs, in: "直")
        }
        for result in [hinted, authored] {
            XCTAssertEqual(result.glyphs.count, 1)
            XCTAssertNotEqual(result.glyphs.first, 0)
            XCTAssertEqual(result.requestCount, 1)
            XCTAssertEqual(result.suggestionCount, 1)
        }
    }

    @MainActor
    func testSystemLanguageHintShapesTextWithoutALanguage() throws {
        // Futura has no Cyrillic, so this text falls back to the system font,
        // which draws some Cyrillic letters differently for Serbian and
        // Bulgarian.
        let font = try XCTUnwrap(UIFont(name: "Futura-Medium", size: 32))
        let text = "бгдп"
        Rive.fontFallback = .custom { _ in .prefer(.system()) }
        let unhinted = FontFallbackTestSupport.search(for: text, font: font, systemLanguages: ["en-US"])
        let serbian = FontFallbackTestSupport.search(
            for: text, font: font, language: "sr", systemLanguages: ["en-US"]
        )
        let bulgarian = FontFallbackTestSupport.search(
            for: text, font: font, language: "bg", systemLanguages: ["en-US"]
        )

        let options = Rive.FontFallback.SystemFontOptions(languageHint: "sr")
        Rive.fontFallback = .custom { _ in .prefer(.system(options)) }
        let hinted = FontFallbackTestSupport.search(for: text, font: font, systemLanguages: ["en-US"])
        let authored = FontFallbackTestSupport.search(
            for: text, font: font, language: "bg", systemLanguages: ["en-US"]
        )

        XCTAssertNotEqual(serbian.glyphs, unhinted.glyphs)
        XCTAssertNotEqual(bulgarian.glyphs, unhinted.glyphs)
        XCTAssertEqual(hinted.glyphs, serbian.glyphs)
        XCTAssertEqual(authored.glyphs, bulgarian.glyphs)
    }

    @MainActor
    func testSystemLanguageHintAppliesAfterEmojiSuggestion() throws {
        let font = try primaryFont()
        let controls = mixedSystemFallbackControls(font: font)
        let requests = FontFallbackRequests()
        let options = Rive.FontFallback.SystemFontOptions(languageHint: "ja")
        Rive.fontFallback = requests.recording { _ in .prefer(.system(options)) }

        // Each cluster is requested on its own. The Han characters that follow
        // the emoji must still use the source's hint.
        let hinted = FontFallbackTestSupport.search(
            for: Self.mixedFallbackText, font: font, systemLanguages: ["en-US", "zh-Hans"], preitemizedHanRun: true
        )

        assertMixedSystemFallback(hinted)
        XCTAssertTrue(hinted.shapedGlyphs.map(\.outline) == controls.japanese)
        XCTAssertEqual(requests.snapshot.count, Self.mixedFallbackText.count)
        for request in requests.snapshot {
            XCTAssertNil(request.textLanguage)
            XCTAssertEqual(request.languages, ["en-US", "zh-Hans"])
        }
    }

    @MainActor
    func testAuthoredLanguageOverridesSystemHintAfterEmojiSuggestion() throws {
        let font = try primaryFont()
        let controls = mixedSystemFallbackControls(font: font)
        let requests = FontFallbackRequests()
        let options = Rive.FontFallback.SystemFontOptions(languageHint: "ja")
        Rive.fontFallback = requests.recording { _ in .prefer(.system(options)) }

        let authored = FontFallbackTestSupport.search(
            for: Self.mixedFallbackText, font: font, language: "zh-Hans",
            systemLanguages: ["en-US", "ja"], preitemizedHanRun: true
        )

        assertMixedSystemFallback(authored)
        XCTAssertTrue(authored.shapedGlyphs.map(\.outline) == controls.chinese)
        XCTAssertEqual(requests.snapshot.count, Self.mixedFallbackText.count)
        for request in requests.snapshot {
            XCTAssertEqual(request.textLanguage, "zh-Hans")
            XCTAssertEqual(request.languages, ["zh-Hans", "en-US", "ja"])
        }
    }

    @MainActor
    func testSystemLanguageHintDoesNotLeakIntoTheNextSearch() throws {
        let font = try primaryFont()
        let controls = mixedSystemFallbackControls(font: font)
        let requests = FontFallbackRequests()
        let options = Rive.FontFallback.SystemFontOptions(languageHint: "ja")
        // Only requests from the first search receive the hint. Resolvers
        // run on shaping threads, so the phase is read under a lock.
        let isFirstSearch = Locked(true)
        Rive.fontFallback = requests.recording { _ in
            isFirstSearch.value
                ? .prefer(.system(options))
                : .prefer(.system())
        }

        let hinted = FontFallbackTestSupport.search(
            for: Self.mixedFallbackText, font: font, systemLanguages: ["en-US", "zh-Hans"], preitemizedHanRun: true
        )
        isFirstSearch.withLock { $0 = false }
        // Keep the policy assigned: a new search must not inherit state from
        // the preceding source when this response supplies no language hint.
        let unhinted = FontFallbackTestSupport.search(
            for: Self.mixedFallbackText, font: font, systemLanguages: ["en-US", "zh-Hans"], preitemizedHanRun: true
        )

        assertMixedSystemFallback(hinted)
        assertMixedSystemFallback(unhinted)
        XCTAssertTrue(hinted.shapedGlyphs.map(\.outline) == controls.japanese)
        XCTAssertTrue(unhinted.shapedGlyphs.map(\.outline) == controls.chinese)
        // No retries reach a custom resolver here, so it sees every request.
        XCTAssertEqual(requests.snapshot.count, Int(hinted.requestCount + unhinted.requestCount))
        for request in requests.snapshot {
            XCTAssertNil(request.textLanguage)
            XCTAssertEqual(request.languages, ["en-US", "zh-Hans"])
        }
    }

    /// Returns the Japanese and Chinese outlines of `mixedFallbackText`
    /// under a system source, as controls.
    @MainActor
    private func mixedSystemFallbackControls(
        font: UIFont,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> (japanese: [Data], chinese: [Data]) {
        Rive.fontFallback = .custom { _ in .prefer(.system()) }
        let japanese = FontFallbackTestSupport.search(
            for: Self.mixedFallbackText, font: font, systemLanguages: ["en-US", "ja", "zh-Hans"],
            preitemizedHanRun: true
        )
        let chinese = FontFallbackTestSupport.search(
            for: Self.mixedFallbackText, font: font, systemLanguages: ["en-US", "zh-Hans", "ja"],
            preitemizedHanRun: true
        )
        assertMixedSystemFallback(japanese, file: file, line: line)
        assertMixedSystemFallback(chinese, file: file, line: line)
        let japaneseOutlines = japanese.shapedGlyphs.map(\.outline)
        let chineseOutlines = chinese.shapedGlyphs.map(\.outline)
        XCTAssertTrue(japaneseOutlines != chineseOutlines, "Regional controls must differ", file: file, line: line)
        return (japaneseOutlines, chineseOutlines)
    }

    /// Fails unless `result` is one color glyph and two plain glyphs, with
    /// one request for each.
    @MainActor
    private func assertMixedSystemFallback(
        _ result: FontFallbackSearchResult,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(result.shapedGlyphs.map(\.textIndex), [0, 1, 2], file: file, line: line)
        XCTAssertEqual(result.shapedGlyphs.map(\.hasColorGlyphs), [true, false, false], file: file, line: line)
        XCTAssertTrue(result.glyphs.allSatisfy { $0 != 0 }, file: file, line: line)
        XCTAssertEqual(result.requestCount, UInt64(Self.mixedFallbackText.count), file: file, line: line)
        XCTAssertEqual(result.suggestionCount, result.requestCount, file: file, line: line)
    }
#endif

    @MainActor
    func testSystemSourcesUseTheSelectedDesign() throws {
        let designs: [(Rive.FontFallback.Design, UIFontDescriptor.SystemDesign)] = [
            (.default, .default),
            (.rounded, .rounded),
            (.monospaced, .monospaced),
            (.serif, .serif),
        ]

        for (design, nativeDesign) in designs {
            let font = try resolveSystemSource(.system(.init(design: design))) as UIFont
            let descriptor = try XCTUnwrap(
                UIFont.systemFont(ofSize: font.pointSize).fontDescriptor.withDesign(nativeDesign)
            )
            let expected = UIFont(descriptor: descriptor, size: font.pointSize)

            XCTAssertEqual(font.fontName, expected.fontName)
        }
    }

    @MainActor
    func testSystemSourcesAreDrawnAtTheSelectedWeight() throws {
        // The platform's weights of the same names aren't at these numbers.
        // The cases at exactly a named weight.
        let weights = Self.coreWeightCases.prefix(9)
        for design in [.default, .rounded] as [Rive.FontFallback.Design] {
            for (_, weight, drawn) in weights {
                let source = Rive.FontFallback.Source.system(.init(design: design, weight: weight))
                let font = try resolveSystemSource(source)
                XCTAssertEqual(try axisValue("wght", of: font), drawn, accuracy: 0.5, "\(design) \(drawn)")
            }
        }
    }

    @MainActor
    func testSystemSourcesAndTheirSuggestionsGetHeavierWithTheSelectedWeight() throws {
        // The platform orders thin and ultra-light the other way round.
        var previous: (source: CGFloat, suggestion: CGFloat)?
        for (_, weight, drawn) in Self.coreWeightCases.prefix(9) {
            let font = try resolveSystemSource(.system(.init(weight: weight)))
            let suggestion = suggestedFont(from: font, for: "直", language: "ja") as CTFont
            let weights = (source: weightTrait(of: font), suggestion: weightTrait(of: suggestion))
            if let previous {
                XCTAssertGreaterThan(weights.source, previous.source, "Source at \(drawn)")
                XCTAssertGreaterThanOrEqual(weights.suggestion, previous.suggestion, "Suggestion at \(drawn)")
            }
            previous = weights
        }
    }

    @MainActor
    func testSystemSourceUsesTheNearestWeightADesignHas() throws {
        // The serif design has nothing lighter than regular.
        let source = Rive.FontFallback.Source.system(.init(design: .serif, weight: .thin))
        let font = try resolveSystemSource(source)
        XCTAssertEqual(try axisValue("wght", of: font), 400, accuracy: 0.5)
    }

    @MainActor
    func testAutomaticFontIsDrawnAtTheNearestHundred() throws {
        for value in Self.coreWeightCases {
            let font = FontFallbackFonts.automaticFont(rawWeight: value.raw)
            XCTAssertEqual(try axisValue("wght", of: font), value.drawn, accuracy: 0.5, "Core weight \(value.raw)")
        }
    }

    @MainActor
    func testRequestWeightCanPreserveTheAutomaticFontWeight() throws {
        let requests = FontFallbackRequests()
        Rive.fontFallback = requests.recording { request in .prefer(.system(.init(weight: request.weight))) }

        for value in Self.coreWeightCases {
            let selection = resolveHan(rawWeight: value.raw)
            let request = try XCTUnwrap(requests.snapshot.last)
            XCTAssertEqual(request.rawWeight, value.raw)
            XCTAssertEqual(request.weight, value.weight)

            let customFont = try systemFont(of: selection)
            let automaticFont = FontFallbackFonts.automaticFont(rawWeight: value.raw)
            XCTAssertEqual(
                try axisValue("wght", of: customFont),
                try axisValue("wght", of: automaticFont),
                accuracy: 0.001,
                "Core weight \(value.raw)"
            )
            XCTAssertEqual(try axisValue("wght", of: customFont), value.drawn, accuracy: 0.5)
        }
        XCTAssertEqual(requests.snapshot.count, Self.coreWeightCases.count)
    }

    @MainActor
    func testSystemOptionsApplyWidthWithoutLosingWeight() throws {
        guard #available(iOS 16, *) else {
            throw XCTSkip("Native system font width constants require iOS 16")
        }
        let widths: [(Rive.FontFallback.Width, UIFont.Width)] = [
            (.compressed, .compressed),
            (.condensed, .condensed),
            (.standard, .standard),
            (.expanded, .expanded),
        ]

        for (width, nativeWidth) in widths {
            let options = Rive.FontFallback.SystemFontOptions(weight: .bold, width: width)
            let font = try resolveSystemSource(.system(options))

            // The platform's own font of that width, whose weight differs.
            let native = UIFont.systemFont(ofSize: 20, weight: .bold, width: nativeWidth)
            XCTAssertEqual(
                try axisValue("wdth", of: font), try axisValue("wdth", of: native as CTFont), accuracy: 0.001, "\(width)"
            )
            XCTAssertEqual(try axisValue("wght", of: font), 700, accuracy: 0.5, "\(width)")
        }
    }

    /// The system font a policy that prefers `source` starts a search from.
    @MainActor
    private func resolveSystemSource(_ source: Rive.FontFallback.Source) throws -> CTFont {
        Rive.fontFallback = .custom { _ in .prefer(source) }
        return try systemFont(of: resolveHan())
    }

    /// Asks the assigned policy where a search for a Japanese Han character,
    /// missing from a font at `rawWeight`, starts.
    private func resolveHan(rawWeight: Double = 400) -> FontFallbackSelection {
        FontFallbackBridge.resolve(
            missingScalar: 0x76F4,
            languages: ["ja"],
            textLanguage: nil,
            script: 0x48616E69,
            rawWeight: rawWeight
        )
    }

    /// The system font `selection` asks for a suggestion from. Fails the test
    /// for any other selection.
    private func systemFont(
        of selection: FontFallbackSelection,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> CTFont {
        guard case let .system(font, _) = selection else {
            XCTFail("Expected a system font selection, got \(selection)", file: file, line: line)
            throw XCTSkip("No system font to check")
        }
        return font
    }

    /// The weight in `font`'s traits, on the platform's scale from -1 to 1.
    private func weightTrait(of font: CTFont) -> CGFloat {
        let traits = CTFontCopyTraits(font) as? [CFString: Any]
        return traits?[kCTFontWeightTrait] as? CGFloat ?? 0
    }

    /// The value `font` is drawn at on the variation axis with the
    /// four-character `tag`, such as `wght` or `wdth`.
    private func axisValue(
        _ tag: String,
        of font: CTFont,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> Double {
        // An axis is identified by its tag, read as a big-endian number.
        let identifier = NSNumber(value: tag.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        if let variation = CTFontCopyVariation(font) as? [NSNumber: NSNumber],
           let value = variation[identifier] {
            return value.doubleValue
        }
        // Core Text leaves out an axis at its default.
        let axes = try XCTUnwrap(
            CTFontCopyVariationAxes(font) as? [[CFString: Any]], file: file, line: line
        )
        let axis = try XCTUnwrap(
            axes.first { $0[kCTFontVariationAxisIdentifierKey] as? NSNumber == identifier }, file: file, line: line
        )
        return try XCTUnwrap(axis[kCTFontVariationAxisDefaultValueKey] as? NSNumber, file: file, line: line).doubleValue
    }

    @MainActor
    func testReplacingPolicyReshapesAnExistingArtboard() throws {
        Rive.fontFallback = .automatic
        let file = try RiveFile(testfileName: "testtext")
        let artboard = try file.artboard(fromName: "New Artboard")
        artboard.textRun("MyRun")?.setText("直")
        artboard.advance(by: 0)

        let requests = FontFallbackRequests()
        Rive.fontFallback = requests.recording()
        artboard.advance(by: 0)
        let request = try XCTUnwrap(requests.snapshot.first)
        XCTAssertNil(request.textLanguage)
        XCTAssertEqual(request.languages.map(\.identifier), Locale.preferredLanguages)

        let count = requests.snapshot.count
        Rive.fontFallback = .automatic
        artboard.advance(by: 0)
        XCTAssertEqual(requests.snapshot.count, count)
    }

    @MainActor
    func testLocaleChangeKeepsShapedTextWhenLanguagesAreUnchanged() throws {
        let requests = FontFallbackRequests()
        Rive.fontFallback = requests.recording()
        let file = try RiveFile(testfileName: "testtext")
        let artboard = try file.artboard(fromName: "New Artboard")
        artboard.textRun("MyRun")?.setText("直")
        artboard.advance(by: 0)
        let count = requests.snapshot.count
        XCTAssertGreaterThan(count, 0)

        // A locale change that keeps the preferred languages, such as a new
        // region, leaves shaped text as it is.
        let generation = FontFallbackTestSupport.fallbackFontsGeneration
        NotificationCenter.default.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        artboard.advance(by: 0)
        XCTAssertEqual(FontFallbackTestSupport.fallbackFontsGeneration, generation)
        XCTAssertEqual(requests.snapshot.count, count)
    }

    @MainActor
    func testFallbackFontKeepsItsIdentityAcrossManyLanguageOrders() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()
        func fallbackFont(_ index: Int) throws -> FontFallbackFontToken {
            try XCTUnwrap(FontFallbackTestSupport.fallbackFonts(for: "直", font: font, language: "x-language-\(index)").first)
        }
        // Each text language is a new language order. Core only joins
        // neighboring clusters that get the same font, so other orders must
        // not release the first order's font.
        let first = try fallbackFont(0)
        for index in 1...10 {
            _ = try fallbackFont(index)
        }
        XCTAssertEqual(try fallbackFont(0), first)
    }

    @MainActor
    func testFontSourceKeepsItsOwnAxisValues() throws {
        // The system font's black is 1000 on its weight axis, not 900, and
        // its optical size follows its point size.
        let black = UIFont.systemFont(ofSize: 20, weight: .black)
        let source = Rive.FontFallback.Source.font(black)
        Rive.fontFallback = .custom { _ in .prefer(source) }
        // Latin only, so the text goes through fallback.
        let font = try XCTUnwrap(UIFont(name: "Zapfino", size: 32))
        // Letters with upright stems, which the font doesn't kern, so each
        // advance is the glyph's own.
        let glyphs = FontFallbackTestSupport.positionedGlyphs(for: "НИМШЦ", font: font, language: "")
        XCTAssertEqual(glyphs.count, 5)

        assertAdvances(of: glyphs, matchOwnAxisValuesOf: black, runSize: font.pointSize)
    }

    /// Fails unless each glyph's advance is the one `font` has for it at its own
    /// variation axis values, such as the system font's black at 1000 on its
    /// weight axis rather than OpenType's 900.
    ///
    /// - Parameters:
    ///   - glyphs: Glyphs shaped in `font` at `runSize`, with no kerning between
    ///     them.
    ///   - font: The native font the glyphs were shaped in.
    ///   - runSize: The text run's size.
    private func assertAdvances(
        of glyphs: [FontFallbackGlyph],
        matchOwnAxisValuesOf font: UIFont,
        runSize: CGFloat,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // Rive measures fonts at 2048 points and scales to the run's size.
        let measured = CTFontCreateCopyWithAttributes(font as CTFont, 2048, nil, nil)
        var identifiers = glyphs.map { CGGlyph($0.glyph) }
        var advances = [CGSize](repeating: .zero, count: identifiers.count)
        CTFontGetAdvancesForGlyphs(measured, .horizontal, &identifiers, &advances, identifiers.count)
        for (glyph, advance) in zip(glyphs, advances) {
            XCTAssertEqual(glyph.advance, advance.width * runSize / 2048, accuracy: 0.1, file: file, line: line)
        }
    }

    func testFontAssetKeepsItsNamedWeightAndWidth() {
        // A system font supplied as a font asset is shaped by HarfBuzz at the
        // weight and width it is given, whichever shaper its fallback uses.
        // Only fallback fonts take a native font's own axis values.
        let font = UIFont.systemFont(ofSize: 20, weight: .semibold)
        let harfBuzz = FontFallbackTestSupport.advances(for: "Hello", authoredIn: font, systemShaper: false)
        let systemShaper = FontFallbackTestSupport.advances(for: "Hello", authoredIn: font, systemShaper: true)
        XCTAssertEqual(harfBuzz.count, 5)
        XCTAssertEqual(systemShaper, harfBuzz)
    }

#if RIVE_APPLE_TESTING
    @MainActor
    func testAutomaticFallbackPositionsArabicAsCoreTextDoes() throws {
        Rive.fontFallback = .automatic
        let font = try primaryFont()
        // HarfBuzz shapes the word with the suggested font, measured at the
        // instance Core Text draws, so both place the glyphs alike.
        let harfBuzz = FontFallbackTestSupport.positionedGlyphs(for: "سلام", font: font, language: "ar")
        let coreText = withCoreTextFallbackShaping {
            FontFallbackTestSupport.positionedGlyphs(for: "سلام", font: font, language: "ar")
        }
        XCTAssertEqual(harfBuzz.map(\.glyph), coreText.map(\.glyph))
        XCTAssertEqual(harfBuzz.count, 3)
        for (glyph, reference) in zip(harfBuzz, coreText) {
            XCTAssertEqual(glyph.position.x, reference.position.x, accuracy: 0.1)
            XCTAssertEqual(glyph.position.y, reference.position.y, accuracy: 0.1)
        }
    }

    @MainActor
    func testSystemSourceSpacingMatchesTheFontCoreTextDraws() throws {
        // The system font covers Cyrillic itself, so HarfBuzz shapes it, and
        // Core Text draws it. Its weight and width axes don't follow the
        // OpenType scale, so HarfBuzz must measure Core Text's instance.
        Rive.fontFallback = .custom { _ in
            .prefer(.system(.init(weight: .black, width: .condensed)))
        }
        // Latin only, so the text goes through fallback.
        let font = try XCTUnwrap(UIFont(name: "Zapfino", size: 32))
        let text = "Привет"
        let harfBuzz = FontFallbackTestSupport.positionedGlyphs(for: text, font: font, language: "")
        let coreText = withCoreTextFallbackShaping {
            FontFallbackTestSupport.positionedGlyphs(for: text, font: font, language: "")
        }
        XCTAssertEqual(harfBuzz.count, text.count)
        XCTAssertEqual(harfBuzz.map(\.glyph), coreText.map(\.glyph))
        for (glyph, reference) in zip(harfBuzz, coreText) {
            XCTAssertEqual(glyph.advance, reference.advance, accuracy: 0.1)
        }
    }
#endif

    @MainActor
    func testWorkerStateMachineUsesTheSamePolicy() async throws {
        let called = expectation(description: "Worker requested a fallback")
        called.assertForOverFulfill = false
        let requests = FontFallbackRequests()
        Rive.fontFallback = requests.recording { request in
            called.fulfill()
            return .prefer(.system(.init(weight: .semibold)))
        }

        // The fixture embeds only A...G. Replace a character without changing
        // the serialized string lengths so normal state-machine advancement
        // must request a fallback for H.
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "fallback_fonts", withExtension: "riv"))
        var data = try Data(contentsOf: url)
        let original = Data("ABCDEFG".utf8)
        let replacement = Data("ABCDEFH".utf8)
        var replacements = 0
        while let range = data.range(of: original) {
            data.replaceSubrange(range, with: replacement)
            replacements += 1
        }
        XCTAssertEqual(replacements, 4)

        let worker = try await Worker()
        let file = try await File(source: .data(data), worker: worker)
        let artboard = try await file.createArtboard()
        let stateMachine = try await artboard.createStateMachine()
        stateMachine.advance(by: 0)
        await fulfillment(of: [called], timeout: 1)
        XCTAssertTrue(requests.snapshot.contains { $0.missingScalar == "H".unicodeScalars.first })
        withExtendedLifetime(stateMachine) {}
    }
}
