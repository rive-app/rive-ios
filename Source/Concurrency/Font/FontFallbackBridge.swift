// Copyright © 2026 Rive. All rights reserved.

import Combine
import CoreText
import Foundation

// The internal side of font fallback, between core (the C++ text engine) and
// the public API. Applications configure fallback through Rive.fontFallback.

/// Where a custom policy starts a fallback search.
enum FontFallbackSelection {
    case automatic
    case stop
    /// Shapes with this font alone. Core asks again for text it can't render.
    case font(CTFont)
    /// Asks Core Text for a suggestion, searching from this system font.
    case system(CTFont, languageHint: String?)

    init(_ response: Rive.FontFallback.Response) {
        switch response.storage {
        case .automatic:
            self = .automatic
        case .stop:
            self = .stop
        case let .prefer(source):
            switch source.storage {
            case let .font(font):
                self = .font(font.font)
            case let .system(options):
                self = .system(
                    FontFallbackFonts.systemFont(options),
                    languageHint: options.languageHint?.identifier
                )
            }
        }
    }
}

/// What chooses the font for a fallback request.
enum FontFallbackChooser {
    case policy
    /// A legacy `RiveFont` fallback setting is assigned, and no policy.
    case legacySettings
    /// `FontFallback.automatic` is assigned, or nothing is.
    case automatic
}

/// Holds the policy for threads shaping text.
///
/// Resolvers run and are released outside the lock, so that application code
/// can reenter the bridge.
@objc(_RiveFontFallbackBridge)
final class FontFallbackBridge: NSObject {
    /// Guards `currentPolicy` and `legacySettingsAreAssigned`.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var currentPolicy = Rive.FontFallback.initial
    nonisolated(unsafe) private static var legacySettingsAreAssigned = false

    /// The policy assigned to `Rive.fontFallback`. Setting it invalidates
    /// fallback fonts when the assignment can change them.
    static var policy: Rive.FontFallback {
        get { lock.withLock { currentPolicy } }
        set {
            let (previous, changesFonts) = lock.withLock {
                let previous = currentPolicy
                let previousChooser = chooserLocked
                currentPolicy = newValue
                let chooser = chooserLocked
                // Two custom resolvers can't be compared, so a custom policy
                // on either side always counts as a change.
                let changesFonts = chooser == .policy || chooser != previousChooser
                return (previous, changesFonts)
            }
            // Release the old resolver after unlocking: a captured object's
            // deinit can reenter the bridge.
            withExtendedLifetime(previous) {}
            if changesFonts {
                _riveFontFallbackInvalidateFonts()
                fontsDidChange.send()
            }
        }
    }

    /// Sends on the assigning thread after an assignment to `policy`
    /// invalidates fallback fonts.
    nonisolated(unsafe) static let fontsDidChange = PassthroughSubject<Void, Never>()

    /// Call while holding `lock`.
    private static var chooserLocked: FontFallbackChooser {
        switch currentPolicy.storage {
        case .custom:
            return .policy
        case .automatic:
            return .automatic
        case .initial:
            return legacySettingsAreAssigned ? .legacySettings : .automatic
        }
    }

    /// Read by shaping threads for every fallback request.
    @objc static var legacySettingsChooseFonts: Bool {
        lock.withLock { chooserLocked == .legacySettings }
    }

    /// Invalidates fallback fonts when this changes what chooses them, or when
    /// the legacy settings choose them, since their values may have changed.
    private static func setHasLegacySettings(_ hasLegacySettings: Bool) {
        let changesFonts = lock.withLock {
            let previous = chooserLocked
            legacySettingsAreAssigned = hasLegacySettings
            return chooserLocked != previous || chooserLocked == .legacySettings
        }
        if changesFonts {
            _riveFontFallbackInvalidateFonts()
        }
    }

    /// Call when the application assigns a legacy `RiveFont` fallback setting.
    @objc static func didAssignLegacySettings() {
        setHasLegacySettings(true)
    }

#if RIVE_APPLE_TESTING
    /// Makes fallback behave as if no legacy setting had been assigned.
    static func resetLegacySettingsForTesting() {
        setHasLegacySettings(false)
    }
#endif

    /// Answers one attempt of a fallback search: returns the font core tries
    /// next, or nil to leave the missing glyphs missing.
    ///
    /// - Parameters:
    ///   - cluster: The cluster that contains `missingScalar`, valid during
    ///     this call only.
    ///   - languages: Core's order: the text's language, when it has one, then
    ///     the device's.
    ///   - hasTextLanguage: Whether the first of `languages` is the text's.
    ///   - isFirstAttempt: A custom policy only chooses where a search starts.
    ///     Automatic fallback answers later attempts.
    @objc(fontForMissingScalar:cluster:clusterCount:languages:hasTextLanguage:script:rawWeight:isFirstAttempt:)
    static func font(
        missingScalar: UInt32,
        cluster: UnsafePointer<UInt32>?,
        clusterCount: Int,
        languages: [String],
        hasTextLanguage: Bool,
        script: UInt32,
        rawWeight: Double,
        isFirstAttempt: Bool
    ) -> _RiveFontFallbackFont? {
        let text = FontFallbackMissingText(
            missingScalar: missingScalar,
            cluster: UnsafeBufferPointer(start: cluster, count: clusterCount)
        )
        let textLanguage = hasTextLanguage ? languages.first : nil

        if isFirstAttempt {
            let selection = resolve(
                missingScalar: missingScalar,
                languages: languages,
                textLanguage: textLanguage,
                script: script,
                rawWeight: rawWeight
            )
            switch selection {
            case .automatic:
                break
            case .stop:
                return nil
            case let .font(font):
                // A font without color glyphs can't draw a cluster that asks
                // for emoji presentation, so automatic fallback chooses.
                if text.asksForEmojiPresentation, !CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) {
                    break
                }
                if let sourceFont = FontFallbackFonts.sourceFont(font) {
                    return sourceFont
                }
            case let .system(base, languageHint):
                // A hint only stands in for a language the text lacks. It goes
                // first, without repeating among the device's languages, and
                // only for this source.
                var hinted = languages
                if textLanguage == nil, let languageHint, !languageHint.isEmpty {
                    hinted.removeAll { $0 == languageHint }
                    hinted.insert(languageHint, at: 0)
                }
                if let ending = FontFallbackFonts.endingFont(from: base, for: text, languages: hinted) {
                    return ending
                }
            }
        }

        // Automatic fallback, at the search's original weight.
        return FontFallbackFonts.endingFont(
            from: FontFallbackFonts.automaticFont(rawWeight: rawWeight), for: text, languages: languages
        )
    }

    @objc static func removeAllFonts() {
        FontFallbackFonts.removeAll()
    }

    /// Asks the custom policy where a fallback search starts, or returns
    /// `.automatic` when none is assigned.
    static func resolve(
        missingScalar: UInt32,
        languages: [String],
        textLanguage: String?,
        script: UInt32,
        rawWeight: Double
    ) -> FontFallbackSelection {
        guard case let .custom(resolver) = policy.storage else {
            return .automatic
        }
        // Malformed text can hold a code point that isn't a scalar, such as a
        // lone surrogate. The policy decides for the replacement character.
        let scalar = Unicode.Scalar(missingScalar) ?? "\u{FFFD}"
        let request = Rive.FontFallback.Request(
            missingScalar: scalar,
            languages: languages.map(Rive.FontFallback.Language.init(identifier:)),
            textLanguage: textLanguage.map(Rive.FontFallback.Language.init(identifier:)),
            script: scriptName(script),
            rawWeight: rawWeight
        )
        return FontFallbackSelection(resolver(request))
    }

    /// The four-letter ISO 15924 name for a HarfBuzz script tag, such as
    /// `Hani`, or nil when the run has no script.
    private static func scriptName(_ tag: UInt32) -> String? {
        guard tag != 0 else { return nil }
        let bytes = [
            UInt8(truncatingIfNeeded: tag >> 24),
            UInt8(truncatingIfNeeded: tag >> 16),
            UInt8(truncatingIfNeeded: tag >> 8),
            UInt8(truncatingIfNeeded: tag),
        ]
        return String(bytes: bytes, encoding: .ascii)
    }
}
