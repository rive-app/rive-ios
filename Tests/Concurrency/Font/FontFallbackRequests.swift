// Copyright © 2026 Rive. All rights reserved.

import CoreText
import Foundation
import XCTest
@testable import RiveRuntime

/// A value that threads read and write under a lock, such as state a resolver
/// on a shaping thread shares with the test that assigned it.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        storage = value
    }

    var value: Value { withLock { $0 } }

    func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        try lock.withLock { try body(&storage) }
    }
}

/// Records the requests a custom resolver receives. Resolvers run on shaping
/// threads, possibly concurrently, so access is synchronized.
final class FontFallbackRequests: Sendable {
    private let values = Locked<[Rive.FontFallback.Request]>([])

    /// A policy that records each request and then answers it with `respond`,
    /// or with automatic fallback by default.
    func recording(
        _ respond: @escaping @Sendable (Rive.FontFallback.Request) -> Rive.FontFallback.Response = { _ in .automatic }
    ) -> Rive.FontFallback {
        .custom { request in
            self.values.withLock { $0.append(request) }
            return respond(request)
        }
    }

    var snapshot: [Rive.FontFallback.Request] { values.value }
}

extension FontFallbackTestSupport {
    static func glyphs(for text: String, font: UIFont, language: String) -> [UInt] {
        shapedGlyphs(for: text, font: font, language: language).map(\.glyph)
    }
}

#if RIVE_APPLE_TESTING
extension FontFallbackTestSupport {
    /// See `_search(for:font:language:systemLanguages:preitemizedHanRun:)`.
    static func search(
        for text: String,
        font: UIFont,
        language: String = "",
        systemLanguages: [String],
        preitemizedHanRun: Bool = false
    ) -> FontFallbackSearchResult {
        _search(
            for: text, font: font, language: language,
            systemLanguages: systemLanguages, preitemizedHanRun: preitemizedHanRun
        )
    }
}

extension FontFallbackSearchResult {
    var glyphs: [UInt] { shapedGlyphs.map(\.glyph) }
}
#endif

extension XCTestCase {
    /// The font that fallback tests author their text in. It has Latin
    /// characters only, so other text goes through fallback.
    func primaryFont(file: StaticString = #filePath, line: UInt = #line) throws -> UIFont {
        try XCTUnwrap(UIFont(name: "Helvetica", size: 32), file: file, line: line)
    }
}

/// Returns the font Core Text suggests, searching from `base`, for the first
/// character of `text` in `language`. Tests use it to find a font that has
/// the character without depending on the font's name.
func suggestedFont(from base: CTFont, for text: String, language: String) -> UIFont {
    CTFontCreateForStringWithLanguage(
        base, text as CFString, CFRange(location: 0, length: 1), language as CFString
    ) as UIFont
}
