#import <UIKit/UIKit.h>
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
@interface LWRIntervalController : UIViewController <UIPickerViewDataSource, UIPickerViewDelegate>
@property (nonatomic,strong) UIPickerView *wheel;
@property (nonatomic,strong) UILabel *summary;
@end
@implementation LWRIntervalController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"자동 변경 간격";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"저장" style:UIBarButtonItemStyleDone target:self action:@selector(saveInterval)];
    UILabel *heading = [[UILabel alloc] init];
    heading.text = @"변경 간격";
    heading.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    self.wheel = [[UIPickerView alloc] init];
    self.wheel.dataSource = self;
    self.wheel.delegate = self;
    [self.wheel.heightAnchor constraintEqualToConstant:216].active = YES;
    self.summary = [[UILabel alloc] init];
    self.summary.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.summary.numberOfLines = 0;
    self.summary.textAlignment = NSTextAlignmentCenter;
    UILabel *hint = [[UILabel alloc] init];
    hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.numberOfLines = 0;
    hint.text = @"1분부터 24시간까지 설정할 수 있습니다. 저장하면 새 간격을 적용합니다. 시간 예약에는 영향을 주지 않습니다.";
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[heading,self.wheel,self.summary,hint]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:20],
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20]
    ]];
    NSInteger current = LWRReadAutoInterval();
    [self.wheel selectRow:current/60 inComponent:0 animated:NO];
    [self.wheel selectRow:current%60 inComponent:1 animated:NO];
    [self updateSummary];
}
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)pickerView { return 2; }
- (NSInteger)pickerView:(UIPickerView *)pickerView numberOfRowsInComponent:(NSInteger)component { return component==0 ? 25 : 60; }
- (NSString *)pickerView:(UIPickerView *)pickerView titleForRow:(NSInteger)row forComponent:(NSInteger)component {
    return [NSString stringWithFormat:@"%02ld %@",(long)row,component==0?@"시간":@"분"];
}
- (NSInteger)selectedInterval {
    NSInteger hour = [self.wheel selectedRowInComponent:0];
    NSInteger minute = [self.wheel selectedRowInComponent:1];
    return hour<0 || minute<0 ? 0 : hour*60+minute;
}
- (void)updateSummary {
    NSInteger interval=[self selectedInterval];
    BOOL valid=interval>=1 && interval<=1440;
    self.navigationItem.rightBarButtonItem.enabled=valid;
    self.summary.text=valid ? [NSString stringWithFormat:@"매 %ld분마다 변경",(long)interval] : @"1분 이상, 24시간 이하로 지정해 주세요.";
    self.summary.textColor=valid ? UIColor.labelColor : UIColor.systemRedColor;
}
- (void)pickerView:(UIPickerView *)pickerView didSelectRow:(NSInteger)row inComponent:(NSInteger)component {
    if (component==0 && row==24) [pickerView selectRow:0 inComponent:1 animated:NO];
    [self updateSummary];
}
- (void)showSaveError {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"저장 실패" message:@"변경 간격을 저장할 수 없습니다. 다시 시도해 주세요." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"확인" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)saveInterval {
    NSInteger interval=[self selectedInterval];
    if (interval<1 || interval>1440) return;
    NSFileManager *fm=NSFileManager.defaultManager;
    NSDictionary *previous=[NSDictionary dictionaryWithContentsOfFile:Path];
    if (!previous && [fm fileExistsAtPath:Path]) { [self showSaveError]; return; }
    NSMutableDictionary *config=[@{@"Enabled":@YES,@"ScheduleTimes":@"08:00,20:00",@"Mode":@"random"} mutableCopy];
    if (previous) [config addEntriesFromDictionary:previous];
    config[@"AutoIntervalMinutes"]=@(interval);
    config[@"AutoAnchor"]=@(NSDate.date.timeIntervalSince1970);
    if (![fm createDirectoryAtPath:PhotoPath withIntermediateDirectories:YES attributes:nil error:NULL] ||
        ![config writeToFile:Path atomically:YES] || LWRReadAutoInterval()!=interval) { [self showSaveError]; return; }
    [self.navigationController popViewControllerAnimated:YES];
}
@end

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
    }
    [self reloadSpecifier:specifier];
}
- (void)openAutoInterval {
    LWRIntervalController *controller = [[LWRIntervalController alloc] init];
    [self.navigationController pushViewController:controller animated:YES];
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
