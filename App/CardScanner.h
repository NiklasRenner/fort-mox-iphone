#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, Seen) { SeenNothing, SeenOutsideGuide, SeenMoving, SeenSameCard, SeenScan };
typedef NS_ENUM(NSInteger, Verdict) { VerdictNone, VerdictMaybe, VerdictSure };

/// A printing the scan could be.
@interface CardVersion : NSObject
/// `key` names the picture, `printing` is Scryfall's id; they differ for a card's back.
@property(readonly) NSString *key, *printing, *name, *set, *number, *address;
@end

@interface ScanResult : NSObject
@property(readonly) Verdict verdict;
/// The answer first, then other versions of the same card.
@property(readonly) NSArray<CardVersion *> *versions;
@property(readonly) BOOL askVersion, nameDisagrees;
@property(readonly) NSArray<NSString *> *namesRead;
/// Per step, and "total".
@property(readonly) NSDictionary<NSString *, NSNumber *> *milliseconds;
@property(readonly) NSInteger picturesChecked, picturesDownloaded;
@end

/// Where a card lies in a picture.
@interface CardOutline : NSObject
@end

/// The C++ scanner for Swift. `look:` and what belongs to it on one queue, `recognize:` on another.
@interface CardScanner : NSObject
- (nullable instancetype)initWithModels:(NSString *)models cardList:(NSString *)list pictures:(NSString *)pictures error:(NSError **)error;
@property(readonly) NSInteger printings, fingerprints;
/// The part of the camera picture the card should be in, as fractions.
@property(class, readonly) CGRect guide;

/// Looks at a camera picture (BGRA, upright). `SeenScan` means: this is a new card, lying still.
- (Seen)look:(CVPixelBufferRef)picture;
/// Of the picture last looked at.
@property(readonly) CardOutline *outline;
/// Whether that picture shows the last new card once more, lying still.
@property(readonly) BOOL sameAgain;
/// Take the card that lies there for a new one.
- (void)scanAgain;

/// Which card is in this photo (a JPEG)? Takes about a second. `outline` saves some of that.
- (nullable ScanResult *)recognize:(NSData *)photo outline:(nullable CardOutline *)outline error:(NSError **)error;

/// A camera picture of an empty table, or with this card's Scryfall picture lying on it. For the simulator, which has no camera.
- (nullable CVPixelBufferRef)drawnTableWith:(nullable NSString *)set number:(nullable NSString *)number CF_RETURNS_RETAINED;
@end

NS_ASSUME_NONNULL_END
