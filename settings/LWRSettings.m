#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import "LWRTimeList.h"
#import "LWRPhotoList.h"

static NSString *const Path = @"/var/mobile/Media/LockWallRotation/config.plist";
static NSString *const PhotoPath = @"/var/mobile/Media/LockWallRotation/Photos";

@interface LWRSettingsController : PSListController
@end
@implementation LWRSettingsController
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}
- (id)readSetting:(PSSpecifier *)specifier {
    NSDictionary *settings = [NSDictionary dictionaryWithContentsOfFile:Path];
    NSString *key = [specifier propertyForKey:@"key"];
    return settings[key] ?: [specifier propertyForKey:@"default"];
}
- (void)writeSetting:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key || !value) return;
    NSMutableDictionary *settings = [@{@"Enabled":@YES, @"ScheduleTimes":@"08:00,20:00", @"Mode":@"random"} mutableCopy];
    NSDictionary *previous = [NSDictionary dictionaryWithContentsOfFile:Path];
    if (previous) [settings addEntriesFromDictionary:previous];
    [settings removeObjectForKey:@"IntervalSeconds"];
    settings[key] = value;
    [NSFileManager.defaultManager createDirectoryAtPath:PhotoPath withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![settings writeToFile:Path atomically:YES]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"저장 실패" message:@"설정 파일을 기록할 수 없습니다." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"확인" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
    [self reloadSpecifier:specifier];
}
- (void)openSchedule {
    LWRTimeListController *controller = [[LWRTimeListController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    [self.navigationController pushViewController:controller animated:YES];
}
- (void)openPhotos {
    LWRPhotoListController *photos = [[LWRPhotoListController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    [self.navigationController pushViewController:photos animated:YES];
}
- (void)copyFolder {
    UIPasteboard.generalPasteboard.string = PhotoPath;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"사진 폴더" message:@"경로를 복사했습니다. Filza에서 열어 JPG, PNG 또는 HEIC 사진을 넣으세요." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"확인" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
