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
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
        [self updateAutoIntervalLabel];
    }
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
    id oldValue = settings[key];
    settings[key] = value;
    if (([key isEqualToString:@"RotationKind"] && [value isEqual:@"interval"] && ![oldValue isEqual:value]) ||
        ([key isEqualToString:@"AutoIntervalMinutes"] && ![oldValue isEqual:value]) ||
        ([key isEqualToString:@"Enabled"] && [value boolValue] && ![oldValue boolValue] &&
         [settings[@"RotationKind"] isEqual:@"interval"])) {
        settings[@"AutoAnchor"] = @(NSDate.date.timeIntervalSince1970);
    }
    [NSFileManager.defaultManager createDirectoryAtPath:PhotoPath withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![settings writeToFile:Path atomically:YES]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"저장 실패" message:@"설정 파일을 기록할 수 없습니다." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"확인" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
    if ([key isEqualToString:@"AutoIntervalMinutes"]) [self updateAutoIntervalLabel];
    [self reloadSpecifier:specifier];
}
- (PSSpecifier *)autoIntervalSpecifier {
    for (PSSpecifier *item in _specifiers) {
        if ([[item propertyForKey:@"key"] isEqual:@"AutoIntervalMinutes"]) return item;
    }
    return nil;
}
- (void)updateAutoIntervalLabel {
    PSSpecifier *item = [self autoIntervalSpecifier];
    if (!item) return;
    NSInteger interval = [[self readSetting:item] integerValue];
    if (interval<1 || interval>1440) interval=5;
    [item setProperty:[NSString stringWithFormat:@"변경 간격: %ld분", (long)interval] forKey:@"label"];
}
- (void)setAutoInterval {
    PSSpecifier *item = [self autoIntervalSpecifier];
    NSInteger current = [[self readSetting:item] integerValue];
    if (current<1 || current>1440) current=5;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"자동 변경 간격" message:@"1~1440분 사이의 시간을 입력하세요. 저장하면 새 간격이 시작됩니다." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.keyboardType = UIKeyboardTypeNumberPad;
        field.text = [NSString stringWithFormat:@"%ld", (long)current];
        field.placeholder = @"분";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"취소" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"저장" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSString *value = weakAlert.textFields.firstObject.text ?: @"";
        NSScanner *scanner = [NSScanner scannerWithString:value];
        NSInteger interval = 0;
        if (![scanner scanInteger:&interval] || !scanner.isAtEnd || interval<1 || interval>1440) {
            UIAlertController *error = [UIAlertController alertControllerWithTitle:@"확인" message:@"1~1440 사이의 정수를 입력해 주세요." preferredStyle:UIAlertControllerStyleAlert];
            [error addAction:[UIAlertAction actionWithTitle:@"닫기" style:UIAlertActionStyleCancel handler:nil]];
            dispatch_async(dispatch_get_main_queue(), ^{ [self presentViewController:error animated:YES completion:nil]; });
            return;
        }
        [self writeSetting:@(interval) specifier:item];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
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
