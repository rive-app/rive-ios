// Copyright © 2026 Rive. All rights reserved.

import Foundation
import CoreText
#if canImport(UIKit) || RIVE_MAC_CATALYST
import UIKit
typealias PlatformFontDescriptor = UIFontDescriptor
#else
import AppKit
typealias PlatformFontDescriptor = NSFontDescriptor
#endif

public extension Rive {
    /// The font fallback policy used by all Rive views in this process,
    /// including views created with the legacy APIs.
    ///
    /// Until this property is assigned, fallback is automatic, unless the
    /// application assigns a legacy `RiveFont` fallback setting, which then
    /// chooses fallback fonts. Assigning `FontFallback.automatic` or
    /// `FontFallback.custom(_:)` replaces the legacy settings. Assigning a
    /// value read before any assignment restores that default.
    ///
    /// `RiveUIView` redraws with a new policy. Views created with the legacy
    /// APIs apply it on their next advance.
    static var fontFallback: FontFallback {
        get { FontFallbackBridge.policy }
        set { FontFallbackBridge.policy = newValue }
    }

    /// Chooses fonts for text that the font assigned to a run can't render.
    ///
    /// Assign `FontFallback.automatic` or `FontFallback.custom(_:)` to
    /// `Rive.fontFallback`.
    struct FontFallback: Sendable {
#if canImport(UIKit) || RIVE_MAC_CATALYST
        /// The UIKit font type accepted by `Source.font(_:)`.
        public typealias PlatformFont = UIFont
#else
        /// The AppKit font type accepted by `Source.font(_:)`.
        public typealias PlatformFont = NSFont
#endif

        enum Storage: Sendable {
            /// Stands for the default. See `initial`.
            case initial
            case automatic
            case custom(@Sendable (Request) -> Response)
        }

        let storage: Storage

        /// The policy `Rive.fontFallback` holds until it is assigned. See that
        /// property.
        static var initial: Self { Self(storage: .initial) }

        /// Chooses system fallback fonts using the text's language followed by
        /// the device's preferred languages. Legacy `RiveFont` fallback settings
        /// do not affect this policy.
        public static var automatic: Self { Self(storage: .automatic) }

        /// Chooses an initial source for each fallback search.
        ///
        /// Return `Response.automatic` to let the runtime choose,
        /// `Response.stop` to leave the unresolved glyphs missing, or
        /// `Response.prefer(_:)` to try a source first. Rive calls the resolver
        /// once for each cluster that needs fallback, and for a character
        /// followed by U+FE0F when the text's font has no color glyphs. It can
        /// ask about the same text again, so return the same response for
        /// equal requests.
        ///
        /// The resolver runs synchronously on the shaping thread, including
        /// worker threads, and may run concurrently. Prepare fonts before
        /// assigning the policy, avoid blocking work, and synchronize access to
        /// any shared mutable state it captures.
        ///
        /// This example follows the requested weight when choosing a system
        /// font for Japanese or Chinese:
        ///
        /// ```swift
        /// @MainActor
        /// func configureFontFallback() {
        ///     Rive.fontFallback = .custom { request in
        ///         for language in request.languages {
        ///             switch language.code {
        ///             case "ja", "zh":
        ///                 return .prefer(.system(.init(design: .serif, weight: request.weight)))
        ///             default:
        ///                 continue
        ///             }
        ///         }
        ///         return .automatic
        ///     }
        /// }
        /// ```
        public static func custom(
            _ resolve: @escaping @Sendable (Request) -> Response
        ) -> Self {
            Self(storage: .custom(resolve))
        }

        /// The text that started a fallback search, supplied to the resolver in
        /// `FontFallback.custom(_:)`.
        ///
        /// A search covers one cluster: a character together with any combining
        /// marks or joined characters, such as an emoji sequence.
        public struct Request: Sendable {
            /// The first Unicode scalar whose glyph is missing, or the cluster's
            /// first scalar when none is.
            public let missingScalar: Unicode.Scalar

            /// Ordered language preferences: the text's language, when set,
            /// followed by the device's preferred languages, without repeats.
            ///
            /// Identifiers are kept as supplied, such as `ja`, `zh-Hans`, or
            /// `en-US`. Use `Language.code`, `Language.script`, and
            /// `Language.region` to compare them.
            public let languages: [Language]

            /// The language authored or bound on the run or its Text, or `nil`
            /// when the text inherits device preferences. The runtime does not
            /// infer it from the characters.
            public let textLanguage: Language?

            /// The run's four-letter ISO 15924 script tag, when supplied.
            /// For example, `Hani` identifies Han script; it does not distinguish
            /// Japanese from Chinese. Use the language preferences for that.
            public let script: String?

            /// The weight of the font that started the search, rounded to the
            /// nearest named weight. Pass it as `SystemFontOptions.weight` to
            /// follow it.
            public var weight: Weight { Weight.fromRawWeight(rawWeight) }

            /// The exact weight, on the OpenType scale.
            let rawWeight: Double
        }

        /// A custom resolver's response to a fallback request.
        public struct Response: Sendable {
            enum Storage: Sendable {
                case automatic
                case prefer(Source)
                case stop
            }

            let storage: Storage

            /// Continues with system font selection using the request's language
            /// preferences and weight.
            public static var automatic: Self { Self(storage: .automatic) }

            /// Tries `source` first, then falls back automatically for anything
            /// it can't render.
            ///
            /// What happens depends on the source:
            ///
            /// - `Source.font(_:)`: Rive shapes the unresolved text with this
            ///   font. Characters the font supports use it. The rest continue to
            ///   automatic fallback, which starts from the request's weight, not
            ///   this font's. Your resolver is not called again for that text.
            /// - `Source.system(_:)`: The system picks fonts for the unresolved
            ///   text, starting from the described system font and following the
            ///   language preferences: the text's own language when it has one,
            ///   otherwise the options' `languageHint`, then the device's
            ///   languages. Its result is final; Rive doesn't search further.
            ///
            /// A character followed by the emoji selector U+FE0F, such as "❤️",
            /// is drawn by a color font when one has it, even when the text's
            /// own font has the character. A `Source.font(_:)` font draws it
            /// only when it has color glyphs.
            ///
            /// If Rive can't create a font from `source`, it uses automatic
            /// fallback instead.
            public static func prefer(_ source: Source) -> Self {
                Self(storage: .prefer(source))
            }

            /// Ends this fallback search, leaving its unresolved glyphs missing.
            public static var stop: Self { Self(storage: .stop) }
        }

        /// Supplies a font directly or describes a system font for Rive to build.
        public struct Source: Sendable {
            enum Storage: Sendable {
                case font(FontFallbackSourceFont)
                case system(SystemFontOptions)
            }

            let storage: Storage

            /// A specific font to try first. See `Response.prefer(_:)` for what
            /// happens when it can't render a character.
            ///
            /// The font keeps its own weight and design, and Rive shapes it at
            /// the text run's size. Create sources before assigning the policy
            /// and capture them in your resolver; a `Source` keeps its own copy
            /// of the font.
            public static func font(_ font: PlatformFont) -> Self {
                Self(storage: .font(FontFallbackSourceFont(font)))
            }

            /// A system font built from `options`, from which the system selects
            /// fonts for the unresolved text. See `Response.prefer(_:)`.
            ///
            /// The options describe the starting font. A font selected to cover
            /// missing characters may have a different design, weight, or width.
            public static func system(_ options: SystemFontOptions = .init()) -> Self {
                Self(storage: .system(options))
            }
        }

        /// The requested design of the starting font for a system source.
        ///
        /// Fonts selected for missing characters may use a different design.
        public struct Design: Hashable, Sendable {
            let platformValue: String

            private init(_ design: PlatformFontDescriptor.SystemDesign) {
                platformValue = design.rawValue
            }

            /// The platform's default system font design.
            public static var `default`: Self { Self(.default) }
            /// A design with rounded letterforms.
            public static var rounded: Self { Self(.rounded) }
            /// A design with fixed-width characters.
            public static var monospaced: Self { Self(.monospaced) }
            /// A design with serifs.
            public static var serif: Self { Self(.serif) }
        }

        /// The weight of the starting font for a system source, on the
        /// OpenType scale that Rive's fonts use, where 400 is regular and 700
        /// is bold.
        ///
        /// `thin` (100) is lighter than `ultraLight` (200), the reverse of
        /// `UIFont.Weight` and `NSFont.Weight`.
        ///
        /// The system font is drawn at exactly this weight, which can differ
        /// from the platform's weight of the same name. A design without a
        /// weight this light or heavy uses its nearest.
        public struct Weight: Hashable, Sendable {
            /// A multiple of 100 from 100 to 900.
            let openTypeValue: Int

            private init(openTypeValue: Int) {
                self.openTypeValue = openTypeValue
            }

            /// OpenType weight 100.
            public static var thin: Self { Self(openTypeValue: 100) }
            /// OpenType weight 200, also called extra-light.
            public static var ultraLight: Self { Self(openTypeValue: 200) }
            /// OpenType weight 300.
            public static var light: Self { Self(openTypeValue: 300) }
            /// OpenType weight 400.
            public static var regular: Self { Self(openTypeValue: 400) }
            /// OpenType weight 500.
            public static var medium: Self { Self(openTypeValue: 500) }
            /// OpenType weight 600.
            public static var semibold: Self { Self(openTypeValue: 600) }
            /// OpenType weight 700.
            public static var bold: Self { Self(openTypeValue: 700) }
            /// OpenType weight 800, also called extra-bold.
            public static var heavy: Self { Self(openTypeValue: 800) }
            /// OpenType weight 900.
            public static var black: Self { Self(openTypeValue: 900) }

            /// The platform's weight at the same place in Rive's order, from
            /// lightest to heaviest. Thin and ultra-light swap names.
            var platformWeight: PlatformFont.Weight {
                switch openTypeValue {
                case 100: return .ultraLight
                case 200: return .thin
                case 300: return .light
                case 400: return .regular
                case 500: return .medium
                case 600: return .semibold
                case 700: return .bold
                case 800: return .heavy
                default: return .black
                }
            }

            /// The weight nearest `rawWeight`.
            static func fromRawWeight(_ rawWeight: Double) -> Self {
                guard rawWeight.isFinite else {
                    return .regular
                }
                let lightest = Double(thin.openTypeValue)
                let heaviest = Double(black.openTypeValue)
                let nearest = (rawWeight / 100).rounded() * 100
                return Self(openTypeValue: Int(min(max(nearest, lightest), heaviest)))
            }
        }

        /// The requested width of the starting system font, when its design
        /// supports that width.
        public struct Width: Hashable, Sendable {
            private enum Storage: Hashable, Sendable {
                case compressed, condensed, standard, expanded
            }

            private let storage: Storage

            /// A width narrower than `Width.condensed`.
            public static var compressed: Self { Self(storage: .compressed) }
            /// A width narrower than `Width.standard`.
            public static var condensed: Self { Self(storage: .condensed) }
            /// The system font's standard width.
            public static var standard: Self { Self(storage: .standard) }
            /// A width wider than `Width.standard`.
            public static var expanded: Self { Self(storage: .expanded) }

            /// The descriptor width trait, which matches `UIFont.Width` and
            /// `NSFont.Width` where they exist.
            var platformValue: CGFloat {
                switch storage {
                case .compressed: return -0.3
                case .condensed: return -0.2
                case .standard: return 0
                case .expanded: return 0.2
                }
            }
        }

        /// Options for the system font a `Source.system(_:)` source starts from.
        ///
        /// For example, an older file without language hints can prefer Japanese
        /// fallback fonts while following the requested weight:
        ///
        /// ```swift
        /// @MainActor
        /// func configureJapaneseFallback() {
        ///     Rive.fontFallback = .custom { request in
        ///         .prefer(.system(.init(weight: request.weight, languageHint: "ja")))
        ///     }
        /// }
        /// ```
        public struct SystemFontOptions: Sendable {
            /// The starting font's design.
            public let design: Design
            /// The starting font's weight.
            public let weight: Weight
            /// The starting font's width.
            public let width: Width

            /// A language to prefer, and shape fallback text in, for text
            /// without an authored or bound language. It doesn't change the
            /// text's language. Use a tag such as `ja` or `zh-Hans`.
            public let languageHint: Language?

            // Add each new option as a parameter with a default value, so that
            // existing calls keep compiling.

            /// Creates options for a system fallback font. Pass `Request.weight`
            /// as `weight` to follow the font that started the search.
            public init(
                design: Design = .default,
                weight: Weight = .regular,
                width: Width = .standard,
                languageHint: Language? = nil
            ) {
                self.design = design
                self.weight = weight
                self.width = width
                self.languageHint = languageHint
            }
        }
    }
}

/// The font a `Source.font(_:)` source holds: a private copy, so the source
/// can be Sendable although the SDK's CTFont declaration isn't.
struct FontFallbackSourceFont: @unchecked Sendable {
    let font: CTFont

    init(_ font: Rive.FontFallback.PlatformFont) {
        self.font = CTFontCreateCopyWithAttributes(font as CTFont, 0, nil, nil)
    }
}
