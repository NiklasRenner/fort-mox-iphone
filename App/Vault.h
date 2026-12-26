#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Files to read into the card catalogue; nil for what didn't change.
@interface CardFiles : NSObject
@property(nullable) NSString *cards, *products, *prices, *tags, *cardsMade, *tagsMade;
@end

/// The two databases, for Swift: the cards everyone has, and yours. Usable from any thread.
@interface Vault : NSObject
- (nullable instancetype)initWithFolder:(NSString *)folder sql:(NSString *)sql error:(NSError **)error;

/// JSON in, JSON out; see Core/catalog/screens.h.
- (nullable NSString *)query:(NSString *)request error:(NSError **)error;
- (nullable NSString *)change:(NSString *)request error:(NSError **)error;

/// Reads the files and matches cards, listings and prices again. Takes seconds to a minute; one at a time.
- (BOOL)update:(CardFiles *)files step:(void (^)(NSString *))step error:(NSError **)error;
/// Reads price guides you kept, also zips of them: "days" added ("first" to "last"), "known" files of days that were there, and names of "unread" files.
/// Call `update` with no files after it. `step` hears how many files of how many are done.
- (nullable NSDictionary<NSString *, id> *)importPrices:(NSArray<NSString *> *)files step:(void (^)(NSInteger, NSInteger))step error:(NSError **)error;
/// The scanner's list of cards.
- (BOOL)writeCardList:(NSString *)file error:(NSError **)error;

- (BOOL)save:(NSString *)file error:(NSError **)error;
- (BOOL)restore:(NSString *)file error:(NSError **)error;
/// "cards", "decks" and "orders" in a copy.
+ (nullable NSDictionary<NSString *, NSNumber *> *)look:(NSString *)file error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
