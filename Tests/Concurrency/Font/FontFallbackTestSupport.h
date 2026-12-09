#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// One glyph of shaped text, as the text engine returned it.
@interface FontFallbackGlyph : NSObject
/// The glyph's ID in the font that shaped it, or zero when it is missing.
@property(nonatomic) NSUInteger glyph;
/// The index in the text of the cluster the glyph belongs to.
@property(nonatomic) NSUInteger textIndex;
@property(nonatomic) BOOL hasColorGlyphs;
/// Whether the runtime draws this glyph from color layers instead of its
/// outline. A font can have color glyphs without this glyph being one.
@property(nonatomic) BOOL isColorGlyph;
/// The pixels of the glyph's first image layer, as premultiplied RGBA with
/// the top row first, or nil when the glyph has no image layer or the layer
/// holds an encoded image instead.
@property(nonatomic, copy, nullable) NSData* colorImagePixels;
/// The size of the first image layer's bitmap, in pixels. Zero when there is
/// no image layer.
@property(nonatomic) CGSize colorImagePixelSize;
/// The size the bitmap is drawn at, in em units. Zero when there is no image
/// layer.
@property(nonatomic) CGSize colorImageExtent;
/// The top of the glyph's ink, in em units from the baseline with Y down.
/// Equal to `inkBottom` when the glyph draws nothing.
@property(nonatomic) CGFloat inkTop;
/// The bottom of the glyph's ink, in em units from the baseline with Y down.
@property(nonatomic) CGFloat inkBottom;
@property(nonatomic) CGFloat offsetX;
@property(nonatomic) CGFloat offsetY;
@property(nonatomic) CGFloat advance;
/// Where the glyph is drawn in its line. Only
/// `positionedGlyphsForText:font:language:` sets it.
@property(nonatomic) CGPoint position;
/// The glyph's outline, normalized so that outlines from different fonts
/// can be compared.
@property(nonatomic, copy) NSData* outline;
@end

/// A fallback font that shaped some text. Two tokens are equal when they hold
/// the same font object. A token keeps its font alive, so the address of a
/// released font can't be mistaken for it.
@interface FontFallbackFontToken : NSObject
@end

#if RIVE_APPLE_TESTING
/// What shaping some text produced, and the fallback work it took.
@interface FontFallbackSearchResult : NSObject
@property(nonatomic, copy) NSArray<FontFallbackGlyph*>* shapedGlyphs;
/// How many fallback requests the new fallback path answered.
@property(nonatomic) uint64_t requestCount;
/// How many of those requests were answered with a font Core Text suggested.
@property(nonatomic) uint64_t suggestionCount;
@end
#endif

/// Shapes text with the text engine, outside any artboard, so that tests can
/// read what fallback chose.
@interface FontFallbackTestSupport : NSObject
+ (NSArray<FontFallbackGlyph*>*)shapedGlyphsForText:(NSString*)text
                                               font:(UIFont*)font
                                           language:(NSString*)language
    NS_SWIFT_NAME(shapedGlyphs(for:font:language:));
/// Shapes `text` authored in `font`, and returns its glyphs with the image
/// each would draw from when drawn `pixelsPerEm` large.
+ (NSArray<FontFallbackGlyph*>*)shapedGlyphsForText:(NSString*)text
                                               font:(UIFont*)font
                                        pixelsPerEm:(CGFloat)pixelsPerEm
    NS_SWIFT_NAME(shapedGlyphs(for:font:pixelsPerEm:));
/// Shapes `text` with a variant of `font`, the font a text style draws with
/// once it sets a variable axis or a feature, instead of with `font` itself.
+ (NSArray<FontFallbackGlyph*>*)shapedGlyphsForText:(NSString*)text
                                      variantOfFont:(UIFont*)font
    NS_SWIFT_NAME(shapedGlyphs(for:variantOf:));
/// Shapes `text` twice with one font made from `font`, and returns whether
/// every run of the second shape draws with the same font object as the
/// matching run of the first.
+ (BOOL)shapingTwiceReusesRunFontsForText:(NSString*)text
                                     font:(UIFont*)font
    NS_SWIFT_NAME(shapingTwiceReusesRunFonts(for:font:));
/// Returns the outline of the first glyph `text` shapes to, in a variant at
/// `weight` of `font`, created as a font Core Text shapes. Nil when the font
/// can't be created or has no glyph to shape.
+ (nullable NSData*)outlineForText:(NSString*)text
                  systemShapedFont:(UIFont*)font
                     variantWeight:(CGFloat)weight
    NS_SWIFT_NAME(outline(for:systemShapedFont:variantWeight:));
/// Shapes `text` authored in `font` and `language`, and returns its glyphs
/// with each one's `position` in the line.
+ (NSArray<FontFallbackGlyph*>*)positionedGlyphsForText:(NSString*)text
                                                   font:(UIFont*)font
                                               language:(NSString*)language
    NS_SWIFT_NAME(positionedGlyphs(for:font:language:));
/// Shapes `text`, which `font` must cover, with `font` as the font a text run
/// is authored in, such as a system font supplied as a font asset, and
/// returns each glyph's advance.
+ (NSArray<NSNumber*>*)advancesForText:(NSString*)text
                        authoredInFont:(UIFont*)font
                          systemShaper:(BOOL)systemShaper
    NS_SWIFT_NAME(advances(for:authoredIn:systemShaper:));
/// Shapes `text` and breaks it into lines no wider than `width`, returning
/// the text index of each glyph, line by line.
+ (NSArray<NSArray<NSNumber*>*>*)lineTextIndicesForText:(NSString*)text
                                                   font:(UIFont*)font
                                               language:(NSString*)language
                                                  width:(CGFloat)width
    NS_SWIFT_NAME(lineTextIndices(for:font:language:width:));
/// Shapes `text` and returns the font of each run that fell back, in order.
+ (NSArray<FontFallbackFontToken*>*)fallbackFontsForText:(NSString*)text
                                                    font:(UIFont*)font
                                                language:(NSString*)language
    NS_SWIFT_NAME(fallbackFonts(for:font:language:));
/// Core's count of changes to the fallback fonts. Text shaped before a change
/// shapes again, so an unchanged count means no text reshapes.
@property(class, nonatomic, readonly) NSUInteger fallbackFontsGeneration;
#if RIVE_APPLE_TESTING
/// Whether fallback shapes suggested fonts with Core Text, even when HarfBuzz
/// would shape them. Tests that check the Core Text shaper turn it on.
+ (void)setShapesFallbackWithCoreText:(BOOL)enabled
    NS_SWIFT_NAME(setShapesFallbackWithCoreText(_:));
/// Shapes `text` authored in `font` and `language`, with `systemLanguages`
/// as the device's preferred languages, and reports the fallback work it
/// took. With `preitemizedHanRun`, the text is shaped as one Han run that
/// already went through script itemization, as core shapes a fallback span.
/// Swift calls this through `search(for:font:language:systemLanguages:)`,
/// which supplies defaults.
+ (FontFallbackSearchResult*)searchForText:(NSString*)text
                                      font:(UIFont*)font
                                  language:(NSString*)language
                           systemLanguages:(NSArray<NSString*>*)systemLanguages
                         preitemizedHanRun:(BOOL)preitemizedHanRun
    NS_SWIFT_NAME(_search(for:font:language:systemLanguages:preitemizedHanRun:));
#endif
@end

NS_ASSUME_NONNULL_END
