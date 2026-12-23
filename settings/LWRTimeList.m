#import <CoreFoundation/CoreFoundation.h>
#import "LWRTimeList.h"
#import "LWRPhotoList.h"
#import <PhotosUI/PhotosUI.h>
#import "../Schedule.h"

static NSString *const ConfigPath = @"/var/mobile/Media/LockWallRotation/config.plist";
static NSString *const PhotoPath = @"/var/mobile/Media/LockWallRotation/Photos";

static NSString *LWRTimeLabel(NSInteger time) {
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(time/60), (long)(time%60)];
}
static NSArray<NSNumber *> *LWRLoadTimes(void) {
    NSDictionary *config = [NSDictionary dictionaryWithContentsOfFile:ConfigPath];
    id raw = config[@"ScheduleTimes"] ?: @"08:00,20:00";
    int slots[LWR_DAY_MINUTES];
    int n = [raw isKindOfClass:NSString.class] ? lwr_parse_schedule([raw UTF8String], slots) : -1;
    NSMutableArray *items = [NSMutableArray array];
    for(int i=0; i<n; i++) [items addObject:@(slots[i])];
    return items;
}
static NSDictionary *LWRLoadEnds(NSArray<NSNumber *> *times, NSDictionary *config) {
    NSDictionary *configured = [config[@"SlotEnds"] isKindOfClass:NSDictionary.class] ? config[@"SlotEnds"] : @{};
    NSMutableDictionary *ends = [NSMutableDictionary dictionary];
    for (NSUInteger i=0;i<times.count;i++) {
        NSString *key = LWRTimeLabel(times[i].integerValue);
        id raw = configured[key];
        int end = [raw isKindOfClass:NSString.class] ? lwr_parse_minute([raw UTF8String]) : -1;
        ends[key] = @(end>=0 ? end : times[(i+1)%times.count].integerValue);
    }
    return ends;
}
static BOOL LWRSaveTimes(NSArray<NSNumber *> *times, NSDictionary *mapping, NSDictionary *ends) {
    NSMutableArray *strings = [NSMutableArray array];
    for (NSNumber *time in times) [strings addObject:LWRTimeLabel(time.integerValue)];
    NSMutableDictionary *config = [@{@"Enabled":@YES, @"Mode":@"random"} mutableCopy];
    NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:ConfigPath];
    if (old) [config addEntriesFromDictionary:old];
    config[@"ScheduleTimes"] = [strings componentsJoinedByString:@","];
    config[@"SlotPhotos"] = mapping ?: @{};
    NSMutableDictionary *encodedEnds = [NSMutableDictionary dictionary];
    for (NSString *key in ends) encodedEnds[key] = LWRTimeLabel([ends[key] integerValue]);
    config[@"SlotEnds"] = encodedEnds;
    [config removeObjectForKey:@"IntervalSeconds"];
    [NSFileManager.defaultManager createDirectoryAtPath:PhotoPath withIntermediateDirectories:YES attributes:nil error:NULL];
    BOOL ok=[config writeToFile:ConfigPath atomically:YES];
    if (ok) CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("com.lockwall.rotation.settings-changed"), NULL, NULL, YES);
    return ok;
}
static void LWRError(UIViewController *vc, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"확인" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"닫기" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:alert animated:YES completion:nil];
}

// Repeated periods create a continuous wheel in both directions.
static const NSInteger LWRWheelCopies = 101;
static NSInteger LWRWheelPeriod(NSInteger component) { return component == 0 ? 24 : 60; }
static NSInteger LWRWheelValue(NSInteger row, NSInteger component) {
    NSInteger period = LWRWheelPeriod(component);
    return ((row % period) + period) % period;
}
static NSInteger LWRWheelMiddleRow(NSInteger value, NSInteger component) {
    return (LWRWheelCopies/2)*LWRWheelPeriod(component)+LWRWheelValue(value, component);
}
static NSInteger LWRWheelMinute(UIPickerView *picker, NSInteger fallback) {
    NSInteger hour = [picker selectedRowInComponent:0], minute = [picker selectedRowInComponent:1];
    if (hour<0 || minute<0) return fallback;
    return LWRWheelValue(hour, 0)*60 + LWRWheelValue(minute, 1);
}

@interface LWRWheelController : UIViewController <UIPickerViewDataSource, UIPickerViewDelegate, PHPickerViewControllerDelegate>
@property (nonatomic) NSInteger initialTime;
@property (nonatomic) NSInteger initialEnd;
@property (nonatomic, strong) UIPickerView *wheel;
@property (nonatomic, strong) UIPickerView *endWheel;
@property (nonatomic, copy) NSString *photoName;
@property (nonatomic, strong) UILabel *photoStatus;
@property (nonatomic) BOOL importingPhoto;
@property (nonatomic, strong) UIImageView *preview;
@property (nonatomic, copy) NSString *(^onSave)(NSInteger, NSInteger, NSString *);
@end
@implementation LWRWheelController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"배경화면 예약";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"저장" style:UIBarButtonItemStyleDone target:self action:@selector(saveTime)];
    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-20],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-20],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40]
    ]];
    UILabel *photoHeading = [[UILabel alloc] init];
    photoHeading.text = @"배경화면";
    photoHeading.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    [stack addArrangedSubview:photoHeading];
    self.preview = [[UIImageView alloc] init];
    self.preview.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    self.preview.contentMode = UIViewContentModeScaleAspectFill;
    self.preview.clipsToBounds = YES;
    self.preview.layer.cornerRadius = 12;
    [self.preview.widthAnchor constraintEqualToConstant:88].active = YES;
    [self.preview.heightAnchor constraintEqualToConstant:144].active = YES;
    self.photoStatus = [[UILabel alloc] init];
    self.photoStatus.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.photoStatus.textColor = UIColor.secondaryLabelColor;
    self.photoStatus.numberOfLines = 2;
    UIStackView *actions = [[UIStackView alloc] init];
    actions.axis = UILayoutConstraintAxisVertical;
    actions.spacing = 4;
    [actions addArrangedSubview:self.photoStatus];
    NSArray *titles = @[@"사진 보관함에서 선택", @"등록된 배경화면 선택", @"크기·위치 조절", @"자동 선택 (랜덤 / 순차)"];
    NSArray *selectors = @[@"chooseLibraryPhoto", @"choosePhoto", @"editPhotoLayout", @"useAutomaticPhoto"];
    for (NSUInteger i=0;i<titles.count;i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:titles[i] forState:UIControlStateNormal];
        button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        button.titleLabel.adjustsFontSizeToFitWidth = YES;
        button.titleLabel.minimumScaleFactor = 0.75;
        [button.heightAnchor constraintGreaterThanOrEqualToConstant:40].active = YES;
        [button addTarget:self action:NSSelectorFromString(selectors[i]) forControlEvents:UIControlEventTouchUpInside];
        [actions addArrangedSubview:button];
    }
    UIStackView *photoRow = [[UIStackView alloc] initWithArrangedSubviews:@[self.preview,actions]];
    photoRow.axis = UILayoutConstraintAxisHorizontal;
    photoRow.spacing = 16;
    photoRow.alignment = UIStackViewAlignmentCenter;
    [stack addArrangedSubview:photoRow];
    UILabel *label = [[UILabel alloc] init];
    label.text = @"시작 시각 (24시간제)";
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    label.textColor = UIColor.labelColor;
    [stack addArrangedSubview:label];
    self.wheel = [[UIPickerView alloc] init];
    self.wheel.dataSource = self;
    self.wheel.delegate = self;
    [self.wheel.heightAnchor constraintEqualToConstant:170].active = YES;
    [stack addArrangedSubview:self.wheel];
    UILabel *endLabel = [[UILabel alloc] init];
    endLabel.text = @"종료 시각 (24시간제)";
    endLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    [stack addArrangedSubview:endLabel];
    self.endWheel = [[UIPickerView alloc] init];
    self.endWheel.dataSource = self;
    self.endWheel.delegate = self;
    [self.endWheel.heightAnchor constraintEqualToConstant:170].active = YES;
    [stack addArrangedSubview:self.endWheel];
    UILabel *hint = [[UILabel alloc] init];
    hint.text = @"종료 시각이 지나도 다음 예약까지 마지막 사진을 유지합니다. 종료 시각이 시작보다 빠르면 다음 날 종료합니다. 같은 시각은 24시간 예약입니다.";
    hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.numberOfLines = 0;
    [stack addArrangedSubview:hint];
    [self refreshPhoto];
    [self.wheel selectRow:LWRWheelMiddleRow(self.initialTime/60, 0) inComponent:0 animated:NO];
    [self.wheel selectRow:LWRWheelMiddleRow(self.initialTime%60, 1) inComponent:1 animated:NO];
    [self.endWheel selectRow:LWRWheelMiddleRow(self.initialEnd/60, 0) inComponent:0 animated:NO];
    [self.endWheel selectRow:LWRWheelMiddleRow(self.initialEnd%60, 1) inComponent:1 animated:NO];
}
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)pickerView { return 2; }
- (NSInteger)pickerView:(UIPickerView *)pickerView numberOfRowsInComponent:(NSInteger)component { return LWRWheelPeriod(component)*LWRWheelCopies; }
- (NSString *)pickerView:(UIPickerView *)pickerView titleForRow:(NSInteger)row forComponent:(NSInteger)component {
    return [NSString stringWithFormat:@"%02ld%@", (long)LWRWheelValue(row, component), component == 0 ? @"시" : @"분"];
}
- (void)pickerView:(UIPickerView *)pickerView didSelectRow:(NSInteger)row inComponent:(NSInteger)component {
    NSInteger period = LWRWheelPeriod(component);
    // Recenter without animation only near a physical edge. The selected label is unchanged.
    if (row < period*10 || row >= period*(LWRWheelCopies-10)) {
        [pickerView selectRow:LWRWheelMiddleRow(LWRWheelValue(row, component), component)
                  inComponent:component animated:NO];
    }
}
- (void)refreshPhoto {
    self.preview.image = LWRPhotoThumbnail(self.photoName, 600) ?: [UIImage systemImageNamed:@"photo"];
    self.photoStatus.text = self.photoName ? @"지정 사진" : @"현재: 자동 선택";
}
- (void)editPhotoLayout {
    if (self.importingPhoto) return;
    if (!self.photoName.length) { LWRError(self,@"먼저 배경화면을 선택하세요."); return; }
    [self.navigationController pushViewController:LWRPhotoEditor(self.photoName) animated:YES];
}
- (void)useAutomaticPhoto {
    if (self.importingPhoto) return;
    self.photoName = nil;
    [self refreshPhoto];
}
- (void)chooseLibraryPhoto {
    if (self.importingPhoto) return;
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
    config.filter = PHPickerFilter.imagesFilter;
    config.selectionLimit = 1;
    config.preferredAssetRepresentationMode = PHPickerConfigurationAssetRepresentationModeCurrent;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!results.count) return;
    self.importingPhoto = YES;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    self.navigationItem.hidesBackButton = YES;
    self.photoStatus.text = @"사진 가져오는 중…";
    [results.firstObject.itemProvider loadFileRepresentationForTypeIdentifier:@"public.image" completionHandler:^(NSURL *url, NSError *error) {
        @autoreleasepool {
            NSString *name = error ? nil : LWRImportPhotoURL(url);
            dispatch_async(dispatch_get_main_queue(), ^{
                self.importingPhoto = NO;
                self.navigationItem.rightBarButtonItem.enabled = YES;
                self.navigationItem.hidesBackButton = NO;
                if (name) self.photoName = name;
                [self refreshPhoto];
                if (!name) LWRError(self, @"사진을 가져오지 못했습니다. 다른 사진을 선택해 주세요.");
            });
        }
    }];
}
- (void)choosePhoto {
    if (self.importingPhoto) return;
    LWRPhotoListController *photos = [[LWRPhotoListController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    __weak typeof(self) weakSelf = self;
    photos.onChoose = ^(NSString *name) {
        weakSelf.photoName = name;
        [weakSelf refreshPhoto];
    };
    [self.navigationController pushViewController:photos animated:YES];
}
- (void)saveTime {
    if (self.importingPhoto) return;
    NSInteger time = LWRWheelMinute(self.wheel, self.initialTime);
    NSInteger end = LWRWheelMinute(self.endWheel, self.initialEnd);
    NSString *error = self.onSave ? self.onSave(time, end, self.photoName) : @"저장할 수 없습니다.";
    if (error) { LWRError(self,error); return; }
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@interface LWRTimeListController ()
@property (nonatomic, copy) NSArray<NSNumber *> *times;
@property (nonatomic, copy) NSDictionary *mapping;
@property (nonatomic, copy) NSDictionary *ends;
@end
@implementation LWRTimeListController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"배경화면 예약";
    self.times = LWRLoadTimes();
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.times = LWRLoadTimes();
    NSDictionary *config = [NSDictionary dictionaryWithContentsOfFile:ConfigPath];
    self.mapping = [config[@"SlotPhotos"] isKindOfClass:NSDictionary.class] ? config[@"SlotPhotos"] : @{};
    self.ends = LWRLoadEnds(self.times, config);
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? self.times.count : 1; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return section == 0 ? @"매일 반복" : nil; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0 ? @"시작·종료 구간별 배경화면입니다. 종료 후에도 다음 예약까지 마지막 사진을 유지합니다. 왼쪽으로 밀어 삭제하세요." : @"배경화면을 고르고 시작·종료 시각을 각각 다이얼로 지정하세요.";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (indexPath.section == 1) {
        cell.textLabel.text = @"＋ 배경화면 예약 추가";
        cell.textLabel.textColor = UIColor.systemBlueColor;
    } else {
        NSInteger i = indexPath.row;
        NSInteger current = self.times[i].integerValue;
        NSInteger next = [self.ends[LWRTimeLabel(current)] integerValue];
        cell.textLabel.text = [NSString stringWithFormat:@"%@ – %@%@", LWRTimeLabel(current), next<=current ? @"다음 날 " : @"", LWRTimeLabel(next)];
        NSString *name = self.mapping[LWRTimeLabel(current)];
        UIImage *image = LWRPhotoThumbnail(name, 160);
        cell.imageView.image = image ?: [UIImage systemImageNamed:@"shuffle"];
        cell.detailTextLabel.text = image ? @"지정 사진" : @"자동 선택";
        cell.imageView.contentMode = UIViewContentModeScaleAspectFit;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSNumber *old = indexPath.section==0 ? self.times[indexPath.row] : nil;
    LWRWheelController *wheel = [[LWRWheelController alloc] init];
    NSInteger initial = old ? old.integerValue : 0;
    if (!old) {
        for (NSInteger candidate=0;candidate<LWR_DAY_MINUTES;candidate++) {
            BOOL used = NO;
            for (NSNumber *start in self.times) if (lwr_range_contains((int)start.integerValue, [self.ends[LWRTimeLabel(start.integerValue)] intValue], (int)candidate)) { used=YES; break; }
            if (!used) { initial=candidate; break; }
        }
    }
    wheel.initialTime = initial;
    wheel.initialEnd = old ? [self.ends[LWRTimeLabel(old.integerValue)] integerValue] : (initial+60)%LWR_DAY_MINUTES;
    if (old) wheel.photoName = self.mapping[LWRTimeLabel(old.integerValue)];
    __weak typeof(self) weakSelf = self;
    wheel.onSave = ^NSString *(NSInteger time, NSInteger end, NSString *photo) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return @"저장할 수 없습니다.";
        NSMutableArray *updated = [strongSelf.times mutableCopy];
        if (old) [updated removeObject:old];
        if ([updated containsObject:@(time)]) return @"이미 등록된 시작 시각입니다.";
        NSMutableDictionary *ends = [strongSelf.ends mutableCopy];
        if (old) [ends removeObjectForKey:LWRTimeLabel(old.integerValue)];
        for (NSNumber *start in updated) {
            int otherEnd = [ends[LWRTimeLabel(start.integerValue)] intValue];
            if (lwr_ranges_overlap((int)time,(int)end,(int)start.integerValue,otherEnd))
                return @"다른 예약 시간과 겹칩니다. 시작 또는 종료 시각을 조정해 주세요.";
        }
        ends[LWRTimeLabel(time)] = @(end);
        [updated addObject:@(time)];
        [updated sortUsingSelector:@selector(compare:)];
        NSMutableDictionary *mapping = [strongSelf.mapping mutableCopy];
        if (old) [mapping removeObjectForKey:LWRTimeLabel(old.integerValue)];
        if (photo.length) mapping[LWRTimeLabel(time)] = photo;
        if (!LWRSaveTimes(updated, mapping, ends)) return @"설정을 저장할 수 없습니다.";
        strongSelf.ends = ends;
        strongSelf.mapping = mapping;
        strongSelf.times = updated;
        [strongSelf.tableView reloadData];
        return nil;
    };
    [self.navigationController pushViewController:wheel animated:YES];
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath { return indexPath.section==0 ? 76 : 50; }
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section==0 && self.times.count>0;
}
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style!=UITableViewCellEditingStyleDelete || indexPath.section!=0 || self.times.count==0) return;
    NSMutableArray *updated = [self.times mutableCopy];
    NSNumber *removed = updated[indexPath.row];
    [updated removeObjectAtIndex:indexPath.row];
    NSMutableDictionary *mapping = [self.mapping mutableCopy];
    [mapping removeObjectForKey:LWRTimeLabel(removed.integerValue)];
    NSMutableDictionary *ends = [self.ends mutableCopy];
    [ends removeObjectForKey:LWRTimeLabel(removed.integerValue)];
    if (!LWRSaveTimes(updated, mapping, ends)) { LWRError(self,@"설정을 저장할 수 없습니다."); return; }
    self.ends = ends;
    self.times = updated;
    self.mapping = mapping;
    [tableView reloadData];
}
@end
