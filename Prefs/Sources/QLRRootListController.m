// SPDX-License-Identifier: MIT
//
// The pane's front page, built in code rather than read from Root.plist so
// every row can say what it does: a switch row stores its value at once, and a
// value row names the option in use ("图标大小：标准") and pushes the page that
// lists the options. No row shows a number that only means something to the
// tweak, and none of them needs a slider the reader has to guess at.
#import <Preferences/PSListController.h>

#import "QLRAppPicker.h"
#import "QLRApps.h"
#import "QLRChoiceController.h"
#import "QLRChoices.h"
#import "QLRItemsOrderController.h"
#import "QLRSettings.h"
#import "QLRSliderValueCell.h"
#import "QLRTableController.h"

// The rows this page draws itself: the value rows, whose number is a field that
// opens the keyboard.
static NSString *const QLRRootRowKey = @"qlrRootKey";
static NSString *const QLRRootRowLow = @"qlrRootLow";
static NSString *const QLRRootRowHigh = @"qlrRootHigh";
static NSString *const QLRRootRowFallback = @"qlrRootFallback";
// The unit a row's number is shown with ("点").
static NSString *const QLRRootRowUnit = @"qlrRootUnit";

@interface QLRRootListController : QLRTableController
@end

@implementation QLRRootListController

- (NSArray *)specifiers {
    if (_specifiers == nil) {
        _specifiers = [self buildSpecifiers];
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"圆形快捷菜单";
    // The app pages are one tap away and building their list costs
    // LaunchServices a moment: start it here, off the main thread, so tapping
    //「环上的应用」 opens a page that is already prepared.
    QLRPreloadInstalledApps();
}

- (void)viewWillAppear:(BOOL)animated {
    QLRPreloadInstalledApps();
    [super viewWillAppear:animated];
}

#pragma mark - The rows

- (NSMutableArray *)buildSpecifiers {
    // The two app labels read the settings, so the cached copy is brought up to
    // date first.
    [[QLRSettings shared] reload];

    NSMutableArray *rows = [NSMutableArray array];

    PSSpecifier *menuGroup = [PSSpecifier groupSpecifierWithName:@"圆形菜单"];
    [menuGroup setProperty:@"从屏幕边缘朝里滑动展开菜单，滑到图标上松手就会打开它。改动立刻生效。"
                    forKey:@"footerText"];
    [rows addObject:menuGroup];
    [rows addObject:[self switchRow:@"启用圆形菜单" key:@"enabled" fallback:YES]];
    [rows addObject:[self switchRow:@"横屏时也能展开" key:@"landscapeEnabled" fallback:YES]];
    [rows addObject:[self switchRow:@"选到图标时轻微振动" key:@"hapticsEnabled" fallback:YES]];

    PSSpecifier *edgeGroup = [PSSpecifier groupSpecifierWithName:@"从哪条边划出来"];
    [edgeGroup setProperty:@"感应区是从这条边朝里的一条带子：宽度是离边多少点以内算起手，高度是这条带子沿边盖多长，上下位置决定它落在屏幕的哪一段。带子里的拖动归菜单，其余照常归应用。「触发边缘」选「左右都行」时两条边各有一条带子，从哪条边起手都行。「划出距离」是从起点往屏幕里拖多远才展开菜单：调大就要拖得更久，短促的误碰不会被当成展开。打开「显示感应区」就能在屏幕上看到这些带子。「感应灵敏度」是整套手势的手感倍数：100% 时上面这些数字原样生效，往上调带子更宽、起手靠里也认、划出距离也相应变短，轻一点就能出菜单，往下调则相反。"
                    forKey:@"footerText"];
    [rows addObject:edgeGroup];
    [rows addObject:[self switchRow:@"显示感应区" key:@"showTriggerZone" fallback:NO]];
    [rows addObject:[self choiceRowForKey:@"side" page:[QLRSideChoiceController class]]];
    [rows addObject:[self sliderRow:@"感应区宽度" key:@"triggerWidth" low:20.0 high:320.0 fallback:28.0]];
    [rows addObject:[self sliderRow:@"感应区高度" key:@"triggerHeight" low:44.0 high:1200.0 fallback:640.0]];
    [rows addObject:[self choiceRowForKey:@"triggerPosition" page:[QLRTriggerPositionChoiceController class]]];
    [rows addObject:[self sliderRow:@"划出距离（点）" key:@"pullOutDistance" low:20.0 high:200.0 fallback:60.0]];
    [rows addObject:[self typedSliderRow:@"感应灵敏度" key:@"triggerSensitivityPercent" low:50.0 high:250.0 fallback:150.0 unit:@"%"]];

    PSSpecifier *landscapeGroup = [PSSpecifier groupSpecifierWithName:@"横屏的感应区"];
    [landscapeGroup setProperty:@"横屏时单独用这一组数字，和竖屏分开保存，转屏后立刻生效。把高度调小、位置上下挪，就只让屏幕的一部分能划出菜单。「横屏时显示感应区」是这一组自己的显示开关，和上面竖屏那条互不影响。"
                         forKey:@"footerText"];
    [rows addObject:landscapeGroup];
    [rows addObject:[self switchRow:@"横屏时显示感应区" key:@"showLandscapeTriggerZone" fallback:YES]];
    [rows addObject:[self sliderRow:@"横屏感应区宽度" key:@"landscapeTriggerWidth" low:20.0 high:320.0 fallback:28.0]];
    [rows addObject:[self sliderRow:@"横屏感应区高度" key:@"landscapeTriggerHeight" low:44.0 high:1200.0 fallback:640.0]];
    [rows addObject:[self choiceRowForKey:@"landscapeTriggerPosition" page:[QLRLandscapeTriggerPositionChoiceController class]]];

    PSSpecifier *lookGroup = [PSSpecifier groupSpecifierWithName:@"外观"];
    [lookGroup setProperty:@"菜单里图标的大小与间距，展开时图标怎么出现，以及动画的快慢。"
                           "「动画速度」是整体的快慢：100% 是默认，往大调展开和收起都更快，"
                           "往小调更慢；「从起手处飞出」那种逐个飞出的节奏也一起跟着变。"
                    forKey:@"footerText"];
    [rows addObject:lookGroup];
    [rows addObject:[self choiceRowForKey:@"iconSize" page:[QLRIconSizeChoiceController class]]];
    [rows addObject:[self choiceRowForKey:@"ringGap" page:[QLRRingGapChoiceController class]]];
    [rows addObject:[self choiceRowForKey:@"animationStyle" page:[QLRAnimationChoiceController class]]];
    [rows addObject:[self typedSliderRow:@"动画速度" key:@"animationSpeedPercent" low:10.0 high:300.0 fallback:100.0 unit:@"%"]];

    PSSpecifier *appsGroup = [PSSpecifier groupSpecifierWithName:@"菜单里的应用"];
    [appsGroup setProperty:@"环上放哪些应用、圆盘正中放哪个应用。面板 1–3 是三个独立的二级菜单：把「面板 1」这样的条目放进环里，滑到它松手，屏幕正中会弹出这个面板自己的那一圈条目，点哪个就打开哪个；三个面板的条目在下面各自勾选。"
                    forKey:@"footerText"];
    [rows addObject:appsGroup];
    [rows addObject:[self linkRow:[self itemsLabel] page:[QLRItemsPickerController class]]];
    [rows addObject:[self linkRow:[self orderLabel] page:[QLRItemsOrderController class]]];
    [rows addObject:[self linkRow:[self centerLabel] page:[QLRCenterPickerController class]]];
    [rows addObject:[self linkRow:[self panelLabel:1] page:[QLRPanel1PickerController class]]];
    [rows addObject:[self linkRow:[self panelLabel:2] page:[QLRPanel2PickerController class]]];
    [rows addObject:[self linkRow:[self panelLabel:3] page:[QLRPanel3PickerController class]]];

    PSSpecifier *launchGroup = [PSSpecifier groupSpecifierWithName:@"打开应用的方式"];
    [launchGroup setProperty:@"「用 PullOver 分屏打开」需要装 PullOver X，并在它自己的设置里开着浮窗。打开后，菜单里选中的应用会停在 PullOver 的小窗里，原来在前台的应用还在，不再被挤到后台；PullOver 没装、没开或被占用时照常全屏打开，不会点了没反应。系统功能（控制中心、Wi-Fi 开关之类）不在分屏之列，照旧直接执行。「选中菜单项时显示提示」会在选中后短暂显示图标和名称，样式参考静音模式提示；环上应用、圆盘正中的应用、系统功能和自定义 URL 都会显示。"
                       forKey:@"footerText"];
    [rows addObject:launchGroup];
    [rows addObject:[self switchRow:@"用 PullOver 分屏打开" key:@"pullOverEnabled" fallback:NO]];
    [rows addObject:[self switchRow:@"选中菜单项时显示提示" key:@"showLaunchToast" fallback:YES]];

    [rows addObject:[PSSpecifier emptyGroupSpecifier]];
    [rows addObject:[self resetRow]];
    return rows;
}

- (PSSpecifier *)switchRow:(NSString *)title key:(NSString *)key fallback:(BOOL)fallback {
    PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:title
                                                      target:self
                                                         set:@selector(setSwitch:forSpecifier:)
                                                         get:@selector(readSwitch:)
                                                      detail:nil
                                                        cell:PSSwitchCell
                                                        edit:nil];
    [row setProperty:key forKey:@"qlrKey"];
    [row setProperty:@(fallback) forKey:@"qlrFallback"];
    return row;
}

/// A value row: the label names the value, and the row names the page of
/// options for it as the one a tap pushes.
- (PSSpecifier *)choiceRowForKey:(NSString *)key page:(Class)page {
    NSString *label = [NSString stringWithFormat:@"%@：%@", QLRChoicePageTitle(key), QLRChoiceCurrentTitle(key)];
    PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:label
                                                      target:self
                                                         set:NULL
                                                         get:NULL
                                                      detail:page
                                                        cell:PSLinkCell
                                                        edit:nil];
    [row setProperty:key forKey:@"qlrKey"];
    [row setProperty:page forKey:QLRRowDetailKey];
    return row;
}

/// A slider row for a number the pane stores itself: `min`/`max`/`default`
/// for the framework's slider, `qlrKey` and `qlrFallback` for the read and
/// write that keep it in the domain with the notification the tweak listens
/// for. Both the framework's own write path (`defaults` + `key`) and ours point
/// at the same domain and key, so either one ends up in the same place.
- (PSSpecifier *)sliderRow:(NSString *)title
                       key:(NSString *)key
                       low:(double)low
                      high:(double)high
                  fallback:(double)fallback {
    return [self typedSliderRow:title key:key low:low high:high fallback:fallback unit:@"点"];
}

/// A number the pane stores itself. The row is drawn by this page: a slider, and
/// beside it the value as a button that opens a field, so a number that is hard
/// to hit on a slider can be typed in. `unit` only names the value; the slider
/// and the field both store whole points.
- (PSSpecifier *)typedSliderRow:(NSString *)title
                            key:(NSString *)key
                            low:(double)low
                           high:(double)high
                       fallback:(double)fallback
                           unit:(NSString *)unit {
    PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:title
                                                      target:self
                                                         set:@selector(setNumber:forSpecifier:)
                                                         get:@selector(readNumber:)
                                                      detail:nil
                                                        cell:PSSliderCell
                                                        edit:nil];
    [row setProperty:key forKey:@"qlrKey"];
    [row setProperty:key forKey:QLRRootRowKey];
    [row setProperty:@(fallback) forKey:@"qlrFallback"];
    [row setProperty:@(fallback) forKey:QLRRootRowFallback];
    [row setProperty:@(low) forKey:QLRRootRowLow];
    [row setProperty:@(high) forKey:QLRRootRowHigh];
    [row setProperty:unit forKey:QLRRootRowUnit];
    return row;
}

- (PSSpecifier *)linkRow:(NSString *)label page:(Class)page {
    PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:label
                                                      target:self
                                                         set:NULL
                                                         get:NULL
                                                      detail:page
                                                        cell:PSLinkCell
                                                        edit:nil];
    [row setProperty:page forKey:QLRRowDetailKey];
    return row;
}

- (PSSpecifier *)resetRow {
    PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:@"恢复默认设置"
                                                      target:self
                                                         set:@selector(resetDefaults:)
                                                         get:NULL
                                                      detail:nil
                                                        cell:PSButtonCell
                                                        edit:nil];
    // The framework reaches a button row through `action`; both it and `set`
    // name the same method, so either path resets.
    [row setProperty:@"resetDefaults" forKey:@"action"];
    [row setProperty:@"resetDefaults:" forKey:QLRRowActionKey];
    return row;
}

#pragma mark - Rows the page draws

/// The rows this page draws are its number rows; every other row is the
/// framework's to draw, from the specifier itself.
- (BOOL)isTypedRow:(NSInteger)row {
    PSSpecifier *specifier = [self specifierAtRow:row];
    return [specifier propertyForKey:QLRRootRowKey] != nil;
}

/// The sentence under a number row repeats what the slider's range is, which is
/// worth reading once: the column drawn here is 44 points, as the framework's
/// slider row is.
- (CGFloat)heightForRow:(NSInteger)row {
    return [self isTypedRow:row] ? 44.0 : -1.0;
}

- (UITableViewCell *)cellForRow:(NSInteger)row inTable:(UITableView *)tableView {
    if (![self isTypedRow:row]) {
        return nil;
    }
    PSSpecifier *specifier = [self specifierAtRow:row];
    static NSString *const identifier = @"QLRSliderValueCell";
    QLRSliderValueCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[QLRSliderValueCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    }
    cell.textLabel.text = specifier.name;
    id low = [specifier propertyForKey:QLRRootRowLow];
    id high = [specifier propertyForKey:QLRRootRowHigh];
    NSString *unit = [specifier propertyForKey:QLRRootRowUnit];
    NSString *key = [specifier propertyForKey:QLRRootRowKey];
    __weak QLRRootListController *weakSelf = self;
    __weak PSSpecifier *weakSpecifier = specifier;
    [cell configureWithValue:[self numberForSpecifier:specifier]
                         low:[low isKindOfClass:[NSNumber class]] ? [low doubleValue] : 0.0
                        high:[high isKindOfClass:[NSNumber class]] ? [high doubleValue] : 100.0
                        unit:unit
                     changed:^(double value) {
        QLRRootListController *strongSelf = weakSelf;
        PSSpecifier *strongSpecifier = weakSpecifier;
        if (strongSelf == nil) {
            return;
        }
        // The row is written through the same path whichever half of it moved,
        // so the stored number, the slider and the field never disagree.
        [strongSelf commitNumber:@(value) forSpecifier:strongSpecifier];
    }];
    // The key the row stores to, for a voice that reads the row aloud.
    cell.accessibilityValue = key;
    return cell;
}

#pragma mark - Values

- (id)readSwitch:(PSSpecifier *)specifier {
    id stored = QLRDomainValue([specifier propertyForKey:@"qlrKey"]);
    if (stored != nil) {
        return @([stored boolValue]);
    }
    return [specifier propertyForKey:@"qlrFallback"] ?: @YES;
}

- (void)setSwitch:(id)value forSpecifier:(PSSpecifier *)specifier {
    QLRDomainSetValue([specifier propertyForKey:@"qlrKey"], @([value boolValue]));
}

/// The row's number as the page shows it: the stored one, or the fallback. The
/// slider, the field and the tweak all read the same double.
- (double)numberForSpecifier:(PSSpecifier *)specifier {
    id stored = QLRDomainValue([specifier propertyForKey:QLRRootRowKey]);
    id fallback = [specifier propertyForKey:QLRRootRowFallback];
    if ([stored isKindOfClass:[NSNumber class]]) {
        return [stored doubleValue];
    }
    return [fallback isKindOfClass:[NSNumber class]] ? [fallback doubleValue] : 0.0;
}

/// A number typed in or dragged to: stored as whole points, inside the range the
/// row names, and the column the row draws itself is redrawn with it.
- (void)commitNumber:(NSNumber *)number forSpecifier:(PSSpecifier *)specifier {
    if (number == nil || specifier == nil) {
        return;
    }
    id low = [specifier propertyForKey:QLRRootRowLow];
    id high = [specifier propertyForKey:QLRRootRowHigh];
    double value = round([number doubleValue]);
    if ([low isKindOfClass:[NSNumber class]]) {
        value = MAX(value, [low doubleValue]);
    }
    if ([high isKindOfClass:[NSNumber class]]) {
        value = MIN(value, [high doubleValue]);
    }
    QLRDomainSetValue([specifier propertyForKey:QLRRootRowKey], @(value));
}

/// The two selectors the row names keep working, so a row's own `set:`/`get:`
/// path — which the framework would use for a row it draws — lands in the same
/// place as the slider and the field.
- (id)readNumber:(PSSpecifier *)specifier {
    return @([self numberForSpecifier:specifier]);
}

- (void)setNumber:(id)value forSpecifier:(PSSpecifier *)specifier {
    if (value == nil) {
        return;
    }
    [self commitNumber:@([value doubleValue]) forSpecifier:specifier];
}

- (NSString *)itemsLabel {
    NSUInteger count = [QLRSettings shared].itemBundleIDs.count;
    if (count == 0) {
        return [NSString stringWithFormat:@"环上的应用：全部 %lu 个（按名字）",
                (unsigned long)MIN((NSInteger)QLRInstalledApps().count, (NSInteger)QLRMenuMaxItems)];
    }
    return [NSString stringWithFormat:@"环上的应用：已选 %lu 个", (unsigned long)count];
}

/// The ordering page's row. It is only worth opening once something is chosen:
/// with nothing ticked the ring is every app by name, which has no order of its
/// own to drag.
- (NSString *)orderLabel {
    NSUInteger count = [QLRSettings shared].itemBundleIDs.count;
    if (count < 2) {
        return @"调整圆环顺序";
    }
    return [NSString stringWithFormat:@"调整圆环顺序：%lu 个", (unsigned long)count];
}

- (NSString *)panelLabel:(NSInteger)number {
    NSUInteger count = [[QLRSettings shared] panelItemBundleIDsAtIndex:number].count;
    if (count == 0) {
        return [NSString stringWithFormat:@"面板 %ld：还没有条目", (long)number];
    }
    return [NSString stringWithFormat:@"面板 %ld：%lu 个条目", (long)number, (unsigned long)count];
}

- (NSString *)centerLabel {
    NSString *bundleID = [QLRSettings shared].centerBundleID;
    QLRApp *app = bundleID.length > 0 ? QLRAppForStoredEntry(bundleID) : nil;
    if (app.name.length == 0) {
        return @"圆盘正中：不使用应用";
    }
    return [NSString stringWithFormat:@"圆盘正中：%@", app.name];
}

/// The last row: every stored key of the domain goes, which leaves the tweak's
/// own defaults.
- (void)resetDefaults {
    CFStringRef domain = (__bridge CFStringRef)QLRSettingsDomainString();
    CFArrayRef keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (keys != NULL) {
        for (NSString *key in (__bridge_transfer NSArray *)keys) {
            CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL, domain);
        }
    }
    CFPreferencesAppSynchronize(domain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge CFStringRef)QLRSettingsChangedNotificationString(),
                                        NULL, NULL, true);
    [[QLRSettings shared] reload];
    _specifiers = [self buildSpecifiers];
    [self reloadSpecifiers];
}

- (void)resetDefaults:(PSSpecifier *)specifier {
    [self resetDefaults];
}

@end
