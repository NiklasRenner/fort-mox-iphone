#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The repository of the cloud backup, for Swift. One thing at a time; see Core/git/remote.h.
@interface Repository : NSObject
- (nullable instancetype)initWithFolder:(NSString *)folder error:(NSError **)error;

/// JSON in, JSON out. `key` is the private half of this phone's key.
- (nullable NSString *)ask:(NSString *)request key:(NSString *)key error:(NSError **)error;

/// A new key: the private half, and the line to give to a server.
+ (nullable NSArray<NSString *> *)makeKeyWithError:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
