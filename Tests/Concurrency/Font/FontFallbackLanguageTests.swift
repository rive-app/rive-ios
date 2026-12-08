// Copyright © 2026 Rive. All rights reserved.

import XCTest
@testable import RiveRuntime

final class FontFallbackLanguageTests: XCTestCase {
    private typealias Language = Rive.FontFallback.Language

    /// Returns fixed answers, so the language code rule can be tested without
    /// depending on how Foundation reads a particular identifier.
    private struct StubParser: LanguageIdentifierParser {
        let result: LanguageIdentifierComponents
        let knownLanguageCodes: Set<String>

        func components(of identifier: String) -> LanguageIdentifierComponents {
            result
        }

        func isKnownLanguageCode(_ code: String) -> Bool {
            knownLanguageCodes.contains(code)
        }
    }

    private static let wellFormedCases: [(identifier: String, code: String, script: String?, region: String?)] = [
        ("ja", "ja", nil, nil),
        ("zh-Hant-TW", "zh", "Hant", "TW"),
        ("zh_TW", "zh", nil, "TW"),
        ("ZH-hant", "zh", "Hant", nil),
        ("EN-us", "en", nil, "US"),
        ("es-419", "es", nil, "419"),
        ("yue-Hant-HK", "yue", "Hant", "HK"),
        ("en-US-u-ca-japanese", "en", nil, "US"),
        // Foundation reads a three-letter subtag as a region and ignores
        // subtags that are neither a script nor a region.
        ("ja-Lat", "ja", nil, "LAT"),
        ("ja-Lat1-JP", "ja", nil, nil),
        ("ja-Latn-J", "ja", "Latn", nil),
    ]

    /// Foundation accepts most of these as a language code, or as a region
    /// without a language.
    private static let malformedIdentifiers = [
        "", " ", "x", "123", "english", "🙂", "not a language", "-ja", "i-klingon", "und",
    ]

    /// Every parser that can run on this system, named for failure messages.
    private var parsers: [(name: String, parser: any LanguageIdentifierParser)] {
        var parsers: [(name: String, parser: any LanguageIdentifierParser)] = []
        if #available(iOS 16, macOS 13, tvOS 16, visionOS 1, *) {
            parsers.append(("Foundation", FoundationLanguageIdentifierParser()))
        }
#if os(iOS)
        parsers.append(("Legacy", LegacyLanguageIdentifierParser()))
#endif
        return parsers
    }

    func testEveryParserReadsWellFormedIdentifiers() {
        for (name, parser) in parsers {
            for expected in Self.wellFormedCases {
                let parsed = Language.components(of: expected.identifier, parser: parser)
                let message = "\(name) parser, \(expected.identifier)"
                XCTAssertEqual(parsed.code, expected.code, message)
                XCTAssertEqual(parsed.script, expected.script, message)
                XCTAssertEqual(parsed.region, expected.region, message)
            }
        }
    }

    func testEveryParserKeepsMalformedIdentifiersWithoutComponents() {
        for (name, parser) in parsers {
            for identifier in Self.malformedIdentifiers {
                let parsed = Language.components(of: identifier, parser: parser)
                let message = "\(name) parser, \(identifier.debugDescription)"
                XCTAssertNil(parsed.code, message)
                XCTAssertNil(parsed.script, message)
                XCTAssertNil(parsed.region, message)
            }
        }
    }

    func testUnknownOrUndeterminedCodeRemovesEveryComponent() {
        let cases = [
            LanguageIdentifierComponents(code: nil, script: "Latn", region: "JP"),
            LanguageIdentifierComponents(code: "zz", script: "Latn", region: "JP"),
            LanguageIdentifierComponents(code: "und", script: "Latn", region: "JP"),
        ]
        for components in cases {
            let parser = StubParser(result: components, knownLanguageCodes: ["ja", "und"])
            let parsed = Language.components(of: "ja-Latn-JP", parser: parser)
            XCTAssertNil(parsed.code, "\(components)")
            XCTAssertNil(parsed.script, "\(components)")
            XCTAssertNil(parsed.region, "\(components)")
        }
    }

    func testKnownCodeKeepsScriptAndRegionAsTheParserReadsThem() {
        let components = LanguageIdentifierComponents(code: "ja", script: "Latn", region: "LAT")
        let parser = StubParser(result: components, knownLanguageCodes: ["ja"])
        let parsed = Language.components(of: "ja-Latn-Lat", parser: parser)
        XCTAssertEqual(parsed.code, "ja")
        XCTAssertEqual(parsed.script, "Latn")
        XCTAssertEqual(parsed.region, "LAT")
    }

    func testDefaultParserIsTheNewestAvailable() {
        if #available(iOS 16, macOS 13, tvOS 16, visionOS 1, *) {
            XCTAssertTrue(Language.defaultParser is FoundationLanguageIdentifierParser)
        } else {
#if os(iOS)
            XCTAssertTrue(Language.defaultParser is LegacyLanguageIdentifierParser)
#endif
        }
    }

    func testCachedComponentsMatchTheDefaultParser() throws {
        // The first parser is the newest, which the public initializer uses.
        let parser = try XCTUnwrap(parsers.first).parser
        // The second pass reads each identifier's components from the cache.
        let identifiers = ["ja", "zh-Hant-TW", "en_US", "english", "", "und", "x-private"]
        for _ in 0..<2 {
            for identifier in identifiers {
                let language = Language(identifier: identifier)
                let expected = Language.components(of: identifier, parser: parser)
                XCTAssertEqual(language.code, expected.code, identifier)
                XCTAssertEqual(language.script, expected.script, identifier)
                XCTAssertEqual(language.region, expected.region, identifier)
            }
        }
    }

    func testStringLiteralMatchesIdentifierInitializer() {
        let literal: Language = "zh-Hant"
        XCTAssertEqual(literal, Language(identifier: "zh-Hant"))
    }

    @MainActor
    func testRequestsKeepMalformedPreferencesInOrder() throws {
        let previous = Rive.fontFallback
        defer { Rive.fontFallback = previous }
        let requests = FontFallbackRequests()
        Rive.fontFallback = requests.recording()

        _ = FontFallbackBridge.resolve(
            missingScalar: 0x76F4,
            languages: ["english", "ja", "-ja"],
            textLanguage: "english",
            script: 0,
            rawWeight: 400
        )

        let request = try XCTUnwrap(requests.snapshot.first)
        XCTAssertEqual(request.languages.map(\.identifier), ["english", "ja", "-ja"])
        XCTAssertEqual(request.languages.map(\.code), [nil, "ja", nil])
        XCTAssertEqual(request.textLanguage?.identifier, "english")
        XCTAssertNil(request.textLanguage?.code)
    }
}
