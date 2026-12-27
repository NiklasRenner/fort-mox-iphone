#import "Repository.h"
#import "Cpp.h"

#include "git/remote.h"

#include <memory>

@implementation Repository {
    std::unique_ptr<Remote> remote;
}

- (instancetype)initWithFolder:(NSString *)folder error:(NSError **)error {
    if (!(self = [super init])) return nil;
    return attempt(error, [&]() -> Repository * {
        remote = std::make_unique<Remote>(plain(folder));
        return self;
    });
}

- (NSString *)ask:(NSString *)request key:(NSString *)key error:(NSError **)error {
    return attempt(error, [&]() -> NSString * { return text(remote->ask(plain(request), plain(key))); });
}

+ (NSArray<NSString *> *)makeKeyWithError:(NSError **)error {
    return attempt(error, [&]() -> NSArray * {
        auto key = SshKey::make();
        return @[text(key.secret), text(key.shown)];
    });
}

@end
