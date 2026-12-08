// Copyright © 2026 Rive. All rights reserved.

import CoreText
import Foundation
#if canImport(UIKit) || RIVE_MAC_CATALYST
import UIKit
#else
import AppKit
#endif

/// The text of one fallback request.
///
/// `cluster` points at core's storage, so a value is only valid during the
/// request it was made for.
struct FontFallbackMissingText {
    let missingScalar: UInt32
    let cluster: UnsafeBufferPointer<UInt32>

    /// Whether the cluster holds the emoji variation selector U+FE0F (UTS #51).
    var asksForEmojiPresentation: Bool {
        cluster.contains(0xFE0F)
    }
}

/// Chooses the system's fonts for fallback text, and keeps the Rive fonts made
/// from them, so that equal requests return one font.
///
/// Core shapes neighboring clusters together only when they picked the same
/// font object. A new font for each cluster would shape every cluster alone,
/// breaking joining scripts such as Arabic. Fonts keep their identity until
/// what chooses fallback fonts changes (see `removeAll()`).
///
/// Fonts are cached by language order and released only then, because a font
/// released while text shapes with it would stop neighboring clusters
/// joining. Apps use few orders: the device's languages, those of authored or
/// bound text, and a policy's language hints.
enum FontFallbackFonts {
    /// A native font as a dictionary key, compared by its attributes.
    private struct FontKey: Hashable {
        let font: CTFont

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.font === rhs.font || CFEqual(lhs.font, rhs.font)
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(CFHash(font))
        }
    }

    /// Identifies an ending font within one language order.
    ///
    /// The suggested font is compared before its cascade is attached,
    /// because CFEqual on a font with a cascade compares every font in the
    /// list.
    private struct EndingFontKey: Hashable {
        let suggested: FontKey
        let cascadeBase: FontKey
    }

    /// The fallback fonts cached for one language order.
    private struct LanguageFonts {
        /// The fonts returned to core.
        var endingFonts: [EndingFontKey: _RiveFontFallbackFont] = [:]
        var cascadingFonts: [FontKey: CTFont] = [:]
    }

    /// Guards everything below.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fontsByLanguages: [[String]: LanguageFonts] = [:]
    /// The fonts an application supplies, which shape alone.
    nonisolated(unsafe) private static var sourceFonts: [FontKey: _RiveFontFallbackFont] = [:]

    /// Returns the cached font that shapes with `font` alone, or nil when it
    /// can't be made.
    static func sourceFont(_ font: CTFont) -> _RiveFontFallbackFont? {
        let key = FontKey(font: font)
        // Created under the lock, so that racing threads share one font.
        return lock.withLock {
            if let cached = sourceFonts[key] {
                return cached
            }
            let created = _RiveFontFallbackFont(nativeFont: font, endsSearch: false, shapingLanguage: nil)
            sourceFonts[key] = created
            return created
        }
    }

    /// Returns the cached font that ends a search for `text`, or nil when it
    /// can't be made.
    ///
    /// It is the font Core Text suggests for `text`, searching from `base`.
    /// HarfBuzz shapes the text it covers, and Core Text shapes the rest with
    /// the cascade of `base` for `languages`. Both shape in the first of
    /// `languages`.
    static func endingFont(
        from base: CTFont,
        for text: FontFallbackMissingText,
        languages: [String]
    ) -> _RiveFontFallbackFont? {
        let suggested = suggestedFont(from: base, for: text, languages: languages)
        let key = EndingFontKey(suggested: FontKey(font: suggested), cascadeBase: FontKey(font: base))
        return lock.withLock {
            if let cached = fontsByLanguages[languages]?.endingFonts[key] {
                return cached
            }
            let created = _RiveFontFallbackFont(
                nativeFont: font(suggested, withCascadeOf: base, languages: languages),
                endsSearch: true,
                shapingLanguage: languages.first
            )
            fontsByLanguages[languages, default: LanguageFonts()].endingFonts[key] = created
            return created
        }
    }

    /// Releases every cached font. Text being shaped meanwhile can get fonts
    /// from both sides of the clear, so callers must move core's fallback
    /// generation afterwards.
    static func removeAll() {
        lock.withLock {
            fontsByLanguages = [:]
            sourceFonts = [:]
        }
    }

    /// Returns `base` with its cascade for `languages` attached.
    ///
    /// Requests share one object for each base font and language order:
    /// attaching a cascade is slow, and Core Text only remembers its
    /// suggestions for a font object it has seen before.
    private static func cascadingFont(from base: CTFont, languages: [String]) -> CTFont {
        let key = FontKey(font: base)
        return lock.withLock {
            if let cached = fontsByLanguages[languages]?.cascadingFonts[key] {
                return cached
            }
            let created = font(base, withCascadeOf: base, languages: languages)
            fontsByLanguages[languages, default: LanguageFonts()].cascadingFonts[key] = created
            return created
        }
    }

    /// Returns `font` with the cascade list of `base` for `languages`
    /// attached, or `font` unchanged when `base` has none.
    private static func font(_ font: CTFont, withCascadeOf base: CTFont, languages: [String]) -> CTFont {
        guard let cascade = CTFontCopyDefaultCascadeListForLanguages(base, languages as CFArray),
              CFArrayGetCount(cascade) > 0
        else {
            return font
        }
        let descriptor = CTFontDescriptorCreateWithAttributes(
            [kCTFontCascadeListAttribute: cascade] as CFDictionary
        )
        return CTFontCreateCopyWithAttributes(font, 0, nil, descriptor)
    }

    /// Returns the font Core Text suggests for a request.
    ///
    /// Core Text is asked about the whole cluster, so that it applies
    /// Unicode's emoji rules (UTS #51): U+FE0F asks for emoji presentation,
    /// U+FE0E for text, and a sequence such as a keycap is one emoji. It is
    /// asked about the missing character alone when its answer for the cluster
    /// lacks that character.
    private static func suggestedFont(
        from base: CTFont,
        for text: FontFallbackMissingText,
        languages: [String]
    ) -> CTFont {
        let cascading = cascadingFont(from: base, languages: languages)
        let missing = utf16([text.missingScalar])
        if text.cluster.count > 1 {
            let font = coreTextSuggestion(from: cascading, for: utf16(text.cluster), language: languages.first)
            if hasGlyph(font, for: missing) {
                return font
            }
        }
        return coreTextSuggestion(from: cascading, for: missing, language: languages.first)
    }

    /// Returns the font Core Text suggests for `text`, or `cascading` when it
    /// can't be asked.
    private static func coreTextSuggestion(from cascading: CTFont, for text: [UniChar], language: String?) -> CTFont {
        let string = text.withUnsafeBufferPointer {
            CFStringCreateWithCharacters(nil, $0.baseAddress, $0.count)
        }
        guard let string else {
            return cascading
        }
        // `language` is only one localization hint. The cascade on
        // `cascading` carries the full preference order.
        return CTFontCreateForStringWithLanguage(
            cascading, string, CFRange(location: 0, length: text.count), language as CFString?
        )
    }

    private static func hasGlyph(_ font: CTFont, for character: [UniChar]) -> Bool {
        var glyphs = [CGGlyph](repeating: 0, count: character.count)
        return CTFontGetGlyphsForCharacters(font, character, &glyphs, character.count)
    }

    private static func utf16<Scalars: Collection>(_ scalars: Scalars) -> [UniChar]
    where Scalars.Element == UInt32 {
        var units: [UniChar] = []
        units.reserveCapacity(scalars.count * 2)
        for scalar in scalars {
            if scalar > 0xFFFF {
                units.append(UniChar(truncatingIfNeeded: 0xD800 + ((scalar - 0x10000) >> 10)))
                units.append(UniChar(truncatingIfNeeded: 0xDC00 | (scalar & 0x3FF)))
            } else {
                units.append(UniChar(truncatingIfNeeded: scalar))
            }
        }
        return units
    }

    // MARK: System fonts

    /// The system font automatic fallback starts from.
    static func automaticFont(rawWeight: Double) -> CTFont {
        systemFont(Rive.FontFallback.SystemFontOptions(weight: .fromRawWeight(rawWeight)))
    }

    /// The options that decide which system font `systemFont(_:)` builds.
    private struct SystemFontKey: Hashable {
        let design: Rive.FontFallback.Design
        let weight: Rive.FontFallback.Weight
        let width: Rive.FontFallback.Width
    }

    private static let systemFontsLock = NSLock()
    /// Never cleared: system fonts don't change while the process runs.
    nonisolated(unsafe) private static var systemFonts: [SystemFontKey: CTFont] = [:]

    /// Returns the system font for `options`, building it on first use.
    static func systemFont(_ options: Rive.FontFallback.SystemFontOptions) -> CTFont {
        let key = SystemFontKey(design: options.design, weight: options.weight, width: options.width)
        return systemFontsLock.withLock {
            if let font = systemFonts[key] {
                return font
            }
            let font = makeSystemFont(options)
            systemFonts[key] = font
            return font
        }
    }

    private static func makeSystemFont(_ options: Rive.FontFallback.SystemFontOptions) -> CTFont {
        // Rive sizes the resulting glyphs to the text run when shaping.
        let size: CGFloat = 20
        // Start from the platform weight at the same place in Rive's order,
        // which is what a system font without a weight axis is left at.
        let named = options.weight.platformWeight
        let base = Rive.FontFallback.PlatformFont.systemFont(ofSize: size, weight: named)
        let design = PlatformFontDescriptor.SystemDesign(rawValue: options.design.platformValue)
        var descriptor = base.fontDescriptor.withDesign(design) ?? base.fontDescriptor
        var traits = descriptor.object(forKey: .traits) as? [PlatformFontDescriptor.TraitKey: Any] ?? [:]
        traits[.weight] = named.rawValue
        traits[.width] = options.width.platformValue
        descriptor = descriptor.addingAttributes([.traits: traits])

#if canImport(UIKit) || RIVE_MAC_CATALYST
        let font = Rive.FontFallback.PlatformFont(descriptor: descriptor, size: size)
#else
        let font = Rive.FontFallback.PlatformFont(descriptor: descriptor, size: size) ?? base
#endif
        // Then draw at exactly the requested weight, as `Weight` documents. The
        // axis identifier is its four-character tag.
        let weightAxis = NSNumber(value: 0x7767_6874) // wght
        let variation = CTFontDescriptorCreateWithAttributes([
            kCTFontVariationAttribute: [weightAxis: NSNumber(value: options.weight.openTypeValue)],
        ] as CFDictionary)
        return CTFontCreateCopyWithAttributes(font as CTFont, size, nil, variation)
    }
}
