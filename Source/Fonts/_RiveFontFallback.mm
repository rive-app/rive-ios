// Copyright © 2026 Rive. All rights reserved.

#import "_RiveFontFallback.h"
#import <_RiveFontFallback_Private.hh>
#import <RiveRuntime/RiveRuntime-Swift.h>
#import <CoreText/CoreText.h>

#include <rive/text/font_hb_apple.hpp>
#include <rive/text/text_language.hpp>
#include <atomic>
#include <vector>

#if RIVE_APPLE_TESTING
namespace
{
// Fallback requests answered on this thread.
thread_local uint64_t fallbackRequestCount = 0;
// Those answered with a font Core Text suggested.
thread_local uint64_t fallbackSuggestionCount = 0;
// See _RiveFontFallbackSetCoreTextShapingForTesting.
std::atomic<bool> shapesEndingFontsWithCoreText{false};
} // namespace

uint64_t _RiveFontFallbackRequestCountForTesting()
{
  return fallbackRequestCount;
}

uint64_t _RiveFontFallbackSuggestionCountForTesting()
{
  return fallbackSuggestionCount;
}
#endif

@interface _RiveFontFallbackFont ()
- (instancetype)initWithFont:(rive::rcp<rive::Font>)font
                  endsSearch:(BOOL)endsSearch;
@property(nonatomic, readonly) rive::rcp<rive::Font> font;
@end

@implementation _RiveFontFallbackFont

- (instancetype)initWithFont:(rive::rcp<rive::Font>)font
                  endsSearch:(BOOL)endsSearch
{
  if (self = [super init])
  {
    _font = std::move(font);
    _endsSearch = endsSearch;
  }
  return self;
}

+ (instancetype)fontWithNativeFont:(id)nativeFont
                        endsSearch:(BOOL)endsSearch
                   shapingLanguage:(NSString*)shapingLanguage
{
#ifdef WITH_RIVE_TEXT
  rive::SystemShaping shaping = endsSearch
                                    ? rive::SystemShaping::harfBuzzThenCoreText
                                    : rive::SystemShaping::harfBuzz;
#if RIVE_APPLE_TESTING
  if (endsSearch &&
      shapesEndingFontsWithCoreText.load(std::memory_order_relaxed))
  {
    shaping = rive::SystemShaping::coreText;
  }
#endif
  const char* language = shapingLanguage.UTF8String;
  rive::rcp<rive::Font> font = rive::makeFontFromSystemInstance(
      (__bridge void*)nativeFont, shaping, language != nullptr ? language : "");
  if (font == nullptr)
  {
    return nil;
  }
  return [[_RiveFontFallbackFont alloc] initWithFont:std::move(font)
                                          endsSearch:endsSearch];
#else
  return nil;
#endif
}

@end

#ifdef WITH_RIVE_TEXT
namespace
{
/// Gives core the device's preferred languages. Cached fallback fonts are
/// not released.
void applySystemLanguages()
{
  std::vector<std::string> languages;
  for (NSString* language in NSLocale.preferredLanguages)
  {
    if (const char* tag = language.UTF8String)
    {
      languages.emplace_back(tag);
    }
  }
  rive::TextLanguages::setSystemLanguages(languages);
}

/// Returns `tag` as a string, or nil when it isn't valid UTF-8.
NSString* languageTag(const std::string& tag)
{
  return [[NSString alloc] initWithBytes:tag.data()
                                  length:tag.size()
                                encoding:NSUTF8StringEncoding];
}

/// The legacy callback, set once by _RiveFontFallbackInstall.
rive::Font::FallbackRequestProc legacyRequestProc = nullptr;

/// Core's fallback request callback. Resolves one attempt of a fallback
/// search, and returns the font to try next, or null to stop.
rive::rcp<rive::Font> fontForRequest(const rive::Font::FallbackRequest& request)
{
  @autoreleasepool
  {
    if ([_RiveFontFallbackBridge legacySettingsChooseFonts])
    {
      return legacyRequestProc(request);
    }
#if RIVE_APPLE_TESTING
    ++fallbackRequestCount;
#endif
    _RiveInitializeTextLanguages();
    NSMutableArray<NSString*>* languages = [NSMutableArray
        arrayWithCapacity:request.languages.size()];
    bool hasTextLanguage = request.hasTextLanguage;
    for (const std::string& tag : request.languages)
    {
      if (NSString* language = languageTag(tag))
      {
        [languages addObject:language];
      }
      else if (languages.count == 0)
      {
        // The first language isn't valid UTF-8, so the one that follows it
        // isn't the text's.
        hasTextLanguage = false;
      }
    }
    _RiveFontFallbackFont* font = [_RiveFontFallbackBridge
        fontForMissingScalar:request.missing
                     cluster:request.cluster.data()
                clusterCount:request.cluster.size()
                   languages:languages
             hasTextLanguage:hasTextLanguage
                      script:request.script
                   rawWeight:request.startingWeight
              isFirstAttempt:request.fallbackIndex == 0];
#if RIVE_APPLE_TESTING
    // A font that ends a search is one Core Text suggested.
    if (font.endsSearch)
    {
      ++fallbackSuggestionCount;
    }
#endif
    return font == nil ? nullptr : font.font;
  }
}

} // namespace
#endif

void _RiveFontFallbackInstall(rive::Font::FallbackRequestProc legacyProc)
{
#ifdef WITH_RIVE_TEXT
  legacyRequestProc = legacyProc;
  rive::Font::gFallbackRequestProc = fontForRequest;
#endif
}

void _RiveInitializeTextLanguages()
{
#ifdef WITH_RIVE_TEXT
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    [[NSNotificationCenter defaultCenter]
        addObserverForName:NSCurrentLocaleDidChangeNotification
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification*) {
                  applySystemLanguages();
                }];
    applySystemLanguages();
  });
#endif
}

void _RiveFontFallbackInvalidateFonts()
{
#ifdef WITH_RIVE_TEXT
  _RiveInitializeTextLanguages();
  [_RiveFontFallbackBridge removeAllFonts];
  rive::Font::fallbackFontsChanged();
#endif
}

#if RIVE_APPLE_TESTING
// While enabled, fonts that end a search shape with Core Text alone, so that
// tests reach the Core Text shaper with text HarfBuzz would shape.
void _RiveFontFallbackSetCoreTextShapingForTesting(bool enabled)
{
  shapesEndingFontsWithCoreText.store(enabled, std::memory_order_relaxed);
  _RiveFontFallbackInvalidateFonts();
}
#endif
