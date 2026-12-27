#import "Vault.h"
#import "Cpp.h"

#include "catalog/catalog.h"
#include "catalog/screens.h"

#include <memory>
#include <string>
#include <vector>

@implementation CardFiles
@end

@implementation Vault {
    std::unique_ptr<Catalog> catalog;
    std::unique_ptr<Screens> screens;
}

- (instancetype)initWithFolder:(NSString *)folder sql:(NSString *)sql error:(NSError **)error {
    if (!(self = [super init])) return nil;
    return attempt(error, [&]() -> Vault * {
        std::string cards = plain(folder) + "/catalog.db", mine = plain(folder) + "/mine.db";
        catalog = std::make_unique<Catalog>(cards, mine, plain(sql));
        screens = std::make_unique<Screens>(cards, mine, plain(sql));
        return self;
    });
}

- (NSString *)query:(NSString *)request error:(NSError **)error {
    return attempt(error, [&]() -> NSString * { return text(screens->query(plain(request))); });
}

- (NSString *)change:(NSString *)request error:(NSError **)error {
    return attempt(error, [&]() -> NSString * { return text(screens->change(plain(request))); });
}

- (BOOL)update:(CardFiles *)files step:(void (^)(NSString *))step error:(NSError **)error {
    return attempt(error, [&]() -> BOOL {
        catalog->update({plain(files.cards), plain(files.products), plain(files.prices), plain(files.tags), plain(files.cardsMade), plain(files.tagsMade)},
                        [&](const std::string &what) { step(text(what)); });
        return YES;
    });
}

- (NSDictionary<NSString *, id> *)importPrices:(NSArray<NSString *> *)files step:(void (^)(NSInteger, NSInteger))step error:(NSError **)error {
    return attempt(error, [&]() -> NSDictionary * {
        std::vector<std::string> all;
        for (NSString *file in files) all.push_back(plain(file));
        auto read = catalog->importPastPrices(all, [&](size_t done, size_t of) { step((NSInteger)done, (NSInteger)of); });
        NSMutableArray *unread = [NSMutableArray array];
        for (auto &name : read.unread) [unread addObject:text(name)];
        return @{@"days": @(read.days), @"known": @(read.known), @"unread": unread, @"first": text(read.first), @"last": text(read.last)};
    });
}

- (BOOL)writeCardList:(NSString *)file error:(NSError **)error {
    return attempt(error, [&]() -> BOOL { return catalog->writeCardList(plain(file)) > 0; });
}

- (BOOL)save:(NSString *)file error:(NSError **)error {
    return attempt(error, [&]() -> BOOL {
        screens->save(plain(file));
        return YES;
    });
}

- (BOOL)restore:(NSString *)file error:(NSError **)error {
    return attempt(error, [&]() -> BOOL {
        screens->restore(plain(file));
        return YES;
    });
}

+ (NSDictionary<NSString *, NSNumber *> *)look:(NSString *)file error:(NSError **)error {
    return attempt(error, [&]() -> NSDictionary * {
        auto found = backup::look(plain(file));
        return @{@"cards": @(found.cards), @"decks": @(found.decks), @"orders": @(found.orders)};
    });
}

@end
