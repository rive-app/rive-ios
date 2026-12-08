#import "FontFallbackTestSupport.h"
#import "../../../Source/Fonts/_RiveFontFallback_Private.hh"
#include "rive/text/font_hb.hpp"
#include "rive/text/text_language.hpp"
#include "rive/text/utf.hpp"

#if RIVE_APPLE_TESTING
// These counters observe production fallback work on the shaping thread.
uint64_t _RiveFontFallbackRequestCountForTesting();
uint64_t _RiveFontFallbackSuggestionCountForTesting();
// Shapes fallback text with Core Text alone while enabled.
void _RiveFontFallbackSetCoreTextShapingForTesting(bool enabled);

namespace
{
class ScopedSystemLanguages
{
public:
  explicit ScopedSystemLanguages(NSArray<NSString*>* languages)
      : m_previous(rive::TextLanguages::systemLanguages())
  {
    std::vector<std::string> tags;
    for (NSString* language in languages)
    {
      tags.emplace_back(language.UTF8String);
    }
    rive::TextLanguages::setSystemLanguages(tags);
  }

  ~ScopedSystemLanguages()
  {
    rive::TextLanguages::setSystemLanguages(m_previous);
  }

private:
  std::vector<std::string> m_previous;
};
} // namespace
#endif

/// Returns the font that test text is authored in, made from `font`.
static rive::rcp<rive::Font> sourceFont(UIFont* font, bool systemShaper = false)
{
  return HBFont::FromSystem((__bridge void*)font, systemShaper, 400, 100);
}

/// Shapes `text` in `source`, a font made by `sourceFont`.
static rive::SimpleArray<rive::Paragraph> shapeTextWithSource(
    rive::rcp<rive::Font> source,
    NSString* text,
    NSString* language,
    bool preitemizedHanRun = false)
{
  NSData* data = [text dataUsingEncoding:NSUTF8StringEncoding];
  const uint8_t* cursor = static_cast<const uint8_t*>(data.bytes);
  const uint8_t* end = cursor + data.length;
  std::vector<rive::Unichar> codepoints;
  while (cursor < end)
  {
    codepoints.push_back(rive::UTF::NextUTF8(&cursor, end));
  }

  rive::TextRun run = {
      source, 32.0f, -1.0f, 0.0f, (uint32_t)codepoints.size(), 0, 0};
  run.language = rive::TextLanguages::intern(language.UTF8String);
  if (preitemizedHanRun)
  {
    // Exercise one fallback span after script itemization. Starting a whole
    // paragraph with emoji would instead create separate COMMON and Hani runs.
    run.script = 0x48616e69; // Hani
    rive::SimpleArrayBuilder<rive::GlyphRun> runs;
    // A fresh search, so no fonts have been tried yet.
    static_cast<HBFont*>(source.get())
        ->shapeFallbackRun(runs, codepoints.data(), 0, run, run, 0, nullptr);
    rive::SimpleArray<rive::Paragraph> paragraphs(1);
    paragraphs[0].runs = std::move(runs);
    paragraphs[0].level = 0;
    return paragraphs;
  }
  return source->shapeText(codepoints, rive::Span<rive::TextRun>(&run, 1));
}

static rive::SimpleArray<rive::Paragraph> shapeText(
    NSString* text,
    UIFont* font,
    NSString* language,
    bool preitemizedHanRun = false)
{
  auto source = sourceFont(font);
  if (source == nullptr)
  {
    return {};
  }
  return shapeTextWithSource(source, text, language, preitemizedHanRun);
}

static FontFallbackGlyph* inspectGlyph(const rive::GlyphRun& run, size_t index)
{
  FontFallbackGlyph* glyph = [[FontFallbackGlyph alloc] init];
  glyph.glyph = run.glyphs[index];
  glyph.textIndex = run.textIndices[index];
  glyph.hasColorGlyphs = run.font->hasColorGlyphs();
  glyph.offsetX = run.offsets[index].x;
  glyph.offsetY = run.offsets[index].y;
  glyph.advance = run.advances[index];
  // Glyph IDs only identify shapes within a font. Compare the actual
  // normalized outlines when testing regional forms across fonts.
  const auto path = run.font->getPath(run.glyphs[index]);
  NSMutableData* outline = [NSMutableData data];
  uint64_t verbCount = path.verbs().size();
  [outline appendBytes:&verbCount length:sizeof(verbCount)];
  [outline appendBytes:path.verbs().data()
                length:path.verbs().size() * sizeof(rive::PathVerb)];
  [outline appendBytes:path.points().data()
                length:path.points().size() * sizeof(rive::Vec2D)];
  glyph.outline = outline;
  return glyph;
}

@implementation FontFallbackFontToken
{
  /// The font this token stands for.
  rive::rcp<rive::Font> _font;
}

- (instancetype)initWithFont:(rive::rcp<rive::Font>)font
{
  if (self = [super init])
  {
    _font = std::move(font);
  }
  return self;
}

- (BOOL)isEqual:(id)object
{
  return [object isKindOfClass:[FontFallbackFontToken class]] &&
         ((FontFallbackFontToken*)object)->_font == _font;
}

- (NSUInteger)hash
{
  return (NSUInteger)_font.get();
}
@end

@implementation FontFallbackGlyph
@end

#if RIVE_APPLE_TESTING
@implementation FontFallbackSearchResult
@end
#endif

@implementation FontFallbackTestSupport

+ (NSArray<FontFallbackGlyph*>*)shapedGlyphsForText:(NSString*)text
                                               font:(UIFont*)font
                                           language:(NSString*)language
{
  return [self shapedGlyphsForText:text
                              font:font
                          language:language
                 preitemizedHanRun:false];
}

+ (NSArray<FontFallbackGlyph*>*)shapedGlyphsForText:(NSString*)text
                                               font:(UIFont*)font
                                           language:(NSString*)language
                                  preitemizedHanRun:(bool)preitemizedHanRun
{
  auto paragraphs = shapeText(text, font, language, preitemizedHanRun);
  NSMutableArray<FontFallbackGlyph*>* glyphs = [NSMutableArray array];
  for (const auto& paragraph : paragraphs)
  {
    for (const auto& run : paragraph.runs)
    {
      for (size_t i = 0; i < run.glyphs.size(); ++i)
      {
        [glyphs addObject:inspectGlyph(run, i)];
      }
    }
  }
  return glyphs;
}

+ (NSArray<FontFallbackGlyph*>*)positionedGlyphsForText:(NSString*)text
                                                   font:(UIFont*)font
                                               language:(NSString*)language
{
  auto paragraphs = shapeText(text, font, language);
  NSMutableArray<FontFallbackGlyph*>* glyphs = [NSMutableArray array];
  for (const auto& paragraph : paragraphs)
  {
    if (paragraph.runs.empty())
    {
      continue;
    }
    // Lay out one unwrapped line using Rive's normal visual ordering.
    rive::GlyphLine line;
    line.endRunIndex = paragraph.runs.size() - 1;
    line.endGlyphIndex = paragraph.runs.back().glyphs.size();
    rive::OrderedLine ordered(
        paragraph, line, 0, rive::TextAlign::left, false, false, nullptr, 0);
    float x = ordered.startX();
    for (auto [run, index] : ordered)
    {
      FontFallbackGlyph* glyph = inspectGlyph(*run, index);
      glyph.position = CGPointMake(x + glyph.offsetX, glyph.offsetY);
      [glyphs addObject:glyph];
      x += run->advances[index];
    }
  }
  return glyphs;
}

+ (NSArray<NSNumber*>*)advancesForText:(NSString*)text
                        authoredInFont:(UIFont*)font
                          systemShaper:(BOOL)systemShaper
{
  NSMutableArray<NSNumber*>* advances = [NSMutableArray array];
  auto source = sourceFont(font, systemShaper);
  if (source == nullptr)
  {
    return advances;
  }
  for (const auto& paragraph : shapeTextWithSource(source, text, @""))
  {
    for (const auto& run : paragraph.runs)
    {
      for (float advance : run.advances)
      {
        [advances addObject:@(advance)];
      }
    }
  }
  return advances;
}

+ (NSArray<NSArray<NSNumber*>*>*)lineTextIndicesForText:(NSString*)text
                                                   font:(UIFont*)font
                                               language:(NSString*)language
                                                  width:(CGFloat)width
{
  auto paragraphs = shapeText(text, font, language);
  NSMutableArray<NSArray<NSNumber*>*>* lines = [NSMutableArray array];
  for (const auto& paragraph : paragraphs)
  {
    auto runs = rive::Span<const rive::GlyphRun>(
        paragraph.runs.data(), paragraph.runs.size());
    for (const auto& line : rive::GlyphLine::BreakLines(runs, (float)width))
    {
      NSMutableArray<NSNumber*>* indices = [NSMutableArray array];
      for (uint32_t r = line.startRunIndex; r <= line.endRunIndex; r++)
      {
        const auto& run = paragraph.runs[r];
        uint32_t start = r == line.startRunIndex ? line.startGlyphIndex : 0;
        uint32_t end = r == line.endRunIndex ? line.endGlyphIndex
                                             : (uint32_t)run.glyphs.size();
        for (uint32_t g = start; g < end; g++)
        {
          [indices addObject:@(run.textIndices[g])];
        }
      }
      [lines addObject:indices];
    }
  }
  return lines;
}

+ (NSArray<FontFallbackFontToken*>*)fallbackFontsForText:(NSString*)text
                                                    font:(UIFont*)font
                                                language:(NSString*)language
{
  NSMutableArray<FontFallbackFontToken*>* fonts = [NSMutableArray array];
  auto source = sourceFont(font);
  if (source == nullptr)
  {
    return fonts;
  }
  for (const auto& paragraph : shapeTextWithSource(source, text, language))
  {
    for (const auto& run : paragraph.runs)
    {
      if (run.font != source)
      {
        [fonts addObject:[[FontFallbackFontToken alloc] initWithFont:run.font]];
      }
    }
  }
  return fonts;
}

+ (NSUInteger)fallbackFontsGeneration
{
  return rive::Font::fallbackFontsGeneration();
}

#if RIVE_APPLE_TESTING
+ (void)setShapesFallbackWithCoreText:(BOOL)enabled
{
  _RiveFontFallbackSetCoreTextShapingForTesting(enabled);
}

+ (FontFallbackSearchResult*)searchForText:(NSString*)text
                                      font:(UIFont*)font
                                  language:(NSString*)language
                           systemLanguages:(NSArray<NSString*>*)systemLanguages
                         preitemizedHanRun:(BOOL)preitemizedHanRun
{
  // Seed the runtime's device language list before the scoped override, so
  // that the first request doesn't replace the override with it.
  _RiveInitializeTextLanguages();
  ScopedSystemLanguages scopedLanguages(systemLanguages);
  const auto requestsBefore = _RiveFontFallbackRequestCountForTesting();
  const auto suggestionsBefore = _RiveFontFallbackSuggestionCountForTesting();
  FontFallbackSearchResult* result = [[FontFallbackSearchResult alloc] init];
  result.shapedGlyphs = [self shapedGlyphsForText:text
                                             font:font
                                         language:language
                                preitemizedHanRun:preitemizedHanRun];
  result.requestCount = _RiveFontFallbackRequestCountForTesting() -
                        requestsBefore;
  result.suggestionCount = _RiveFontFallbackSuggestionCountForTesting() -
                           suggestionsBefore;
  return result;
}
#endif

@end
