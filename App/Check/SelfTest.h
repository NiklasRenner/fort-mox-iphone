#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The C++ scanner library's self-test, for Swift.
@interface SelfTest : NSObject
/// One line per step, or a text that starts with "Failed".
+ (NSString *)run;
@end

NS_ASSUME_NONNULL_END
