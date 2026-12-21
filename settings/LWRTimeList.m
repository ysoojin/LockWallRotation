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
static BOOL LWRSaveTimes(NSArray<NSNumber *> *times, NSDictionary *mapping) {
    if (!times.count) return NO;
    NSMutableArray *strings = [NSMutableArray array];
    for (NSNumber *time in times) [strings addObject:LWRTimeLabel(time.integerValue)];
    NSMutableDictionary *config = [@{@"Enabled":@YES, @"Mode":@"random"} mutableCopy];
    NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:ConfigPath];
    if (old) [config addEntriesFromDictionary:old];
    config[@"ScheduleTimes"] = [strings componentsJoinedByString:@","];
    config[@"SlotPhotos"] = mapping ?: @{};
    [config removeObjectForKey:@"IntervalSeconds"];
    [NSFileManager.defaultManager createDirectoryAtPath:PhotoPath withIntermediateDirectories:YES attributes:nil error:NULL];
    return [config writeToFile:ConfigPath atomically:YES];
}
static void LWRError(UIViewController *vc, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"확인" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"닫기" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:alert animated:YES completion:nil];
}

@interface LWRWheelController : UIViewController <UIPickerViewDataSource, UIPickerViewDelegate, PHPickerViewControllerDelegate>
@property (nonatomic) NSInteger initialTime;
@property (nonatomic, strong) UIPickerView *wheel;
@property (nonatomic, copy) NSString *photoName;
@property (nonatomic, strong) UILabel *photoStatus;
@property (nonatomic) BOOL importingPhoto;
@property (nonatomic, strong) UIImageView *preview;
@property (nonatomic, copy) NSString *(^onSave)(NSInteger, NSString *);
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
    NSArray *titles = @[@"사진 보관함에서 선택", @"등록된 배경화면 선택", @"자동 선택 (랜덤 / 순차)"];
    NSArray *selectors = @[@"chooseLibraryPhoto", @"choosePhoto", @"useAutomaticPhoto"];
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
    label.text = @"변경 시각 (24시간제)";
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    label.textColor = UIColor.labelColor;
    [stack addArrangedSubview:label];
    self.wheel = [[UIPickerView alloc] init];
    self.wheel.dataSource = self;
    self.wheel.delegate = self;
    [self.wheel.heightAnchor constraintEqualToConstant:216].active = YES;
    [stack addArrangedSubview:self.wheel];
    [self refreshPhoto];
    [self.wheel selectRow:self.initialTime/60 inComponent:0 animated:NO];
    [self.wheel selectRow:self.initialTime%60 inComponent:1 animated:NO];
}
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)pickerView { return 2; }
- (NSInteger)pickerView:(UIPickerView *)pickerView numberOfRowsInComponent:(NSInteger)component { return component == 0 ? 24 : 60; }
- (NSString *)pickerView:(UIPickerView *)pickerView titleForRow:(NSInteger)row forComponent:(NSInteger)component {
    return [NSString stringWithFormat:@"%02ld%@", (long)row, component == 0 ? @"시" : @"분"];
}
- (void)refreshPhoto {
    self.preview.image = LWRPhotoThumbnail(self.photoName, 600) ?: [UIImage systemImageNamed:@"photo"];
    self.photoStatus.text = self.photoName ? @"지정 사진" : @"현재: 자동 선택";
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
    NSInteger time = [self.wheel selectedRowInComponent:0]*60 + [self.wheel selectedRowInComponent:1];
    NSString *error = self.onSave ? self.onSave(time, self.photoName) : @"저장할 수 없습니다.";
    if (error) { LWRError(self,error); return; }
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@interface LWRTimeListController ()
@property (nonatomic, copy) NSArray<NSNumber *> *times;
@property (nonatomic, copy) NSDictionary *mapping;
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
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? self.times.count : 1; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return section == 0 ? @"매일 반복" : nil; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0 ? @"각 시각부터 다음 시각까지 같은 사진을 표시합니다. 왼쪽으로 밀면 시각을 삭제할 수 있습니다." : @"원하는 시·분을 다이얼로 선택하여 추가하세요.";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (indexPath.section == 1) {
        cell.textLabel.text = @"＋ 배경화면 예약 추가";
        cell.textLabel.textColor = UIColor.systemBlueColor;
    } else {
        NSInteger i = indexPath.row;
        NSInteger current = self.times[i].integerValue;
        NSInteger next = self.times[(i+1)%self.times.count].integerValue;
        cell.textLabel.text = LWRTimeLabel(current);
        NSString *name = self.mapping[LWRTimeLabel(current)];
        UIImage *image = LWRPhotoThumbnail(name, 160);
        cell.imageView.image = image ?: [UIImage systemImageNamed:@"shuffle"];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"~ %@%@까지 · %@", i==self.times.count-1 ? @"다음 날 " : @"", LWRTimeLabel(next), image ? @"지정 사진" : @"자동"];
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
        while (initial < LWR_DAY_MINUTES-1 && [self.times containsObject:@(initial)]) initial++;
    }
    wheel.initialTime = initial;
    if (old) wheel.photoName = self.mapping[LWRTimeLabel(old.integerValue)];
    __weak typeof(self) weakSelf = self;
    wheel.onSave = ^NSString *(NSInteger time, NSString *photo) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return @"저장할 수 없습니다.";
        NSMutableArray *updated = [strongSelf.times mutableCopy];
        if (old) [updated removeObject:old];
        if ([updated containsObject:@(time)]) return @"이미 등록된 시각입니다.";
        [updated addObject:@(time)];
        [updated sortUsingSelector:@selector(compare:)];
        NSMutableDictionary *mapping = [strongSelf.mapping mutableCopy];
        if (old) [mapping removeObjectForKey:LWRTimeLabel(old.integerValue)];
        if (photo.length) mapping[LWRTimeLabel(time)] = photo;
        if (!LWRSaveTimes(updated, mapping)) return @"설정을 저장할 수 없습니다.";
        strongSelf.mapping = mapping;
        strongSelf.times = updated;
        [strongSelf.tableView reloadData];
        return nil;
    };
    [self.navigationController pushViewController:wheel animated:YES];
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath { return indexPath.section==0 ? 76 : 50; }
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section==0 && self.times.count>1;
}
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style!=UITableViewCellEditingStyleDelete || indexPath.section!=0 || self.times.count<=1) return;
    NSMutableArray *updated = [self.times mutableCopy];
    NSNumber *removed = updated[indexPath.row];
    [updated removeObjectAtIndex:indexPath.row];
    NSMutableDictionary *mapping = [self.mapping mutableCopy];
    [mapping removeObjectForKey:LWRTimeLabel(removed.integerValue)];
    if (!LWRSaveTimes(updated, mapping)) { LWRError(self,@"설정을 저장할 수 없습니다."); return; }
    self.times = updated;
    self.mapping = mapping;
    [tableView reloadData];
}
@end
