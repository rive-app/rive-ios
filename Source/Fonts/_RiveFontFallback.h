// Copyright © 2026 Rive. All rights reserved.

#import <Foundation/Foundation.h>

/// Call after what chooses fallback fonts changes. Releases cached fallback
/// fonts and invalidates shaped text.
FOUNDATION_EXPORT void _RiveFontFallbackInvalidateFonts(void)
    NS_SWIFT_NAME(_riveFontFallbackInvalidateFonts());

NS_ASSUME_NONNULL_BEGIN

/// A Rive font made from one of the system's fonts, for a fallback search to
/// try.
@interface _RiveFontFallbackFont : NSObject

- (instancetype)init NS_UNAVAILABLE;

/// Returns a Rive font that measures and draws with `nativeFont`, a `CTFont`,
/// at its own axis values, or nil when one can't be made.
///
/// - Parameters:
///   - endsSearch: When NO, a search continues after this font. When YES,
///     Core Text shapes what the font lacks with its cascade, and the search
///     ends.
///   - shapingLanguage: The language a font that ends a search shapes in.
+ (nullable instancetype)fontWithNativeFont:(id)nativeFont
                                 endsSearch:(BOOL)endsSearch
                            shapingLanguage:(nullable NSString*)shapingLanguage;

@property(nonatomic, readonly) BOOL endsSearch;

@end

NS_ASSUME_NONNULL_END
