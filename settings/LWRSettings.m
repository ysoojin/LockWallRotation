#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import "LWRTimeList.h"
#import "LWRPhotoList.h"

static NSString *const Path = @"/var/mobile/Media/LockWallRotation/config.plist";
static NSString *const PhotoPath = @"/var/mobile/Media/LockWallRotation/Photos";

static NSInteger LWRReadAutoInterval(void) {
    id raw = [NSDictionary dictionaryWithContentsOfFile:Path][@"AutoIntervalMinutes"];
    NSInteger value = [raw respondsToSelector:@selector(integerValue)] ? [raw integerValue] : 5;
    return value>=1 && value<=1440 ? value : 5;
}
static BOOL LWRWriteAutoInterval(NSInteger interval) {
    if (interval<1 || interval>1440) return NO;
    NSFileManager *fm=NSFileManager.defaultManager;
    NSDictionary *previous=[NSDictionary dictionaryWithContentsOfFile:Path];
    if (!previous && [fm fileExistsAtPath:Path]) return NO;
    NSMutableDictionary *config=[@{@"Enabled":@YES,@"ScheduleTimes":@"08:00,20:00",@"Mode":@"random"} mutableCopy];
    if (previous) [config addEntriesFromDictionary:previous];
    NSNumber *anchor=@((long long)NSDate.date.timeIntervalSince1970);
    config[@"AutoIntervalMinutes"]=@(interval);
    config[@"AutoAnchor"]=anchor;
    if (![fm createDirectoryAtPath:PhotoPath withIntermediateDirectories:YES attributes:nil error:NULL] ||
        ![config writeToFile:Path atomically:YES]) return NO;
    NSDictionary *saved=[NSDictionary dictionaryWithContentsOfFile:Path];
    BOOL ok=[saved[@"AutoIntervalMinutes"] isEqual:@(interval)] && [saved[@"AutoAnchor"] isEqual:anchor];
    if (ok) CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("com.lockwall.rotation.settings-changed"), NULL, NULL, YES);
    return ok;
}

@interface LWRSettingsController : PSListController
@end
@implementation LWRSettingsController
- (PSSpecifier *)refreshIntervalTitle {
    for (PSSpecifier *item in _specifiers) {
        if ([item.identifier isEqualToString:@"LWRIntervalButton"] ||
            [[item propertyForKey:@"id"] isEqual:@"LWRIntervalButton"]) {
            NSString *title=[NSString stringWithFormat:@"변경 간격: %ld분",(long)LWRReadAutoInterval()];
            // PSButtonCell reads the specifier's name, not just its label property.
            item.name=title;
            [item setProperty:title forKey:@"label"];
            return item;
        }
    }
    return nil;
}
- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
        [self refreshIntervalTitle];
    }
    return _specifiers;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    PSSpecifier *item=[self refreshIntervalTitle];
    if (item) [self reloadSpecifier:item];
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
        ([key isEqualToString:@"Enabled"] && [value boolValue] && ![oldValue boolValue] &&
         [settings[@"RotationKind"] isEqual:@"interval"])) {
        settings[@"AutoAnchor"] = @(NSDate.date.timeIntervalSince1970);
    }
    [NSFileManager.defaultManager createDirectoryAtPath:PhotoPath withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![settings writeToFile:Path atomically:YES]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"저장 실패" message:@"설정 파일을 기록할 수 없습니다." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"확인" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    } else {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("com.lockwall.rotation.settings-changed"), NULL, NULL, YES);
    }
    [self reloadSpecifier:specifier];
}
- (void)showIntervalError:(NSString *)message {
    UIAlertController *error=[UIAlertController alertControllerWithTitle:@"확인" message:message preferredStyle:UIAlertControllerStyleAlert];
    [error addAction:[UIAlertAction actionWithTitle:@"닫기" style:UIAlertActionStyleCancel handler:nil]];
    // Allow the input alert's dismissal animation to finish first.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self presentViewController:error animated:YES completion:nil];
    });
}
- (void)openAutoInterval {
    NSInteger current=LWRReadAutoInterval();
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"자동 변경 간격"
        message:@"1~1440분 사이의 숫자를 입력하세요." preferredStyle:UIAlertControllerStyleAlert];
    __block UITextField *inputField=nil;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        inputField=field;
        field.keyboardType=UIKeyboardTypeNumberPad;
        field.text=[NSString stringWithFormat:@"%ld",(long)current];
        field.placeholder=@"분";
        field.clearButtonMode=UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"취소" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"저장" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        // Capture the text field itself, not a weak reference to a dismissing alert.
        NSString *value=[inputField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        NSCharacterSet *invalid=[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
        NSInteger interval=value.integerValue;
        if (!value.length || value.length>4 || [value rangeOfCharacterFromSet:invalid].location!=NSNotFound || interval<1 || interval>1440) {
            [self showIntervalError:@"1~1440 사이의 숫자를 입력해 주세요."];
            return;
        }
        if (!LWRWriteAutoInterval(interval)) {
            [self showIntervalError:@"변경 간격을 저장할 수 없습니다. 다시 시도해 주세요."];
            return;
        }
        PSSpecifier *item=[self refreshIntervalTitle];
        if (item) [self reloadSpecifier:item];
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
