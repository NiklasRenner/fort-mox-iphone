#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, Seen) { SeenNothing, SeenTooFar, SeenAside, SeenMoving, SeenSameCard, SeenScan };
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
/// When it isn't sure: Scryfall's ids of the printings it could best be.
@property(readonly) NSArray<NSString *> *closest;
/// Where the card lies in the photo, from its top left corner clockwise, as CGPoints; empty when that isn't clear.
@property(readonly) NSArray<NSValue *> *corners;
/// Per step, and "total".
@property(readonly) NSDictionary<NSString *, NSNumber *> *milliseconds;
@property(readonly) NSInteger picturesChecked, picturesDownloaded;
@end

/// Where a card lies in a picture.
@interface CardOutline : NSObject
/// The box around it, as fractions of the picture. Empty when there is no card.
@property(readonly) CGRect box;
@end

/// The C++ scanner for Swift. `look:` and what belongs to it on one queue, `recognize:` on another.
@interface CardScanner : NSObject
- (nullable instancetype)initWithModels:(NSString *)models cardList:(NSString *)list pictures:(NSString *)pictures error:(NSError **)error;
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

#if TARGET_OS_SIMULATOR
/// A camera picture of an empty table, or with this card's Scryfall picture lying on it. The simulator has no camera.
- (nullable CVPixelBufferRef)drawnTableWith:(nullable NSString *)set number:(nullable NSString *)number CF_RETURNS_RETAINED;
#endif
@end

NS_ASSUME_NONNULL_END
