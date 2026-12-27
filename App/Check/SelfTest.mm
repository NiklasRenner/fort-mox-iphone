#import "SelfTest.h"

#if TARGET_OS_SIMULATOR

#include "scan_steps.h"

#include <exception>
#include <initializer_list>

@implementation SelfTest

+ (NSString *)run {
    NSString *models = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"Models"];
    NSMutableString *report = [NSMutableString string];
    for (int threads : {1, 2}) {
        try {
            [report appendFormat:@"%d thread%s\n%s\n", threads, threads == 1 ? "" : "s", timeScanSteps(models.UTF8String, threads).c_str()];
        } catch (const std::exception &e) {
            return [NSString stringWithFormat:@"Failed with %d threads: %s\n", threads, e.what()];
        }
    }
    return report;
}

@end

#endif
