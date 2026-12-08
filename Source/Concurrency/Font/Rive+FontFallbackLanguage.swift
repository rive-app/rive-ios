// Copyright © 2026 Rive. All rights reserved.

import Foundation

public extension Rive.FontFallback {
    /// A language preference supplied with a fallback request.
    ///
    /// The identifier is kept exactly as supplied. Foundation reads its
    /// components, for example to tell Japanese text from Chinese text:
    ///
    /// ```swift
    /// switch language.code {
    /// case "ja":
    ///     return .prefer(.system(.init(design: .serif, weight: request.weight)))
    /// case "zh" where language.script == "Hant":
    ///     // A `Source.font(_:)` created before assigning the policy.
    ///     return .prefer(traditionalChineseSource)
    /// default:
    ///     return .automatic
    /// }
    /// ```
    ///
    /// Every component is `nil` when Foundation doesn't recognize the language
    /// code, such as for `english`.
    struct Language: Hashable, Sendable, ExpressibleByStringLiteral {
        /// The language tag exactly as supplied, such as `zh-Hant-TW` or `en_US`.
        public let identifier: String

        /// Read on first use: a resolver may create a language for every request.
        private var components: LanguageIdentifierComponents {
            Self.defaultComponents(of: identifier)
        }

        /// The lowercased ISO 639 language code, such as `zh`, or `nil` when
        /// Foundation doesn't recognize it or the language is undetermined
        /// (`und`).
        public var code: String? { components.code }

        /// The ISO 15924 script in the identifier, such as `Hant`. It is never
        /// inferred: `zh-TW` has no script, so use `region` for that distinction.
        public var script: String? { components.script }

        /// The region as Foundation reads it from the identifier, such as `TW`,
        /// or a three-digit UN M.49 area code, such as `419` for Latin America.
        public var region: String? { components.region }

        /// Creates a language from a BCP 47 tag such as `ja` or `zh-Hant-TW`.
        /// Underscore-separated identifiers such as `zh_TW` are also accepted.
        public init(identifier: String) {
            self.identifier = identifier
        }

        /// Creates a language from a string literal such as `"ja"`.
        public init(stringLiteral value: String) {
            self.init(identifier: value)
        }

        static func components(
            of identifier: String,
            parser: any LanguageIdentifierParser
        ) -> LanguageIdentifierComponents {
            let parsed = parser.components(of: identifier)
            // Foundation reads almost any leading subtag as a language code, such
            // as `english` or `123`. Keep components only for a code it
            // recognizes; `und` is recognized but means the language is
            // undetermined.
            if let code = parsed.code, code != "und", parser.isKnownLanguageCode(code) {
                return parsed
            }
            return LanguageIdentifierComponents()
        }

        /// Parses each identifier once, because requests repeat the same few
        /// languages.
        private static func defaultComponents(of identifier: String) -> LanguageIdentifierComponents {
            componentsLock.withLock {
                if let components = componentsByIdentifier[identifier] {
                    return components
                }
                let components = components(of: identifier, parser: defaultParser)
                componentsByIdentifier[identifier] = components
                return components
            }
        }

        private static let componentsLock = NSLock()
        nonisolated(unsafe) private static var componentsByIdentifier: [String: LanguageIdentifierComponents] = [:]

        /// The newest parser available at runtime.
        static let defaultParser: any LanguageIdentifierParser = {
#if os(iOS)
            if #available(iOS 16, *) {
                return FoundationLanguageIdentifierParser()
            }
            return LegacyLanguageIdentifierParser()
#else
            return FoundationLanguageIdentifierParser()
#endif
        }()
    }
}

/// The components that Foundation reads from a language identifier.
struct LanguageIdentifierComponents: Hashable, Sendable {
    var code: String?
    var script: String?
    var region: String?
}

/// Reads language identifiers with one generation of Foundation's locale APIs.
protocol LanguageIdentifierParser: Sendable {
    func components(of identifier: String) -> LanguageIdentifierComponents

    /// Whether Foundation recognizes `code` as an ISO 639 language code.
    func isKnownLanguageCode(_ code: String) -> Bool
}

/// Reads identifiers with `Locale.Language.Components`.
@available(iOS 16, macOS 13, tvOS 16, visionOS 1, *)
struct FoundationLanguageIdentifierParser: LanguageIdentifierParser {
    func components(of identifier: String) -> LanguageIdentifierComponents {
        let components = Locale.Language.Components(identifier: identifier)
        return LanguageIdentifierComponents(
            code: components.languageCode?.identifier,
            script: components.script?.identifier,
            region: components.region?.identifier
        )
    }

    func isKnownLanguageCode(_ code: String) -> Bool {
        Locale.LanguageCode(code).isISOLanguage
    }
}

#if os(iOS)
/// Reads identifiers with `Locale.components(fromIdentifier:)`, for iOS 14
/// and 15. Remove it once the minimum iOS version reaches 16.
struct LegacyLanguageIdentifierParser: LanguageIdentifierParser {
    /// A set, to avoid searching several hundred codes for every request.
    private static let knownLanguageCodes = Set(Locale.isoLanguageCodes)

    func components(of identifier: String) -> LanguageIdentifierComponents {
        let components = Locale.components(fromIdentifier: identifier)
        return LanguageIdentifierComponents(
            code: components[NSLocale.Key.languageCode.rawValue],
            script: components[NSLocale.Key.scriptCode.rawValue],
            region: components[NSLocale.Key.countryCode.rawValue]
        )
    }

    func isKnownLanguageCode(_ code: String) -> Bool {
        Self.knownLanguageCodes.contains(code)
    }
}
#endif
