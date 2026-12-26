#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <stdlib.h>
#import "Rotation.h"
#import "Schedule.h"
#import "ImageLayout.h"
#import "AODPolicy.h"

static NSString * const Config = @"/var/mobile/Media/LockWallRotation/config.plist";
static NSString * const PhotoFolder = @"/var/mobile/Media/LockWallRotation/Photos";
static __weak UIViewController *CoverController;
static __weak UIViewController *LastCoverController;
static long long LastClockMinute = -1;
static BOOL ClockPulseQueued = NO, ClockRecovered = NO;
static BOOL LWRIsUILocked(void);
static void LWRInstallClockHooks(void);
static __weak UIView *ImageHost;
static NSMapTable<UIView *, NSNumber *> *SuppressedWallpaperViews;
static NSMapTable<UIView *, NSNumber *> *SuppressedFloatingLayers;
static BOOL ReplicaGuard = NO;
static void LWRInstallReplicaHooks(void);
static BOOL Presenting = NO;
static NSTimeInterval LastSuppression;
static UIImageView *ImageLayer;
static UIImageView *TransitionImageLayer;
static UIImage *CurrentImage;
static NSString *CurrentPath;
static NSString *PhotoFitMode;
static NSDictionary *PhotoAdjustments;
static BOOL LayoutDirty = NO;
static UIImage *PreparedImage;
static NSString *PreparedPath, *PreparedSlotKey;
static BOOL PendingPresentationCommit = NO;
static void LWRClearPrepared(void) {
    PreparedImage = nil; PreparedPath = nil; PreparedSlotKey = nil;
}
static dispatch_source_t RotationTimer;
static int ScheduleTimes[LWR_DAY_MINUTES];
static int ScheduleEnds[LWR_DAY_MINUTES];
static NSDictionary *SlotEnds;
static int ScheduleCount;
static NSString *ScheduleText;
static NSDictionary *SlotPhotos;
static NSString *LastSlotKey;
static NSTimeInterval RetryAfter;
static BOOL Enabled = YES, RandomOrder = YES, Visible = NO, Updating = NO;
static BOOL AutomaticRotation = NO;
static BOOL ShowAODWallpaper = NO;
static NSInteger BacklightTarget = -1;
static NSTimeInterval BacklightTargetUntil = 0;
static int AutoIntervalMinutes = 5;
static NSTimeInterval AutoAnchor = 0;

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
    id showAOD = settings[@"ShowAODWallpaper"];
    ShowAODWallpaper = [showAOD isKindOfClass:NSNumber.class] && [showAOD boolValue];
    id fit = settings[@"PhotoFitMode"];
    if (![@[@"fit",@"fill",@"stretch"] containsObject:fit ?: @""]) fit = @"fit";
    id adjustments = settings[@"PhotoAdjustments"];
    if (![adjustments isKindOfClass:NSDictionary.class]) adjustments = @{};
    if (![PhotoFitMode isEqual:fit] || ![PhotoAdjustments isEqual:adjustments]) {
        PhotoFitMode = [fit copy]; PhotoAdjustments = [adjustments copy];
        LayoutDirty = YES; LWRClearPrepared();
    }
    BOOL automatic = [settings[@"RotationKind"] isEqual:@"interval"];
    if (automatic != AutomaticRotation) {
        AutomaticRotation = automatic;
        LastSlotKey = nil; LWRClearPrepared(); RetryAfter = 0;
    }
    if (AutomaticRotation) {
        id rawInterval = settings[@"AutoIntervalMinutes"];
        int interval = [rawInterval isKindOfClass:NSNumber.class] ? [rawInterval intValue] : 5;
        if (interval<1 || interval>1440) interval=5;
        id rawAnchor = settings[@"AutoAnchor"];
        NSTimeInterval anchor = [rawAnchor isKindOfClass:NSNumber.class] ? [rawAnchor doubleValue] : 0;
        if (!isfinite(anchor) || anchor<0) anchor=0;
        BOOL random = ![settings[@"AutoMode"] isEqual:@"sequential"];
        if (interval!=AutoIntervalMinutes || anchor!=AutoAnchor) {
            LastSlotKey = nil; LWRClearPrepared(); RetryAfter = 0;
        }
        if (random!=RandomOrder) LWRClearPrepared();
        AutoIntervalMinutes=interval; AutoAnchor=anchor; RandomOrder=random;
        return; // independent of schedule times and assigned photos
    }
    id raw = settings[@"ScheduleTimes"] ?: @"08:00,20:00";
    if (![raw isKindOfClass:NSString.class]) { Enabled = NO; return; }
    if (![ScheduleText isEqualToString:raw]) {
        ScheduleCount = lwr_parse_schedule([raw UTF8String], ScheduleTimes);
        ScheduleText = [raw copy];
        LastSlotKey = nil;
        LWRClearPrepared();
        RetryAfter = 0;
    }
    if (ScheduleCount <= 0) { Enabled = NO; return; }
    id endMap = settings[@"SlotEnds"];
    if (![endMap isKindOfClass:NSDictionary.class]) endMap = @{};
    if (![SlotEnds isEqual:endMap]) {
        SlotEnds = [endMap copy];
        LastSlotKey = nil;
        LWRClearPrepared();
        RetryAfter = 0;
    }
    for (int i=0; i<ScheduleCount; ++i) {
        int start = ScheduleTimes[i];
        NSString *key = [NSString stringWithFormat:@"%02d:%02d", start/60, start%60];
        id end = SlotEnds[key];
        int parsed = [end isKindOfClass:NSString.class] ? lwr_parse_minute([end UTF8String]) : -1;
        ScheduleEnds[i] = parsed>=0 ? parsed : ScheduleTimes[(i+1)%ScheduleCount];
    }
    id mapping = settings[@"SlotPhotos"];
    if (![mapping isKindOfClass:NSDictionary.class]) mapping = @{};
    if (![SlotPhotos isEqual:mapping]) {
        SlotPhotos = [mapping copy];
        LastSlotKey = nil;
        LWRClearPrepared();
        RetryAfter = 0;
    }
    id mode = settings[@"Mode"];
    BOOL random = !([mode isKindOfClass:NSString.class] && [mode isEqualToString:@"sequential"]);
    if (random != RandomOrder) LWRClearPrepared();
    RandomOrder = random;
}

static NSArray<NSString *> *LWRPaths(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *names = [fm contentsOfDirectoryAtPath:PhotoFolder error:NULL];
    NSSet *extensions = [NSSet setWithArray:@[@"jpg", @"jpeg", @"png", @"heic", @"heif"]];
    NSMutableArray *paths = [NSMutableArray array];
    NSMutableDictionary<NSNumber *, NSMutableArray<NSString *> *> *bySize = [NSMutableDictionary dictionary];
    for (NSString *name in [names sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        if ([name hasPrefix:@"."] || ![extensions containsObject:name.pathExtension.lowercaseString]) continue;
        NSString *path = [PhotoFolder stringByAppendingPathComponent:name];
        NSDictionary *attributes = [fm attributesOfItemAtPath:path error:NULL];
        if (![attributes[NSFileType] isEqual:NSFileTypeRegular]) continue;
        NSNumber *size = attributes[NSFileSize];
        NSMutableArray *sameSize = size ? bySize[size] : nil;
        BOOL duplicate = NO;
        if (sameSize.count) {
            NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
            for (NSString *other in sameSize) {
                NSData *first = [NSData dataWithContentsOfFile:other options:NSDataReadingMappedIfSafe error:NULL];
                if (data && [data isEqualToData:first]) { duplicate=YES; break; }
            }
        }
        if (duplicate) continue;
        [paths addObject:path];
        if (size) {
            if (!sameSize) { sameSize=[NSMutableArray array]; bySize[size]=sameSize; }
            [sameSize addObject:path];
        }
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

static UIImage *LWRRenderImage(UIImage *image, NSString *path) {
    if (!image || !path) return image;
    id entry = PhotoAdjustments[path.lastPathComponent];
    BOOL manual = [entry isKindOfClass:NSDictionary.class];
    LWRImageMode mode = manual ? LWRManual : [PhotoFitMode isEqual:@"fill"] ? LWRFill :
                        [PhotoFitMode isEqual:@"stretch"] ? LWRStretch : LWRFit;
    if (mode == LWRFill) return image; // existing aspect-fill presentation
    double zoom=1, x=0, y=0;
    if (manual) {
        if ([entry[@"zoom"] isKindOfClass:NSNumber.class]) zoom=[entry[@"zoom"] doubleValue];
        if ([entry[@"x"] isKindOfClass:NSNumber.class]) x=[entry[@"x"] doubleValue];
        if ([entry[@"y"] isKindOfClass:NSNumber.class]) y=[entry[@"y"] doubleValue];
    }
    UIScreen *screen = UIScreen.mainScreen;
    CGSize bounds = screen.bounds.size;
    CGFloat width=MIN(bounds.width,bounds.height)*screen.scale;
    CGFloat height=MAX(bounds.width,bounds.height)*screen.scale;
    if (height>3000) { width*=3000/height; height=3000; }
    width=round(width); height=round(height);
    LWRImageRect rect=lwr_image_rect(image.size.width,image.size.height,width,height,mode,zoom,x,y);
    if (rect.width<=0 || rect.height<=0) return image;
    UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat defaultFormat];
    format.scale=1; format.opaque=YES;
    UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(width,height) format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextSetFillColorWithColor(context.CGContext,UIColor.blackColor.CGColor);
        CGContextFillRect(context.CGContext,CGRectMake(0,0,width,height));
        [image drawInRect:CGRectMake(rect.x,rect.y,rect.width,rect.height)];
    }];
}

// Keep only the replacement image visible, not the system's separate wallpaper
// background/foreground layers. Never change shared wallpaper files or UI controls.
static BOOL LWRHasForegroundControls(UIView *view, NSUInteger depth) {
    if (depth > 16) return YES; // unknown complex hierarchy: do not hide it.
    if ([view isKindOfClass:UIControl.class] || [view isKindOfClass:UILabel.class] ||
        [view isKindOfClass:UITextView.class] || [view isKindOfClass:UITextField.class]) return YES;
    NSString *name = NSStringFromClass(view.class).lowercaseString;
    for (NSString *part in @[@"notification", @"quickaction", @"passcode", @"dateview",
                              @"clock", @"widget", @"legibility", @"mediacontrol", @"statusbar",
                              @"affordance", @"camera", @"authentication"]) {
        if ([name containsString:part]) return YES;
    }
    for (UIView *child in view.subviews) {
        if (child != ImageLayer && LWRHasForegroundControls(child, depth+1)) return YES;
    }
    return NO;
}
// iOS 17.0 diagnostic: PBUIPosterFloatingLayerReplica is a full-screen
// portal replica above the clock and the new image. Its name does not end in View.
static BOOL LWRIsFloatingReplica(UIView *view) {
    for (Class cls = view.class; cls && cls != UIView.class; cls = class_getSuperclass(cls)) {
        if ([NSStringFromClass(cls) isEqualToString:@"PBUIPosterFloatingLayerReplica"]) return YES;
    }
    return NO;
}
// Only guard the diagnosed private class inside our active lock-screen view.
static BOOL LWRReplicaIsScoped(UIView *view) {
    UIView *root = CoverController.viewIfLoaded;
    return !ReplicaGuard && Visible && Enabled && CurrentImage && root &&
        root == ImageHost && ImageLayer.superview == root &&
        [view isDescendantOfView:root] && LWRIsFloatingReplica(view);
}
static void LWRHideLayer(UIView *view) {
    if (!SuppressedFloatingLayers) SuppressedFloatingLayers = [NSMapTable weakToStrongObjectsMapTable];
    if (![SuppressedFloatingLayers objectForKey:view]) {
        [SuppressedFloatingLayers setObject:@(view.layer.hidden) forKey:view];
    }
    if (!view.layer.hidden) view.layer.hidden = YES;
}
static void LWRProtectReplica(UIView *view) {
    if (!LWRReplicaIsScoped(view)) return;
    LWRInstallReplicaHooks();
    ReplicaGuard = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        LWRHideLayer(view);
        // The actual old wallpaper is the portal immediately inside the replica.
        // Keeping its layer hidden also covers direct changes to the parent layer.
        for (UIView *child in view.subviews) {
            if ([NSStringFromClass(child.class) isEqualToString:@"_UIPortalView"]) LWRHideLayer(child);
        }
        if (!SuppressedWallpaperViews) SuppressedWallpaperViews = [NSMapTable weakToStrongObjectsMapTable];
        if (![SuppressedWallpaperViews objectForKey:view])
            [SuppressedWallpaperViews setObject:@(view.alpha) forKey:view];
        if (view.alpha != 0.0) [UIView performWithoutAnimation:^{ view.alpha = 0.0; }];
    } @finally {
        [CATransaction commit];
        ReplicaGuard = NO;
    }
}
static void LWRRestoreReplicaOutsideCover(UIView *view) {
    if (ReplicaGuard || LWRReplicaIsScoped(view)) return;
    ReplicaGuard = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        NSNumber *alpha = [SuppressedWallpaperViews objectForKey:view];
        if (alpha && view.alpha == 0.0) view.alpha = alpha.doubleValue;
        [SuppressedWallpaperViews removeObjectForKey:view];
        NSNumber *hidden = [SuppressedFloatingLayers objectForKey:view];
        if (hidden && view.layer.hidden) view.layer.hidden = hidden.boolValue;
        [SuppressedFloatingLayers removeObjectForKey:view];
        for (UIView *child in view.subviews) {
            NSNumber *childHidden = [SuppressedFloatingLayers objectForKey:child];
            if (childHidden && child.layer.hidden) child.layer.hidden = childHidden.boolValue;
            [SuppressedFloatingLayers removeObjectForKey:child];
        }
    } @finally {
        [CATransaction commit];
        ReplicaGuard = NO;
    }
}
static BOOL LWRWallpaperOnlyView(UIView *view, BOOL inCoverTree, BOOL lockWindow) {
    if (!view || view == ImageLayer || view == TransitionImageLayer || [view isKindOfClass:UIControl.class]) return NO;
    if (inCoverTree && LWRIsFloatingReplica(view)) return !LWRHasForegroundControls(view, 0);
    for (Class cls = view.class; cls && cls != UIView.class; cls = class_getSuperclass(cls)) {
        NSString *n = NSStringFromClass(cls).lowercaseString;
        BOOL cs = [n hasPrefix:@"cs"];
        BOOL sb = [n hasPrefix:@"sb"];
        BOOL poster = [n hasPrefix:@"pr"] || [n hasPrefix:@"pbui"];
        BOOL wallpaper = [n containsString:@"wallpaper"] && [n containsString:@"view"];
        BOOL posterVisual = poster && [n containsString:@"poster"] && [n containsString:@"view"] &&
            ([n containsString:@"foreground"] || [n containsString:@"floating"] || [n containsString:@"background"]);
        if (!(cs && wallpaper) && !((inCoverTree || lockWindow) && ((sb && wallpaper) || posterVisual))) continue;
        for (NSString *part in @[@"button", @"control", @"picker", @"preview", @"editing", @"configuration",
                                  @"vibrant", @"legibility", @"effect", @"transition", @"containercontroller"]) {
            if ([n containsString:part]) return NO;
        }
        return !LWRHasForegroundControls(view, 0);
    }
    return NO;
}
static void LWRRestoreWallpaperViews(void) {
    for (UIView *view in SuppressedWallpaperViews.keyEnumerator.allObjects) {
        NSNumber *alpha = [SuppressedWallpaperViews objectForKey:view];
        // Only revert a value that we actually suppressed.
        if (alpha && view.alpha == 0.0) {
            [UIView performWithoutAnimation:^{ view.alpha = alpha.doubleValue; }];
        }
    }
    [SuppressedWallpaperViews removeAllObjects];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (UIView *view in SuppressedFloatingLayers.keyEnumerator.allObjects) {
        NSNumber *wasHidden = [SuppressedFloatingLayers objectForKey:view];
        if (wasHidden && view.layer.hidden) view.layer.hidden = wasHidden.boolValue;
    }
    [CATransaction commit];
    [SuppressedFloatingLayers removeAllObjects];
}
static void LWRHideWallpaperTree(UIView *view, UIView *root, BOOL inCoverTree, BOOL lockWindow, NSUInteger depth) {
    if (!view || view == ImageLayer || view == TransitionImageLayer || depth > 24) return;
    inCoverTree = inCoverTree || view == root;
    if (view != root && ![view isKindOfClass:UIWindow.class] && LWRWallpaperOnlyView(view, inCoverTree, lockWindow)) {
        if (inCoverTree && LWRIsFloatingReplica(view)) {
            LWRProtectReplica(view);
            return;
        }
        if (!SuppressedWallpaperViews) SuppressedWallpaperViews = [NSMapTable weakToStrongObjectsMapTable];
        if (view.alpha > 0) {
            if (![SuppressedWallpaperViews objectForKey:view]) [SuppressedWallpaperViews setObject:@(view.alpha) forKey:view];
            [UIView performWithoutAnimation:^{ view.alpha = 0.0; }];
        }
        return;
    }
    for (UIView *child in view.subviews) LWRHideWallpaperTree(child, root, inCoverTree, lockWindow, depth+1);
}
// The pull-down CoverSheet animation has its own background container, outside
// CSCoverSheetView. The old wallpaper can be exposed while the main view slides in.
static UIView *LWRFindTransitionBackground(UIView *view, UIView *root, NSUInteger depth) {
    if (!view || view == root || depth > 12) return nil;
    if ([NSStringFromClass(view.class) isEqualToString:@"SBCoverSheetPanelBackgroundContainerView"] &&
        !LWRHasForegroundControls(view, 0)) return view;
    for (UIView *child in view.subviews) {
        UIView *found = LWRFindTransitionBackground(child, root, depth+1);
        if (found) return found;
    }
    return nil;
}
// Read-only access to native display state. Never change the system backlight.
// Guard private selectors and their ABI for different iOS builds.
static id LWRBacklightController(void) {
    Class cls=NSClassFromString(@"SBBacklightController");
    SEL shared=NSSelectorFromString(@"sharedInstanceIfExists");
    if (!cls) return nil;
    if (![cls respondsToSelector:shared]) shared=NSSelectorFromString(@"sharedInstance");
    Method method=class_getClassMethod(cls,shared);
    if (!method || method_getNumberOfArguments(method)!=2) return nil;
    char ret[16]={0}; method_getReturnType(method,ret,sizeof(ret));
    if (ret[0]!='@') return nil;
    return ((id(*)(id,SEL))objc_msgSend)(cls,shared);
}
static NSInteger LWRReadBacklightState(id controller) {
    SEL selector=NSSelectorFromString(@"backlightState");
    Method method=class_getInstanceMethod([controller class],selector);
    if (!controller || !method || method_getNumberOfArguments(method)!=2) return -1;
    char ret[16]={0}; method_getReturnType(method,ret,sizeof(ret));
    switch (ret[0]) {
        case 'q': case 'Q': return ((NSInteger(*)(id,SEL))objc_msgSend)(controller,selector);
        case 'i': case 'I': return ((int(*)(id,SEL))objc_msgSend)(controller,selector);
        default: return -1;
    }
}
static BOOL LWRReadScreenDim(id controller, BOOL *known) {
    *known=NO;
    SEL selector=NSSelectorFromString(@"screenIsDim");
    Method method=class_getInstanceMethod([controller class],selector);
    if (!controller || !method || method_getNumberOfArguments(method)!=2) return NO;
    char ret[16]={0}; method_getReturnType(method,ret,sizeof(ret));
    if (ret[0]!='B' && ret[0]!='c') return NO;
    *known=YES;
    return ((BOOL(*)(id,SEL))objc_msgSend)(controller,selector);
}
static BOOL LWRShouldBlackAOD(void) {
    if (ShowAODWallpaper) return NO;
    id controller=LWRBacklightController();
    NSInteger state=LWRReadBacklightState(controller);
    if (BacklightTarget>=0 && (state<0 || NSProcessInfo.processInfo.systemUptime<BacklightTargetUntil))
        state=BacklightTarget;
    BOOL known=NO, dim=NO;
    if (state<0) dim=LWRReadScreenDim(controller,&known);
    return lwr_hide_aod_wallpaper(ShowAODWallpaper,state,known,dim);
}
static UIImage *LWRPresentationImage(void) {
    if (!CurrentImage || !LWRShouldBlackAOD()) return CurrentImage;
    // Keep an opaque black replacement in the same protected layer instead of
    // detaching it (which would restore the system wallpaper / floating replica).
    static UIImage *blackImage;
    if (!blackImage) {
        UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat defaultFormat];
        format.scale=1; format.opaque=YES;
        UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1,1) format:format];
        blackImage=[renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGContextSetFillColorWithColor(context.CGContext,UIColor.blackColor.CGColor);
            CGContextFillRect(context.CGContext,CGRectMake(0,0,1,1));
        }];
    }
    return blackImage;
}

// Set the predecoded bitmap directly in the same Core Animation transaction,
// instead of relying on a later UIKit display pass.
static void LWRSetImageImmediately(UIImageView *view, UIImage *image) {
    if (!view || !image || view.image == image) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    view.image = image;
    if (image.CGImage) {
        view.layer.contentsGravity = kCAGravityResizeAspectFill;
        view.layer.contents = (__bridge id)image.CGImage;
    }
    [CATransaction commit];
    PendingPresentationCommit = YES;
}
static void LWRUpdateTransitionBackground(UIWindow *window, UIView *root, UIImage *presentationImage) {
    NSString *name = NSStringFromClass(window.class);
    if (![name isEqualToString:@"SBCoverSheetWindow"]) return;
    UIView *background = LWRFindTransitionBackground(window, root, 0);
    if (!background) return;
    if (TransitionImageLayer.superview != background) {
        [TransitionImageLayer removeFromSuperview];
        TransitionImageLayer = [[UIImageView alloc] initWithFrame:background.bounds];
        TransitionImageLayer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        TransitionImageLayer.contentMode = UIViewContentModeScaleAspectFill;
        TransitionImageLayer.clipsToBounds = YES;
        TransitionImageLayer.opaque = YES;
        TransitionImageLayer.backgroundColor = UIColor.blackColor;
        TransitionImageLayer.userInteractionEnabled = NO;
        TransitionImageLayer.accessibilityElementsHidden = YES;
        LWRSetImageImmediately(TransitionImageLayer, presentationImage);
        [background addSubview:TransitionImageLayer];
    }
    TransitionImageLayer.frame = background.bounds;
    LWRSetImageImmediately(TransitionImageLayer, presentationImage);
    if (background.subviews.lastObject != TransitionImageLayer) [background bringSubviewToFront:TransitionImageLayer];
}
static void LWRDetach(void) {
    [TransitionImageLayer removeFromSuperview];
    TransitionImageLayer = nil;
    [ImageLayer removeFromSuperview];
    ImageLayer = nil;
    ImageHost = nil;
    LWRRestoreWallpaperViews();
    LastSuppression = 0;
}
static void LWRPresent(void) {
    if (Presenting) return;
    Presenting = YES;
    @try {
        UIView *root = CoverController.viewIfLoaded;
        UIWindow *window = root.window;
        if (!Visible || !Enabled || !CurrentImage) { LWRDetach(); return; }
        // A temporary missing window during AOD transition must not tear down the image.
        if (!root) return;
        if (ImageHost != root || ImageLayer.superview != root) {
            LWRDetach();
            ImageLayer = [[UIImageView alloc] initWithFrame:root.bounds];
            ImageLayer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            ImageLayer.contentMode = UIViewContentModeScaleAspectFill;
            ImageLayer.clipsToBounds = YES;
            ImageLayer.opaque = YES;
            ImageLayer.backgroundColor = UIColor.blackColor;
            ImageLayer.userInteractionEnabled = NO;
            ImageLayer.isAccessibilityElement = NO;
            ImageLayer.accessibilityElementsHidden = YES;
            ImageHost = root;
            // Above background-only siblings, but below the first detected
            // foreground control container. Avoid raising the image over controls.
            NSArray<UIView *> *children = root.subviews;
            NSUInteger insertion = 0;
            for (NSUInteger i=0; i<children.count; ++i) {
                if (LWRHasForegroundControls(children[i], 0)) { insertion = i; break; }
                if (LWRWallpaperOnlyView(children[i], YES, YES)) insertion = i+1;
            }
            [root insertSubview:ImageLayer atIndex:insertion];
        }
        ImageLayer.frame = root.bounds;
        UIImage *presentationImage=LWRPresentationImage();
        LWRSetImageImmediately(ImageLayer, presentationImage);
        if (!window) {
            LWRHideWallpaperTree(root, root, YES, NO, 0);
            return;
        }
        LWRUpdateTransitionBackground(window, root, presentationImage);
        NSString *windowClass = NSStringFromClass(window.class).lowercaseString;
        BOOL lockWindow = [windowClass containsString:@"coversheet"] || [windowClass containsString:@"lockscreen"];
        // Includes background or floating foreground siblings in the lock-screen
        // window; unrelated windows and non-wallpaper views are not modified.
        // SpringBoard may reset the replica on the AOD-to-awake transition.
        // Reassert the known replica immediately at layout, without rescanning.
        for (UIView *replica in SuppressedFloatingLayers.keyEnumerator.allObjects) {
            if (LWRIsFloatingReplica(replica)) {
                if (LWRReplicaIsScoped(replica)) LWRProtectReplica(replica);
                else LWRRestoreReplicaOutsideCover(replica);
                continue;
            }
            if (!LWRReplicaIsScoped(replica.superview)) {
                NSNumber *hidden = [SuppressedFloatingLayers objectForKey:replica];
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                if (hidden && replica.layer.hidden) replica.layer.hidden = hidden.boolValue;
                [CATransaction commit];
                [SuppressedFloatingLayers removeObjectForKey:replica];
                continue;
            }
            if (!replica.layer.hidden) {
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                replica.layer.hidden = YES;
                [CATransaction commit];
            }
        }
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (LastSuppression == 0 || now - LastSuppression >= 0.25) {
            LastSuppression = now;
            LWRHideWallpaperTree(window, root, NO, lockWindow, 0);
        }
    } @finally {
        Presenting = NO;
    }
}

// Each selected time starts a daily range ending at the next selected time.
// Gregorian local time follows the device timezone, including midnight rollover.
static NSString *LWRSlotKey(NSDate *now, int *minute) {
    if (AutomaticRotation) {
        *minute = -1;
        long long bucket = lwr_interval_bucket(now.timeIntervalSince1970, AutoAnchor, AutoIntervalMinutes);
        return bucket<0 ? nil : [NSString stringWithFormat:@"auto/%020lld", bucket];
    }
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = NSTimeZone.localTimeZone;
    NSDateComponents *clock = [calendar components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:now];
    int previous = 0;
    int slot = lwr_range_or_last(ScheduleTimes, ScheduleEnds, ScheduleCount, (int)(clock.hour*60+clock.minute), &previous);
    if (slot < 0) return nil;
    *minute = ScheduleTimes[slot];
    NSDate *day = previous ? [calendar dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:now options:0] : now;
    NSDateComponents *date = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:day];
    return [NSString stringWithFormat:@"%04ld-%02ld-%02ld/%04d", (long)date.year, (long)date.month, (long)date.day, ScheduleTimes[slot]];
}

// Calculate the next actual start boundary in local calendar time.
// A schedule gap holds the previous image until the next start.
static NSDate *LWRNextBoundary(NSDate *now) {
    if (!Enabled) return nil;
    if (AutomaticRotation) {
        return [now dateByAddingTimeInterval:lwr_interval_next_delay(now.timeIntervalSince1970, AutoAnchor, AutoIntervalMinutes)];
    }
    if (ScheduleCount<=0) return nil;
    NSCalendar *calendar=[[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone=NSTimeZone.localTimeZone;
    NSDateComponents *parts=[calendar components:NSCalendarUnitHour|NSCalendarUnitMinute fromDate:now];
    int index=lwr_next_start(ScheduleTimes, ScheduleCount, (int)(parts.hour*60+parts.minute));
    if (index<0) return nil;
    NSDateComponents *target=[[NSDateComponents alloc] init];
    target.hour=ScheduleTimes[index]/60;
    target.minute=ScheduleTimes[index]%60;
    target.second=0;
    return [calendar nextDateAfterDate:now matchingComponents:target options:NSCalendarMatchNextTime];
}
static UIImage *LWRSelectImage(int minute, NSString **outPath) {
    NSArray<NSString *> *paths = LWRPaths();
    NSUInteger idx = CurrentPath ? [paths indexOfObject:CurrentPath] : NSNotFound;
    size_t next = lwr_next(paths.count, idx == NSNotFound ? SIZE_MAX : idx, RandomOrder, arc4random());
    UIImage *image = nil;
    NSString *path = nil;
    // An explicit per-time assignment takes priority over global rotation.
    NSString *timeLabel = [NSString stringWithFormat:@"%02d:%02d", minute/60, minute%60];
    id fixed = AutomaticRotation ? nil : SlotPhotos[timeLabel];
    if ([fixed isKindOfClass:NSString.class] && [fixed length] && [[fixed lastPathComponent] isEqual:fixed]) {
        NSString *candidate = [PhotoFolder stringByAppendingPathComponent:fixed];
        if ([NSFileManager.defaultManager fileExistsAtPath:candidate] &&
            [@[@"jpg",@"jpeg",@"png",@"heic",@"heif"] containsObject:candidate.pathExtension.lowercaseString] &&
            [[NSFileManager.defaultManager attributesOfItemAtPath:candidate error:NULL][NSFileType] isEqual:NSFileTypeRegular]) {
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
    if (outPath) *outPath = image ? path : nil;
    return LWRRenderImage(image,path);
}
static void LWRPrefetchNext(void) {
    if (!Enabled || !CurrentImage || !LastSlotKey) return;
    // Prepare only the immediately upcoming slot, never show it early.
    int minute = -1;
    NSDate *now = NSDate.date;
    NSDate *boundary=LWRNextBoundary(now);
    if (!boundary || [boundary timeIntervalSinceDate:now]>60.1) return;
    NSString *key = LWRSlotKey([boundary dateByAddingTimeInterval:0.05], &minute);
    if (!key || [key compare:LastSlotKey] != NSOrderedDescending) return;
    if ([key isEqualToString:PreparedSlotKey]) return;
    LWRClearPrepared();
    NSString *path = nil;
    UIImage *image = LWRSelectImage(minute, &path);
    PreparedSlotKey = key; // even on a bad file, retry at the actual boundary
    if (image && path) {
        PreparedImage = image;
        PreparedPath = path;
    }
}
static void LWRCommitPendingPresentation(void) {
    // Called only from a top-level main-queue timer/block, not inside layout.
    if (!PendingPresentationCommit) return;
    PendingPresentationCommit = NO;
    [CATransaction flush];
}
static void LWRSchedule(BOOL changedSlot);
static void LWRStopTimer(void) {
    if (RotationTimer) { dispatch_source_cancel(RotationTimer); RotationTimer = nil; }
}
static void LWRRefresh(void) {
    if (Updating || !Visible) return;
    if (ClockRecovered && (!LWRIsUILocked() || !CoverController.viewIfLoaded.window ||
                           CoverController.viewIfLoaded.window.hidden)) {
        ClockRecovered = NO; Visible = NO; CoverController = nil;
        LWRStopTimer(); LWRDetach(); return;
    }
    Updating = YES;
    BOOL changedSlot = NO;
    @try {
        LWRReadSettings();
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        int minute = -1;
        NSString *slotKey = Enabled ? LWRSlotKey(NSDate.date, &minute) : nil;
        if (LayoutDirty) {
            LayoutDirty = NO;
            if (Enabled && slotKey && CurrentImage && CurrentPath && [slotKey isEqual:LastSlotKey]) {
                UIImage *updated = LWRRenderImage(LWRDecode(CurrentPath),CurrentPath);
                if (updated) CurrentImage=updated;
            }
        }
        if (!Enabled || !slotKey) {
            CurrentImage = nil; CurrentPath = nil; LastSlotKey = nil; RetryAfter = 0;
            LWRClearPrepared();
            LWRDetach();
        } else if ((!LastSlotKey || [slotKey compare:LastSlotKey] == NSOrderedDescending || !CurrentImage) && now >= RetryAfter) {
            UIImage *image = nil;
            NSString *path = nil;
            if ([PreparedSlotKey isEqualToString:slotKey] && PreparedImage &&
                [NSFileManager.defaultManager fileExistsAtPath:PreparedPath]) {
                image = PreparedImage;
                path = PreparedPath;
            } else {
                image = LWRSelectImage(minute, &path);
            }
            LWRClearPrepared();
            if (image) {
                CurrentImage = image;
                CurrentPath = path;
                LastSlotKey = slotKey;
                changedSlot = YES;
                RetryAfter = 0;
            } else {
                // Do not hammer the image decoder if the photo folder is empty or corrupt.
                RetryAfter = now + 30;
            }
        }
        LWRPresent();
        if (PendingPresentationCommit) dispatch_async(dispatch_get_main_queue(), ^{ LWRCommitPendingPresentation(); });
        if (!changedSlot) LWRPrefetchNext();
    } @finally {
        Updating = NO;
    }
    LWRSchedule(changedSlot);
}

static void LWRSchedule(BOOL changedSlot) {
    if (!Visible) { LWRStopTimer(); return; }
    // A dispatch timer is independent of UIKit's run-loop tracking modes.
    // Never request a device wake: AOD clock updates provide a second trigger.
    if (!RotationTimer) {
        RotationTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        if (!RotationTimer) return;
        dispatch_source_set_event_handler(RotationTimer, ^{ LWRRefresh(); LWRCommitPendingPresentation(); });
        dispatch_resume(RotationTimer);
    }
    NSDate *now=NSDate.date;
    NSDate *boundary=LWRNextBoundary(now);
    double until=boundary ? [boundary timeIntervalSinceDate:now] : -1.0;
    double retry=(RetryAfter>0) ? RetryAfter-NSProcessInfo.processInfo.systemUptime : -1.0;
    // A five-minute fallback catches manual Filza changes if no notification was sent.
    // Otherwise wake only for preloading, the actual boundary or an image retry.
    double delay=lwr_adaptive_refresh_delay(until, Enabled && CurrentImage && !PreparedSlotKey, changedSlot, retry);
    dispatch_source_set_timer(RotationTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay*NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER, delay>60 ? 1000*NSEC_PER_MSEC : 100*NSEC_PER_MSEC);
}
static BOOL LWRIsUILocked(void) {
    // Read-only query; fail closed on SDK/OS variations. Never lock or unlock.
    Class managerClass = NSClassFromString(@"SBLockScreenManager");
    SEL shared = NSSelectorFromString(@"sharedInstance");
    SEL locked = NSSelectorFromString(@"isUILocked");
    if (!managerClass || ![managerClass respondsToSelector:shared]) return NO;
    id manager = ((id(*)(id,SEL))objc_msgSend)(managerClass, shared);
    if (![manager respondsToSelector:locked]) return NO;
    Method method = class_getInstanceMethod([manager class], locked);
    if (!method || method_getNumberOfArguments(method)!=2) return NO;
    char ret[16] = {0}; method_getReturnType(method, ret, sizeof(ret));
    if (ret[0]!='B' && ret[0]!='c') return NO;
    return ((BOOL(*)(id,SEL))objc_msgSend)(manager, locked);
}
static void LWRClockPulse(UIView *clock) {
    UIViewController *controller = CoverController ?: LastCoverController;
    UIView *root = controller.viewIfLoaded;
    UIWindow *window = clock.window;
    if (!root || !window || root.window != window || ![clock isDescendantOfView:root] ||
        ![NSStringFromClass(window.class) isEqualToString:@"SBCoverSheetWindow"] || window.hidden) return;
    if (!Visible && !LWRIsUILocked()) return;
    long long minute = (long long)floor(NSDate.date.timeIntervalSince1970/60.0);
    if (ClockPulseQueued || (minute == LastClockMinute && Visible)) return;
    LastClockMinute = minute;
    ClockPulseQueued = YES;
    __weak UIView *weakClock = clock;
    // Run after the native clock updates its layout; do not alter clock content.
    dispatch_async(dispatch_get_main_queue(), ^{
        ClockPulseQueued = NO;
        UIView *view = weakClock;
        UIViewController *active = CoverController ?: LastCoverController;
        UIView *activeRoot = active.viewIfLoaded;
        if (!view || !activeRoot || !view.window || view.window.hidden ||
            activeRoot.window != view.window || ![view isDescendantOfView:activeRoot]) return;
        if (!Visible) {
            if (!LWRIsUILocked()) return;
            CoverController = active;
            ClockRecovered = YES;
            Visible = YES;
            LWRRefresh();
            return;
        }
        if (ClockRecovered && !LWRIsUILocked()) { LWRRefresh(); return; }
        int scheduledMinute=-1;
        NSString *key=Enabled ? LWRSlotKey(NSDate.date,&scheduledMinute) : nil;
        NSDate *boundary=LWRNextBoundary(NSDate.date);
        BOOL needsPreparation=Enabled && CurrentImage && !PreparedSlotKey && boundary && [boundary timeIntervalSinceNow]<=60.1;
        BOOL pendingRetry=Enabled && (!CurrentImage || (key && ![key isEqualToString:LastSlotKey])) &&
                         NSProcessInfo.processInfo.systemUptime>=RetryAfter;
        if (pendingRetry || needsPreparation || (Enabled && CurrentImage && ImageLayer.superview!=activeRoot)) LWRRefresh();
        else if (Enabled && CurrentImage) LWRPresent(); // keep foreground suppression intact
    });
}

// At the minute boundary, present the prepared image before native clock drawing.
// Do not use future clock dates for eligibility; the actual wall clock is authoritative.
static void LWRClockPreflight(UIView *clock) {
    if (![NSThread isMainThread] || Updating || Presenting || !Visible || !Enabled || !PreparedImage) return;
    UIView *root = CoverController.viewIfLoaded;
    if (!root || !clock.window || root.window != clock.window || ![clock isDescendantOfView:root]) return;
    int minute = -1;
    NSString *key = LWRSlotKey(NSDate.date, &minute);
    if (key && [key isEqualToString:PreparedSlotKey] && ![key isEqualToString:LastSlotKey]) LWRRefresh();
}

// Only hook clock classes found in the supplied device hierarchy.
%group LWRDateLayoutHooks
%hook SBFLockScreenDateView
- (void)layoutSubviews {
    LWRClockPreflight((UIView *)self);
    %orig;
    LWRClockPulse((UIView *)self);
}
%end
%end
%group LWRTimeLayoutHooks
%hook CSProminentTimeView
- (void)layoutSubviews {
    LWRClockPreflight((UIView *)self);
    %orig;
    LWRClockPulse((UIView *)self);
}
%end
%end
%group LWRDateSetterHooks
%hook SBFLockScreenDateView
- (void)setDate:(NSDate *)date {
    LWRClockPreflight((UIView *)self);
    %orig;
    LWRClockPulse((UIView *)self);
}
%end
%end
static void LWRInstallClockHooks(void) {
    static BOOL dateLayout = NO, timeLayout = NO, dateSetter = NO;
    Class dateClass = NSClassFromString(@"SBFLockScreenDateView");
    if (dateClass && !dateLayout) {
        dateLayout=YES;
        %init(LWRDateLayoutHooks);
    }
    if (NSClassFromString(@"CSProminentTimeView") && !timeLayout) {
        timeLayout=YES;
        %init(LWRTimeLayoutHooks);
    }
    if (dateClass && !dateSetter) {
        Method m = class_getInstanceMethod(dateClass, NSSelectorFromString(@"setDate:"));
        if (m && method_getNumberOfArguments(m)==3) {
            char ret[16]={0}, arg[16]={0};
            method_getReturnType(m,ret,sizeof(ret)); method_getArgumentType(m,2,arg,sizeof(arg));
            if (ret[0]=='v' && arg[0]=='@') {
                dateSetter=YES;
                %init(LWRDateSetterHooks);
            }
        }
    }
}

// Events from the settings bundle replace the old five-second polling loop.
static void LWRSettingsChanged(CFNotificationCenterRef center, void *observer, CFNotificationName name,
                               const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        LWRClearPrepared();
        RetryAfter=0;
        if (CurrentPath && ![NSFileManager.defaultManager fileExistsAtPath:CurrentPath]) {
            CurrentPath=nil; CurrentImage=nil; LastSlotKey=nil;
        }
        if (Visible) LWRRefresh();
    });
}
// On display transitions, replace only our existing layers before the native
// animation. The refresh after the transition reconciles the current time slot.
static void LWRBacklightWillChange(NSInteger state) {
    BacklightTarget=state;
    BacklightTargetUntil=NSProcessInfo.processInfo.systemUptime+2.0;
    if (!Visible || !Enabled || !CurrentImage || ShowAODWallpaper) return;
    UIImage *image=LWRPresentationImage();
    LWRSetImageImmediately(ImageLayer,image);
    LWRSetImageImmediately(TransitionImageLayer,image);
}
static void LWRBacklightDidChange(void) {
    if (!Visible || !Enabled || ShowAODWallpaper) return;
    if (!LWRShouldBlackAOD()) LWRRefresh();
    else LWRPresent();
    LWRCommitPendingPresentation();
}
%group LWRBacklightHooks
%hook SBBacklightController
- (void)_notifyObserversWillTransitionToBacklightState:(NSInteger)state source:(NSInteger)source {
    BOOL main=[NSThread isMainThread];
    if (main) LWRBacklightWillChange(state);
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!main) LWRBacklightWillChange(state);
        LWRBacklightDidChange();
    });
}
%end
%end
static void LWRInstallBacklightHooks(void) {
    static BOOL installed=NO;
    if (installed) return;
    Class cls=NSClassFromString(@"SBBacklightController");
    Method m=class_getInstanceMethod(cls,NSSelectorFromString(@"_notifyObserversWillTransitionToBacklightState:source:"));
    if (!m || method_getNumberOfArguments(m)!=4) return;
    char ret[16]={0}, a[16]={0}, b[16]={0};
    method_getReturnType(m,ret,sizeof(ret));
    method_getArgumentType(m,2,a,sizeof(a));
    method_getArgumentType(m,3,b,sizeof(b));
    if (ret[0]!='v' || (a[0]!='q' && a[0]!='Q') || (b[0]!='q' && b[0]!='Q')) return;
    installed=YES;
    %init(LWRBacklightHooks);
}
static void LWRDisplayNotification(CFNotificationCenterRef center, void *observer, CFNotificationName name,
                                   const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        LWRBacklightDidChange();
    });
}

static void LWRClockChanged(void) {
    if (!Visible) return;
    int minute=-1;
    NSString *key=Enabled ? LWRSlotKey(NSDate.date,&minute) : nil;
    if (key && LastSlotKey && [key compare:LastSlotKey]==NSOrderedAscending) LastSlotKey=nil;
    LWRClearPrepared();
    if (Visible) LWRRefresh();
}

// Install lazily when PosterBoard is actually loaded: avoid a global UIView hook.
%group LWRReplicaHooks
%hook PBUIPosterFloatingLayerReplica
- (void)setAlpha:(CGFloat)alpha {
    UIView *view = (UIView *)self;
    if (!LWRReplicaIsScoped(view)) { %orig; return; }
    LWRProtectReplica(view);
    [SuppressedWallpaperViews setObject:@(alpha) forKey:view];
    ReplicaGuard = YES;
    @try { %orig(0.0); } @finally { ReplicaGuard = NO; }
}
- (void)setHidden:(BOOL)hidden {
    UIView *view = (UIView *)self;
    if (!LWRReplicaIsScoped(view)) { %orig; return; }
    LWRProtectReplica(view);
    [SuppressedFloatingLayers setObject:@(hidden) forKey:view];
    ReplicaGuard = YES;
    @try { %orig(YES); } @finally { ReplicaGuard = NO; }
}
- (void)layoutSubviews {
    %orig;
    LWRProtectReplica((UIView *)self);
}
- (void)didMoveToWindow {
    %orig;
    UIView *view = (UIView *)self;
    if (LWRReplicaIsScoped(view)) LWRProtectReplica(view);
    else LWRRestoreReplicaOutsideCover(view);
}
- (void)didMoveToSuperview {
    %orig;
    UIView *view = (UIView *)self;
    if (LWRReplicaIsScoped(view)) LWRProtectReplica(view);
    else LWRRestoreReplicaOutsideCover(view);
}
%end
%end

static void LWRInstallReplicaHooks(void) {
    static BOOL installed = NO;
    if (installed || !NSClassFromString(@"PBUIPosterFloatingLayerReplica")) return;
    installed = YES;
    %init(LWRReplicaHooks);
}

%hook CSCoverSheetViewController
- (void)viewWillAppear:(BOOL)animated {
    CoverController = (UIViewController *)self;
    LastCoverController = CoverController;
    LWRInstallClockHooks();
    LWRInstallBacklightHooks();
    ClockRecovered = NO;
    Visible = YES;
    LWRRefresh();
    %orig;
    LWRPresent();
}
- (void)viewWillLayoutSubviews {
    if (Visible && CoverController == (UIViewController *)self && !Updating) LWRPresent();
    %orig;
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    CoverController = (UIViewController *)self;
    LastCoverController = CoverController;
    LWRInstallClockHooks();
    ClockRecovered = NO;
    Visible = YES;
    LWRRefresh();
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (CoverController == (UIViewController *)self) {
        Visible = NO;
        ClockRecovered = NO;
        LWRStopTimer();
        LastClockMinute = -1;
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
        LWRInstallReplicaHooks();
        LWRInstallClockHooks();
        LWRInstallBacklightHooks();
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, LWRDisplayNotification,
            CFSTR("com.apple.springboard.hasBlankedScreen"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, LWRDisplayNotification,
            CFSTR("com.apple.springboard.hasUnblankedScreen"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, LWRSettingsChanged,
            CFSTR("com.lockwall.rotation.settings-changed"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationSignificantTimeChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){ LWRClockChanged(); }];
        [NSNotificationCenter.defaultCenter addObserverForName:NSSystemTimeZoneDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){ LWRClockChanged(); }];
    }
}
