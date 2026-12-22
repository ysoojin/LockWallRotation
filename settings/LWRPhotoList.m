#import <CoreFoundation/CoreFoundation.h>
#import "LWRPhotoList.h"
#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>

static NSString *const LWRPhotoFolder = @"/var/mobile/Media/LockWallRotation/Photos";
static NSString *const LWRConfigPath = @"/var/mobile/Media/LockWallRotation/config.plist";
static NSString *LWRPhotoPath(NSString *name) {
    if (![name isKindOfClass:NSString.class] || !name.length || ![name.lastPathComponent isEqualToString:name] || [name hasPrefix:@"."]) return nil;
    return [LWRPhotoFolder stringByAppendingPathComponent:name];
}
NSArray<NSString *> *LWRPhotoNames(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *names = [fm contentsOfDirectoryAtPath:LWRPhotoFolder error:NULL];
    NSSet *ext = [NSSet setWithArray:@[@"jpg",@"jpeg",@"png",@"heif",@"heic"]];
    NSMutableArray *files = [NSMutableArray array];
    for (NSString *name in [names sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        NSString *path = LWRPhotoPath(name);
        if (!path || ![ext containsObject:name.pathExtension.lowercaseString]) continue;
        if ([[fm attributesOfItemAtPath:path error:NULL][NSFileType] isEqual:NSFileTypeRegular]) [files addObject:name];
    }
    return files;
}
static UIImage *LWRImageAtURL(NSURL *url, CGFloat maxPixel) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return nil;
    NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@(maxPixel),
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES};
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) return nil;
    UIImage *result = [UIImage imageWithCGImage:image];
    CGImageRelease(image);
    return result;
}
UIImage *LWRPhotoThumbnail(NSString *name, CGFloat maxPixel) {
    NSString *path = LWRPhotoPath(name);
    return path ? LWRImageAtURL([NSURL fileURLWithPath:path], maxPixel) : nil;
}
static void LWRPhotoAlert(UIViewController *vc, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"사진 관리" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"확인" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:alert animated:YES completion:nil];
}
// Compare exact stored bytes (the import pipeline normalizes new photos to JPEG).
// Do not merge visually similar or edited pictures.
static NSString *LWRFindIdenticalPhoto(NSData *data) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *name in LWRPhotoNames()) {
        NSString *path = LWRPhotoPath(name);
        NSNumber *size = [fm attributesOfItemAtPath:path error:NULL][NSFileSize];
        if (!size || size.unsignedLongLongValue != data.length) continue;
        NSData *existing = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
        if (existing && [data isEqualToData:existing]) return name;
    }
    return nil;
}
static void LWRConsolidateIdenticalPhotos(void) {
    // Only app-owned copies are touched; keep the earliest registered file.
    @synchronized (LWRPhotoFolder) {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSMutableDictionary<NSNumber *, NSMutableArray<NSString *> *> *bySize = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, NSString *> *duplicates = [NSMutableDictionary dictionary];
        for (NSString *name in LWRPhotoNames()) {
            NSString *path = LWRPhotoPath(name);
            NSNumber *size = [fm attributesOfItemAtPath:path error:NULL][NSFileSize];
            if (!size) continue;
            NSMutableArray<NSString *> *sameSize = bySize[size];
            if (!sameSize) { sameSize=[NSMutableArray array]; bySize[size]=sameSize; }
            if (sameSize.count) {
                NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
                for (NSString *other in sameSize) {
                    NSData *first = [NSData dataWithContentsOfFile:LWRPhotoPath(other) options:NSDataReadingMappedIfSafe error:NULL];
                    if (data && first && [data isEqualToData:first]) { duplicates[name]=other; break; }
                }
            }
            if (!duplicates[name]) [sameSize addObject:name];
        }
        if (!duplicates.count) return;
        // Remap all time reservations before removing a redundant copy.
        NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:LWRConfigPath];
        if (!old && [fm fileExistsAtPath:LWRConfigPath]) return;
        id rawMapping = old[@"SlotPhotos"];
        if (rawMapping && ![rawMapping isKindOfClass:NSDictionary.class]) return;
        NSMutableDictionary *mapping = [rawMapping mutableCopy] ?: [NSMutableDictionary dictionary];
        BOOL changed = NO;
        for (NSString *key in mapping.allKeys) {
            id original = mapping[key];
            NSString *canonical = [original isKindOfClass:NSString.class] ? duplicates[original] : nil;
            if (canonical) { mapping[key]=canonical; changed=YES; }
        }
        if (changed) {
            NSMutableDictionary *config = [old mutableCopy];
            config[@"SlotPhotos"] = mapping;
            if (![config writeToFile:LWRConfigPath atomically:YES]) return;
        }
        for (NSString *name in duplicates) [fm removeItemAtPath:LWRPhotoPath(name) error:NULL];
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("com.lockwall.rotation.settings-changed"), NULL, NULL, YES);
    }
}
NSString *LWRImportPhotoURL(NSURL *url) {
    if (!url) return nil;
    UIImage *image = LWRImageAtURL(url, 3000);
    if (!image) return nil;
    NSData *data = UIImageJPEGRepresentation(image, 0.94);
    if (!data.length) return nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm createDirectoryAtPath:LWRPhotoFolder withIntermediateDirectories:YES attributes:nil error:NULL]) return nil;
    // Multi-select PHPicker callbacks may arrive concurrently; serialize the
    // check-and-write so two callbacks cannot register the same photo twice.
    @synchronized (LWRPhotoFolder) {
        NSString *existing = LWRFindIdenticalPhoto(data);
        if (existing) return existing;
        NSString *name = [NSString stringWithFormat:@"%013lld-%@.jpg", (long long)(NSDate.date.timeIntervalSince1970*1000), NSUUID.UUID.UUIDString];
        BOOL ok=[data writeToFile:LWRPhotoPath(name) options:NSDataWritingAtomic error:NULL];
        if (ok) CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("com.lockwall.rotation.settings-changed"), NULL, NULL, YES);
        return ok ? name : nil;
    }
}
@interface LWRPhotoListController () <PHPickerViewControllerDelegate>
@property (nonatomic, copy) NSArray<NSString *> *files;
@property (nonatomic) BOOL importing;
@end
@implementation LWRPhotoListController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.onChoose ? @"배경화면 선택" : @"배경화면 관리";
    if (!self.onChoose) LWRConsolidateIdenticalPhotos();
    self.files = LWRPhotoNames();
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? self.files.count : (self.onChoose ? 2 : 1);
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"등록된 배경화면" : nil;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return self.files.count ? (self.onChoose ? @"사진을 탭하여 해당 시각에 사용할 배경화면을 선택하세요." : @"왼쪽으로 밀어 트윅에 저장된 사진 사본을 삭제할 수 있습니다.") : @"사진 보관함에서 배경화면을 추가하세요.";
    return self.onChoose ? @"자동을 선택하면 랜덤 또는 순차 설정에 따라 변경됩니다." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (indexPath.section == 1) {
        cell.textLabel.text = indexPath.row == 0 ? @"사진 보관함에서 추가" : @"자동 선택 (랜덤 / 순차)";
        cell.textLabel.textColor = UIColor.systemBlueColor;
        cell.imageView.image = [UIImage systemImageNamed:indexPath.row==0?@"photo.on.rectangle.angled":@"shuffle"];
        return cell;
    }
    NSString *name = self.files[indexPath.row];
    cell.textLabel.text = [NSString stringWithFormat:@"배경화면 %ld", (long)indexPath.row+1];
    cell.imageView.image = LWRPhotoThumbnail(name, 160) ?: [UIImage systemImageNamed:@"photo"];
    cell.imageView.contentMode = UIViewContentModeScaleAspectFit;
    if (self.onChoose) cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 0 ? 76 : 50;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.importing) return;
    if (indexPath.section == 0) {
        if (self.onChoose) { self.onChoose(self.files[indexPath.row]); [self.navigationController popViewControllerAnimated:YES]; }
        return;
    }
    if (indexPath.row == 1 && self.onChoose) { self.onChoose(nil); [self.navigationController popViewControllerAnimated:YES]; return; }
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
    config.filter = PHPickerFilter.imagesFilter;
    config.selectionLimit = self.onChoose ? 1 : 20;
    config.preferredAssetRepresentationMode = PHPickerConfigurationAssetRepresentationModeCurrent;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!results.count) return;
    self.importing = YES;
    self.navigationItem.hidesBackButton = YES;
    self.title = @"사진 가져오는 중…";
    dispatch_group_t group = dispatch_group_create();
    NSMutableArray<NSString *> *imported = [NSMutableArray array];
    for (PHPickerResult *result in results) {
        dispatch_group_enter(group);
        [result.itemProvider loadFileRepresentationForTypeIdentifier:@"public.image" completionHandler:^(NSURL *url, NSError *error) {
            @autoreleasepool {
                NSString *name = error ? nil : LWRImportPhotoURL(url);
                if (name) @synchronized(imported) { [imported addObject:name]; }
            }
            dispatch_group_leave(group);
        }];
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        self.importing = NO;
        self.navigationItem.hidesBackButton = NO;
        self.title = self.onChoose ? @"배경화면 선택" : @"배경화면 관리";
        self.files = LWRPhotoNames();
        [self.tableView reloadData];
        if (self.onChoose && imported.count) {
            self.onChoose(imported.firstObject);
            [self.navigationController popViewControllerAnimated:YES];
        } else if (imported.count < results.count) {
            LWRPhotoAlert(self, [NSString stringWithFormat:@"%lu/%lu장 가져옴. 읽을 수 없는 사진은 다른 이미지를 선택해 주세요.", (unsigned long)imported.count, (unsigned long)results.count]);
        }
    });
}
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return !self.onChoose && !self.importing && indexPath.section == 0;
}
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style!=UITableViewCellEditingStyleDelete || self.onChoose || self.importing || indexPath.section!=0) return;
    NSString *name = self.files[indexPath.row];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"배경화면 삭제" message:@"트윅의 사진 폴더에서 이 파일을 제거합니다. 사진 앱의 원본은 삭제하지 않습니다. 지정된 시각은 자동 선택으로 돌아갑니다." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"취소" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"삭제" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        NSString *path = LWRPhotoPath(name);
        if (!path || ![NSFileManager.defaultManager removeItemAtPath:path error:NULL]) { LWRPhotoAlert(self,@"파일을 삭제하지 못했습니다."); return; }
        NSMutableDictionary *config = [[NSDictionary dictionaryWithContentsOfFile:LWRConfigPath] mutableCopy];
        if ([config[@"SlotPhotos"] isKindOfClass:NSDictionary.class]) {
            NSMutableDictionary *mapping = [config[@"SlotPhotos"] mutableCopy];
            for (NSString *key in [mapping allKeysForObject:name]) [mapping removeObjectForKey:key];
            config[@"SlotPhotos"] = mapping;
            [config writeToFile:LWRConfigPath atomically:YES];
        }
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("com.lockwall.rotation.settings-changed"), NULL, NULL, YES);
        self.files = LWRPhotoNames();
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
