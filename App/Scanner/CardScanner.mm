#import "CardScanner.h"
#import "../Cpp.h"

#include "cards/card_list.h"
#include "recognition/picture_check.h"
#include "recognition/recognition.h"
#include "scanning/card_watcher.h"

#include <opencv2/imgproc.hpp>

#import <ImageIO/ImageIO.h>
#import <UIKit/UIKit.h>

#include <algorithm>
#include <exception>
#include <memory>
#include <stdexcept>

namespace {

constexpr int THREADS = 2, AT_ONCE = 12;
constexpr NSTimeInterval LONGEST_WAIT = 8;
/// Where most people hold a card, for a photo in which it can't be found.
const fortmox::Guide USUAL{.2, .2656, .6, .4686};

NSError *failure(const std::exception &e) {
    return [NSError errorWithDomain:@"Scanner" code:1 userInfo:@{NSLocalizedDescriptionKey: text(e.what())}];
}

cv::Mat decoded(NSData *data) {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr);
    if (!source) return {};
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, nullptr);
    CFRelease(source);
    if (!image) return {};
    cv::Mat bgra((int)CGImageGetHeight(image), (int)CGImageGetWidth(image), CV_8UC4, cv::Scalar::all(0)), bgr;
    CGColorSpaceRef colours = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(bgra.data, bgra.cols, bgra.rows, 8, bgra.step, colours,
                                                 (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGContextDrawImage(context, CGRectMake(0, 0, bgra.cols, bgra.rows), image);
    CGContextRelease(context);
    CGColorSpaceRelease(colours);
    CGImageRelease(image);
    cv::cvtColor(bgra, bgr, cv::COLOR_BGRA2BGR);
    return bgr;
}

cv::Mat photo(CVPixelBufferRef buffer) {
    CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    cv::Mat bgra((int)CVPixelBufferGetHeight(buffer), (int)CVPixelBufferGetWidth(buffer), CV_8UC4, CVPixelBufferGetBaseAddress(buffer),
                 CVPixelBufferGetBytesPerRow(buffer)), bgr;
    cv::cvtColor(bgra, bgr, cv::COLOR_BGRA2BGR);
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    return bgr;
}

}  // namespace

/// Scryfall's pictures: from the phone when it has them, otherwise downloaded and kept.
@interface CardPictures : NSObject
@property(readonly) NSInteger downloaded;
- (instancetype)initWithFolder:(NSString *)folder;
- (void)startKey:(NSString *)key address:(NSString *)address;
- (nullable NSData *)waitForKey:(NSString *)key address:(NSString *)address;
@end

@implementation CardPictures {
    NSString *folder;
    NSURLSession *session;
    NSMutableDictionary<NSString *, dispatch_group_t> *busy;
    NSLock *lock;
    NSInteger count;
}

- (instancetype)initWithFolder:(NSString *)path {
    if (self = [super init]) {
        folder = path;
        busy = [NSMutableDictionary dictionary];
        lock = [NSLock new];
        NSURLSessionConfiguration *settings = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        settings.HTTPAdditionalHeaders = @{@"User-Agent": [@"FortMox/" stringByAppendingString:NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"]], @"Accept": @"image/webp,*/*"};
        settings.timeoutIntervalForRequest = LONGEST_WAIT;
        settings.HTTPMaximumConnectionsPerHost = 6;
        session = [NSURLSession sessionWithConfiguration:settings];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    }
    return self;
}

- (NSInteger)downloaded {
    [lock lock];
    NSInteger n = count;
    [lock unlock];
    return n;
}

- (NSString *)file:(NSString *)key { return [folder stringByAppendingPathComponent:[key stringByAppendingString:@".webp"]]; }

- (void)startKey:(NSString *)key address:(NSString *)address {
    NSURL *url = [NSURL URLWithString:address];
    if (!url || [NSFileManager.defaultManager fileExistsAtPath:[self file:key]]) return;
    [lock lock];
    if (busy[key]) return [lock unlock];
    dispatch_group_t done = dispatch_group_create();
    dispatch_group_enter(done);
    busy[key] = done;
    [lock unlock];
    [[session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *) {
        BOOL good = data.length && [response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)response).statusCode == 200;
        if (good) [data writeToFile:[self file:key] atomically:YES];
        [self->lock lock];
        self->count += good;
        [self->busy removeObjectForKey:key];
        [self->lock unlock];
        dispatch_group_leave(done);
    }] resume];
}

- (NSData *)waitForKey:(NSString *)key address:(NSString *)address {
    [self startKey:key address:address];
    [lock lock];
    dispatch_group_t running = busy[key];
    [lock unlock];
    if (running) dispatch_group_wait(running, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(LONGEST_WAIT * NSEC_PER_SEC)));
    return [NSData dataWithContentsOfFile:[self file:key]];
}

@end

@interface CardVersion ()
@property(readwrite) NSString *key, *printing, *name, *set, *number, *address;
@end
@implementation CardVersion
@end

@interface ScanResult ()
@property(readwrite) Verdict verdict;
@property(readwrite) NSArray<CardVersion *> *versions;
@property(readwrite) BOOL askVersion, nameDisagrees;
@property(readwrite) NSArray<NSString *> *namesRead, *closest;
@property(readwrite) NSArray<NSValue *> *corners;
@property(readwrite) NSDictionary<NSString *, NSNumber *> *milliseconds;
@property(readwrite) NSInteger picturesChecked, picturesDownloaded;
@end
@implementation ScanResult
@end

@implementation CardOutline {
@public
    fortmox::Outline value;
    cv::Size picture;
}
- (CGRect)box {
    if (value.corners.empty()) return CGRectZero;
    auto box = cv::boundingRect(value.corners);
    return CGRectMake((double)box.x / picture.width, (double)box.y / picture.height, (double)box.width / picture.width, (double)box.height / picture.height);
}
@end

@implementation CardScanner {
    CardPictures *pictures;
    std::unique_ptr<CardList> cards;
    std::unique_ptr<fortmox::Recognizer> recognizer;
    std::unique_ptr<CardWatcher> watcher;
}

- (instancetype)initWithModels:(NSString *)models cardList:(NSString *)list pictures:(NSString *)folder error:(NSError **)error {
    if (!(self = [super init])) return nil;
    try {
        CardPictures *source = pictures = [[CardPictures alloc] initWithFolder:folder];
        cards = std::make_unique<CardList>(
            list.UTF8String,
            [source](const std::string &key, const std::string &address) {
                @autoreleasepool {
                    NSData *data = [source waitForKey:text(key) address:text(address)];
                    return data ? decoded(data) : cv::Mat();
                }
            },
            [source](const std::vector<std::pair<std::string, std::string>> &wanted) {
                @autoreleasepool {
                    for (size_t i = 0; i < std::min<size_t>(wanted.size(), AT_ONCE); i++) [source startKey:text(wanted[i].first) address:text(wanted[i].second)];
                }
            });
        std::string m = std::string(models.UTF8String) + "/";
        recognizer = std::make_unique<fortmox::Recognizer>(
            fortmox::Models{m + "mtg_4kp_s_r4b_fp16.onnx", m + "mtg_embed_fp16.onnx", m + "en_PP-OCRv3_det_infer.onnx", m + "en_PP-OCRv3_rec_infer.onnx",
                            m + "fingerprints.fmx"},
            *cards, fortmox::Settings::phone(), THREADS);
        watcher = std::make_unique<CardWatcher>([r = recognizer.get()](const cv::Mat &card) { return r->fingerprint(card); });
    } catch (const std::exception &e) {
        if (error) *error = failure(e);
        return nil;
    }
    return self;
}

- (Seen)look:(CVPixelBufferRef)picture {
    try {
        cv::Mat now = photo(picture);
        _outline = [CardOutline new];
        _outline->value = recognizer->findCard(now);
        _outline->picture = now.size();
        auto seen = watcher->look(now, _outline->value.corners);
        return (Seen)seen;
    } catch (const std::exception &e) {
        NSLog(@"look: %s", e.what());
        return SeenNothing;
    }
}

- (BOOL)sameAgain { return watcher->sameAgain(); }

- (void)scanAgain { watcher->again(); }

- (ScanResult *)recognize:(NSData *)jpeg outline:(CardOutline *)outline error:(NSError **)error {
    try {
        NSInteger before = pictures.downloaded;
        CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
        cv::Mat picture = decoded(jpeg);
        if (picture.empty()) throw std::runtime_error("the photo can't be read");
        auto found = recognizer->recognize(picture, USUAL, outline ? &outline->value : nullptr);
        NSMutableDictionary *times = [NSMutableDictionary dictionaryWithObject:@((CFAbsoluteTimeGetCurrent() - start) * 1000) forKey:@"total"];
        for (auto &[step, ms] : found.millis) times[text(step)] = @(ms);

        ScanResult *result = [ScanResult new];
        result.verdict = found.verdict == fortmox::Verdict::Sure ? VerdictSure : found.verdict == fortmox::Verdict::Maybe ? VerdictMaybe : VerdictNone;
        NSMutableArray *versions = [NSMutableArray array], *names = [NSMutableArray array];
        for (auto &v : found.versions) {
            auto *card = cards->find(fortmox::printingOf(v.key));
            if (!card) continue;
            CardVersion *version = [CardVersion new];
            version.key = text(v.key);
            version.printing = text(card->id);
            version.name = text(card->name);
            version.set = text(card->set);
            version.number = text(card->number);
            version.address = text(cards->address(v.key));
            [versions addObject:version];
        }
        for (auto &n : found.names) [names addObject:text(n.name)];
        NSMutableArray *closest = [NSMutableArray array], *corners = [NSMutableArray array];
        for (auto &id : found.closest) [closest addObject:text(id)];
        auto &lies = found.outline.empty() && !found.versions.empty() ? found.versions[0].corners : found.outline;
        for (auto &c : lies) [corners addObject:[NSValue valueWithCGPoint:CGPointMake(c.x, c.y)]];
        result.versions = versions;
        result.namesRead = names;
        result.closest = closest;
        result.corners = corners;
        result.askVersion = found.askVersion;
        result.nameDisagrees = found.nameDisagrees;
        result.milliseconds = times;
        result.picturesChecked = (NSInteger)found.checked.size();
        result.picturesDownloaded = pictures.downloaded - before;
        return result;
    } catch (const std::exception &e) {
        if (error) *error = failure(e);
        return nil;
    }
}

#if TARGET_OS_SIMULATOR
- (CVPixelBufferRef)drawnTableWith:(NSString *)set number:(NSString *)number {
    cv::Mat table(1920, 1080, CV_8UC3, cv::Scalar(120, 140, 150));
    if (set && number) {
        auto *card = cards->find(set.UTF8String, number.UTF8String);
        cv::Mat picture = card ? cards->picture(card->id) : cv::Mat(), warped, mask;
        if (picture.empty()) return nullptr;
        float w = picture.cols, h = picture.rows;
        std::vector<cv::Point2f> from{{0, 0}, {w, 0}, {w, h}, {0, h}}, to{{232, 530}, {850, 514}, {866, 1390}, {214, 1402}};
        auto turn = cv::getPerspectiveTransform(from, to);
        cv::warpPerspective(picture, warped, turn, table.size(), cv::INTER_AREA);
        cv::warpPerspective(cv::Mat(picture.size(), CV_8U, cv::Scalar(255)), mask, turn, table.size());
        warped.copyTo(table, mask);
        cv::GaussianBlur(table, table, {0, 0}, 1.2);
    }
    CVPixelBufferRef out = nullptr;
    CVPixelBufferCreate(nullptr, table.cols, table.rows, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}}, &out);
    CVPixelBufferLockBaseAddress(out, 0);
    cv::Mat bgra(table.rows, table.cols, CV_8UC4, CVPixelBufferGetBaseAddress(out), CVPixelBufferGetBytesPerRow(out));
    cv::cvtColor(table, bgra, cv::COLOR_BGR2BGRA);
    CVPixelBufferUnlockBaseAddress(out, 0);
    return out;
}
#endif

@end
