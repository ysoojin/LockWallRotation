#import <UIKit/UIKit.h>
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>
#include <math.h>
#include <stdlib.h>
#import "Rotation.h"
#import "Schedule.h"

static NSString * const Config = @"/var/mobile/Media/LockWallRotation/config.plist";
static NSString * const PhotoFolder = @"/var/mobile/Media/LockWallRotation/Photos";
static __weak UIViewController *CoverController;
static __weak UIView *ImageHost;
static UIImageView *ImageLayer;
static UIImage *CurrentImage;
static NSString *CurrentPath;
static NSTimer *RotationTimer;
static int ScheduleTimes[LWR_DAY_MINUTES];
static int ScheduleCount;
static NSString *ScheduleText;
static NSDictionary *SlotPhotos;
static NSString *LastSlotKey;
static NSTimeInterval RetryAfter;
static BOOL Enabled = YES, RandomOrder = YES, Visible = NO, Updating = NO;

static void LWRPrepare(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:PhotoFolder withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![fm fileExistsAtPath:Config]) {
        [@{@"Enabled":@YES, @"ScheduleTimes":@"08:00,20:00", @"Mode":@"random"} writeToFile:Config atomically:YES];
    }
}

static void LWRReadSettings(void) {
    NSDictionary *settings = [NSDictionary dictionaryWithContentsOfFile:Config];
    // A malformed configuration disables the overlay, rather than guessing.
    if (!settings) { Enabled = NO; return; }
    id enabled = settings[@"Enabled"];
    Enabled = [enabled isKindOfClass:NSNumber.class] ? [enabled boolValue] : YES;
    id raw = settings[@"ScheduleTimes"] ?: @"08:00,20:00";
    if (![raw isKindOfClass:NSString.class]) { Enabled = NO; return; }
    if (![ScheduleText isEqualToString:raw]) {
        ScheduleCount = lwr_parse_schedule([raw UTF8String], ScheduleTimes);
        ScheduleText = [raw copy];
        LastSlotKey = nil;
        RetryAfter = 0;
    }
    if (ScheduleCount <= 0) { Enabled = NO; return; }
    id mapping = settings[@"SlotPhotos"];
    if (![mapping isKindOfClass:NSDictionary.class]) mapping = @{};
    if (![SlotPhotos isEqual:mapping]) {
        SlotPhotos = [mapping copy];
        LastSlotKey = nil;
        RetryAfter = 0;
    }
    id mode = settings[@"Mode"];
    RandomOrder = !([mode isKindOfClass:NSString.class] && [mode isEqualToString:@"sequential"]);
}

static NSArray<NSString *> *LWRPaths(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *names = [fm contentsOfDirectoryAtPath:PhotoFolder error:NULL];
    NSSet *extensions = [NSSet setWithArray:@[@"jpg", @"jpeg", @"png", @"heic", @"heif"]];
    NSMutableArray *paths = [NSMutableArray array];
    for (NSString *name in [names sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        if ([name hasPrefix:@"."] || ![extensions containsObject:name.pathExtension.lowercaseString]) continue;
        NSString *path = [PhotoFolder stringByAppendingPathComponent:name];
        NSDictionary *attributes = [fm attributesOfItemAtPath:path error:NULL];
        if (![attributes[NSFileType] isEqual:NSFileTypeRegular]) continue;
        [paths addObject:path];
    }
    return paths;
}

static UIImage *LWRDecode(NSString *path) {
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return nil;
    NSDictionary *options = @{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@3000,
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES
    };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) return nil;
    UIImage *result = [UIImage imageWithCGImage:image];
    CGImageRelease(image);
    return result;
}

// Only use a lock-screen-specific wallpaper view if one is present in CoverSheet.
// A direct background child is safer than modifying any shared wallpaper controller.
static UIView *LWRWallpaperHost(UIView *root) {
    for (UIView *child in root.subviews) {
        if (child == ImageLayer) continue;
        if ([NSStringFromClass(child.class) isEqualToString:@"CSWallpaperView"]) return child;
    }
    return root;
}

static void LWRDetach(void) {
    [ImageLayer removeFromSuperview];
    ImageLayer = nil;
    ImageHost = nil;
}

static void LWRPresent(void) {
    UIView *root = CoverController.viewIfLoaded;
    if (!Visible || !root.window || !Enabled || !CurrentImage) { LWRDetach(); return; }
    UIView *host = LWRWallpaperHost(root);
    if (ImageHost != host || ImageLayer.superview != host) {
        LWRDetach();
        ImageLayer = [[UIImageView alloc] initWithFrame:host.bounds];
        ImageLayer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        ImageLayer.contentMode = UIViewContentModeScaleAspectFill;
        ImageLayer.clipsToBounds = YES;
        ImageLayer.userInteractionEnabled = NO;
        ImageLayer.isAccessibilityElement = NO;
        ImageLayer.accessibilityElementsHidden = YES;
        ImageHost = host;
        // Keep the view below all CoverSheet foreground controls.
        if (host == root) [host insertSubview:ImageLayer atIndex:0];
        else [host addSubview:ImageLayer];
    }
    ImageLayer.frame = host.bounds;
    if (ImageLayer.image != CurrentImage) ImageLayer.image = CurrentImage;
}

// Each selected time starts a daily range ending at the next selected time.
// Gregorian local time follows the device timezone, including midnight rollover.
static NSString *LWRSlotKey(NSDate *now, int *minute) {
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = NSTimeZone.localTimeZone;
    NSDateComponents *clock = [calendar components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:now];
    int previous = 0;
    int slot = lwr_latest_slot(ScheduleTimes, ScheduleCount, (int)(clock.hour*60+clock.minute), &previous);
    if (slot < 0) return nil;
    *minute = ScheduleTimes[slot];
    NSDate *day = previous ? [calendar dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:now options:0] : now;
    NSDateComponents *date = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:day];
    return [NSString stringWithFormat:@"%04ld-%02ld-%02ld/%04d", (long)date.year, (long)date.month, (long)date.day, ScheduleTimes[slot]];
}

static void LWRSchedule(void);
static void LWRRefresh(void) {
    if (Updating || !Visible) return;
    Updating = YES;
    @try {
        LWRReadSettings();
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        int minute = -1;
        NSString *slotKey = Enabled ? LWRSlotKey(NSDate.date, &minute) : nil;
        if (!Enabled || !slotKey) {
            CurrentImage = nil; CurrentPath = nil; LastSlotKey = nil; RetryAfter = 0;
            LWRDetach();
        } else if ((!LastSlotKey || [slotKey compare:LastSlotKey] == NSOrderedDescending || !CurrentImage) && now >= RetryAfter) {
            NSArray<NSString *> *paths = LWRPaths();
            NSUInteger idx = CurrentPath ? [paths indexOfObject:CurrentPath] : NSNotFound;
            size_t next = lwr_next(paths.count, idx == NSNotFound ? SIZE_MAX : idx, RandomOrder, arc4random());
            UIImage *image = nil;
            NSString *path = nil;
            // An explicit per-time assignment takes priority over global rotation.
            NSString *timeLabel = [NSString stringWithFormat:@"%02d:%02d", minute/60, minute%60];
            id fixed = SlotPhotos[timeLabel];
            if ([fixed isKindOfClass:NSString.class] && [fixed length] && [[fixed lastPathComponent] isEqual:fixed]) {
                NSString *candidate = [PhotoFolder stringByAppendingPathComponent:fixed];
                if ([paths containsObject:candidate]) {
                    image = LWRDecode(candidate);
                    if (image) path = candidate;
                }
            }
            // If automatic selection (or assigned file missing), try the rotation pool.
            for (NSUInteger attempt=0; !image && next != SIZE_MAX && attempt<paths.count; ++attempt) {
                NSUInteger i = (next + attempt) % paths.count;
                path = paths[i];
                image = LWRDecode(path);
                if (image) break;
            }
            if (image) {
                CurrentImage = image;
                CurrentPath = path;
                LastSlotKey = slotKey;
                RetryAfter = 0;
            } else {
                // Do not hammer the image decoder if the photo folder is empty or corrupt.
                RetryAfter = now + 30;
            }
        }
        LWRPresent();
    } @finally {
        Updating = NO;
    }
    LWRSchedule();
}

static void LWRSchedule(void) {
    [RotationTimer invalidate];
    RotationTimer = nil;
    if (!Visible) return;
    // Poll settings while CoverSheet is visible; align to the next minute boundary.
    NSTimeInterval seconds = NSDate.date.timeIntervalSince1970;
    NSTimeInterval delay = MAX(0.05, MIN(5.0, 60.0 - fmod(seconds, 60.0)));
    RotationTimer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(__unused NSTimer *timer) {
        LWRRefresh();
    }];
    RotationTimer.tolerance = 0.1;
    [NSRunLoop.mainRunLoop addTimer:RotationTimer forMode:NSRunLoopCommonModes];
}

%hook CSCoverSheetViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    CoverController = (UIViewController *)self;
    Visible = YES;
    LWRRefresh();
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (CoverController == (UIViewController *)self) {
        Visible = NO;
        [RotationTimer invalidate]; RotationTimer = nil;
        LWRDetach();
        CoverController = nil;
    }
}
- (void)viewDidLayoutSubviews {
    %orig;
    if (Visible && CoverController == (UIViewController *)self && !Updating) LWRPresent();
}
%end

%ctor {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
        if (!NSClassFromString(@"CSCoverSheetViewController")) {
            dlopen("/System/Library/PrivateFrameworks/CoverSheet.framework/CoverSheet", RTLD_LAZY | RTLD_LOCAL);
        }
        if (!NSClassFromString(@"CSCoverSheetViewController")) {
            NSLog(@"[LockWallRotation] CoverSheet class unavailable; tweak not enabled.");
            return;
        }
        LWRPrepare();
        %init;
    }
}
