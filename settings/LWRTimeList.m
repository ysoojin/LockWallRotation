#import "LWRTimeList.h"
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
static BOOL LWRSaveTimes(NSArray<NSNumber *> *times) {
    if (!times.count) return NO;
    NSMutableArray *strings = [NSMutableArray array];
    for (NSNumber *time in times) [strings addObject:LWRTimeLabel(time.integerValue)];
    NSMutableDictionary *config = [@{@"Enabled":@YES, @"Mode":@"random"} mutableCopy];
    NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:ConfigPath];
    if (old) [config addEntriesFromDictionary:old];
    config[@"ScheduleTimes"] = [strings componentsJoinedByString:@","];
    [config removeObjectForKey:@"IntervalSeconds"];
    [NSFileManager.defaultManager createDirectoryAtPath:PhotoPath withIntermediateDirectories:YES attributes:nil error:NULL];
    return [config writeToFile:ConfigPath atomically:YES];
}
static void LWRError(UIViewController *vc, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"확인" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"닫기" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:alert animated:YES completion:nil];
}

@interface LWRWheelController : UIViewController <UIPickerViewDataSource, UIPickerViewDelegate>
@property (nonatomic) NSInteger initialTime;
@property (nonatomic, strong) UIPickerView *wheel;
@property (nonatomic, copy) NSString *(^onSave)(NSInteger);
@end
@implementation LWRWheelController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"변경 시각";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"저장" style:UIBarButtonItemStyleDone target:self action:@selector(saveTime)];
    UILabel *label = [[UILabel alloc] init];
    label.text = @"시(00~23) · 분(00~59)";
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    label.textColor = UIColor.labelColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:label];
    self.wheel = [[UIPickerView alloc] init];
    self.wheel.dataSource = self;
    self.wheel.delegate = self;
    self.wheel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.wheel];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:safe.topAnchor constant:28],
        [label.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [label.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [self.wheel.topAnchor constraintEqualToAnchor:label.bottomAnchor constant:16],
        [self.wheel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.wheel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.wheel.heightAnchor constraintEqualToConstant:216]
    ]];
    [self.wheel selectRow:self.initialTime/60 inComponent:0 animated:NO];
    [self.wheel selectRow:self.initialTime%60 inComponent:1 animated:NO];
}
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)pickerView { return 2; }
- (NSInteger)pickerView:(UIPickerView *)pickerView numberOfRowsInComponent:(NSInteger)component { return component == 0 ? 24 : 60; }
- (NSString *)pickerView:(UIPickerView *)pickerView titleForRow:(NSInteger)row forComponent:(NSInteger)component {
    return [NSString stringWithFormat:@"%02ld%@", (long)row, component == 0 ? @"시" : @"분"];
}
- (void)saveTime {
    NSInteger time = [self.wheel selectedRowInComponent:0]*60 + [self.wheel selectedRowInComponent:1];
    NSString *error = self.onSave ? self.onSave(time) : @"저장할 수 없습니다.";
    if (error) { LWRError(self,error); return; }
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@interface LWRTimeListController ()
@property (nonatomic, copy) NSArray<NSNumber *> *times;
@end
@implementation LWRTimeListController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"변경 시각 (24시간제)";
    self.times = LWRLoadTimes();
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
        cell.textLabel.text = @"＋ 변경 시각 추가";
        cell.textLabel.textColor = UIColor.systemBlueColor;
    } else {
        NSInteger i = indexPath.row;
        NSInteger current = self.times[i].integerValue;
        NSInteger next = self.times[(i+1)%self.times.count].integerValue;
        cell.textLabel.text = LWRTimeLabel(current);
        cell.detailTextLabel.text = [NSString stringWithFormat:@"~ %@%@까지", i==self.times.count-1 ? @"다음 날 " : @"", LWRTimeLabel(next)];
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
    __weak typeof(self) weakSelf = self;
    wheel.onSave = ^NSString *(NSInteger time) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return @"저장할 수 없습니다.";
        NSMutableArray *updated = [strongSelf.times mutableCopy];
        if (old) [updated removeObject:old];
        if ([updated containsObject:@(time)]) return @"이미 등록된 시각입니다.";
        [updated addObject:@(time)];
        [updated sortUsingSelector:@selector(compare:)];
        if (!LWRSaveTimes(updated)) return @"설정을 저장할 수 없습니다.";
        strongSelf.times = updated;
        [strongSelf.tableView reloadData];
        return nil;
    };
    [self.navigationController pushViewController:wheel animated:YES];
}
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section==0 && self.times.count>1;
}
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style!=UITableViewCellEditingStyleDelete || indexPath.section!=0 || self.times.count<=1) return;
    NSMutableArray *updated = [self.times mutableCopy];
    [updated removeObjectAtIndex:indexPath.row];
    if (!LWRSaveTimes(updated)) { LWRError(self,@"설정을 저장할 수 없습니다."); return; }
    self.times = updated;
    [tableView reloadData];
}
@end
