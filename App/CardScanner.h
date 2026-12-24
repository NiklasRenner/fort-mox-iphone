#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, Seen) { SeenNothing, SeenOutsideGuide, SeenMoving, SeenSameCard, SeenScan };
typedef NS_ENUM(NSInteger, Verdict) { VerdictNone, VerdictMaybe, VerdictSure };

/// A printing the scan could be.
@interface CardVersion : NSObject
@property(readonly) NSString *key, *name, *set, *number, *address;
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

/// The C++ scanner for Swift. Use it from one queue at a time.
@interface CardScanner : NSObject
/// Makes the scanner's card list from Scryfall's daily file. Returns the number of printings.
+ (nullable NSNumber *)writeCardListFrom:(NSString *)scryfallFile to:(NSString *)listFile error:(NSError **)error;

- (nullable instancetype)initWithModels:(NSString *)models cardList:(NSString *)list pictures:(NSString *)pictures error:(NSError **)error;
@property(readonly) NSInteger printings, fingerprints;
/// The part of the camera picture the card should be in, as fractions.
@property(class, readonly) CGRect guide;

/// Looks at a camera picture (BGRA, upright). `SeenScan` means: call `scan:` with this same picture.
- (Seen)look:(CVPixelBufferRef)picture;
- (void)scanAgain;
- (nullable ScanResult *)scan:(CVPixelBufferRef)picture error:(NSError **)error;
/// Puts a card's Scryfall picture on a table, scans it and says what it found. For the simulator, which has no camera.
- (nullable ScanResult *)scanDrawnPhotoOf:(NSString *)set number:(NSString *)number error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
