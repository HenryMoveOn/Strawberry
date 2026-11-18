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
#import "QLRSettings.h"
#import "QLRTableController.h"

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
    [edgeGroup setProperty:@"感应区是从这条边朝里的一条带子：宽度是离边多少点以内算起手，高度是这条带子沿边盖多长，上下位置决定它落在屏幕的哪一段。带子里的拖动归菜单，其余照常归应用。「划出距离」是从起点往屏幕里拖多远才展开菜单：调大就要拖得更久，短促的误碰不会被当成展开。打开「显示感应区」就能在屏幕上看到这条带子。"
                    forKey:@"footerText"];
    [rows addObject:edgeGroup];
    [rows addObject:[self switchRow:@"显示感应区" key:@"showTriggerZone" fallback:NO]];
    [rows addObject:[self choiceRowForKey:@"side" page:[QLRSideChoiceController class]]];
    [rows addObject:[self sliderRow:@"感应区宽度" key:@"triggerWidth" low:20.0 high:320.0 fallback:28.0]];
    [rows addObject:[self sliderRow:@"感应区高度" key:@"triggerHeight" low:44.0 high:1200.0 fallback:640.0]];
    [rows addObject:[self choiceRowForKey:@"triggerPosition" page:[QLRTriggerPositionChoiceController class]]];
    [rows addObject:[self sliderRow:@"划出距离（点）" key:@"pullOutDistance" low:20.0 high:200.0 fallback:60.0]];

    PSSpecifier *landscapeGroup = [PSSpecifier groupSpecifierWithName:@"横屏的感应区"];
    [landscapeGroup setProperty:@"横屏时单独用这一组数字，和竖屏分开保存，转屏后立刻生效。把高度调小、位置上下挪，就只让屏幕的一部分能划出菜单。"
                         forKey:@"footerText"];
    [rows addObject:landscapeGroup];
    [rows addObject:[self sliderRow:@"横屏感应区宽度" key:@"landscapeTriggerWidth" low:20.0 high:320.0 fallback:28.0]];
    [rows addObject:[self sliderRow:@"横屏感应区高度" key:@"landscapeTriggerHeight" low:44.0 high:1200.0 fallback:640.0]];
    [rows addObject:[self choiceRowForKey:@"landscapeTriggerPosition" page:[QLRLandscapeTriggerPositionChoiceController class]]];

    PSSpecifier *lookGroup = [PSSpecifier groupSpecifierWithName:@"外观"];
    [lookGroup setProperty:@"菜单里图标的大小与间距，以及展开时图标怎么出现。"
                    forKey:@"footerText"];
    [rows addObject:lookGroup];
    [rows addObject:[self choiceRowForKey:@"iconSize" page:[QLRIconSizeChoiceController class]]];
    [rows addObject:[self choiceRowForKey:@"ringGap" page:[QLRRingGapChoiceController class]]];
    [rows addObject:[self choiceRowForKey:@"animationStyle" page:[QLRAnimationChoiceController class]]];

    PSSpecifier *appsGroup = [PSSpecifier groupSpecifierWithName:@"菜单里的应用"];
    [appsGroup setProperty:@"环上放哪些应用、圆盘正中放哪个应用。"
                    forKey:@"footerText"];
    [rows addObject:appsGroup];
    [rows addObject:[self linkRow:[self itemsLabel] page:[QLRItemsPickerController class]]];
    [rows addObject:[self linkRow:[self centerLabel] page:[QLRCenterPickerController class]]];

    PSSpecifier *launchGroup = [PSSpecifier groupSpecifierWithName:@"打开应用的方式"];
    [launchGroup setProperty:@"「用 PullOver 分屏打开」需要装 PullOver X，并在它自己的设置里开着浮窗。打开后，菜单里选中的应用会停在 PullOver 的小窗里，原来在前台的应用还在，不再被挤到后台；PullOver 没装、没开或被占用时照常全屏打开，不会点了没反应。系统功能（控制中心、Wi-Fi 开关之类）不在分屏之列，照旧直接执行。"
                       forKey:@"footerText"];
    [rows addObject:launchGroup];
    [rows addObject:[self switchRow:@"用 PullOver 分屏打开" key:@"pullOverEnabled" fallback:NO]];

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
    PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:title
                                                      target:self
                                                         set:@selector(setNumber:forSpecifier:)
                                                         get:@selector(readNumber:)
                                                      detail:nil
                                                        cell:PSSliderCell
                                                        edit:nil];
    [row setProperty:key forKey:@"qlrKey"];
    [row setProperty:@(fallback) forKey:@"qlrFallback"];
    [row setProperty:key forKey:@"key"];
    [row setProperty:@(low) forKey:@"min"];
    [row setProperty:@(high) forKey:@"max"];
    [row setProperty:@(fallback) forKey:@"default"];
    [row setProperty:QLRSettingsDomainString() forKey:@"defaults"];
    [row setProperty:QLRSettingsChangedNotificationString() forKey:@"PostNotification"];
    [row setProperty:@YES forKey:@"showValue"];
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

- (id)readNumber:(PSSpecifier *)specifier {
    id stored = QLRDomainValue([specifier propertyForKey:@"qlrKey"]);
    if ([stored isKindOfClass:[NSNumber class]]) {
        return stored;
    }
    return [specifier propertyForKey:@"qlrFallback"] ?: @0;
}

- (void)setNumber:(id)value forSpecifier:(PSSpecifier *)specifier {
    if (value == nil) {
        return;
    }
    QLRDomainSetValue([specifier propertyForKey:@"qlrKey"], @([value doubleValue]));
}

- (NSString *)itemsLabel {
    NSUInteger count = [QLRSettings shared].itemBundleIDs.count;
    if (count == 0) {
        return [NSString stringWithFormat:@"环上的应用：全部 %lu 个（按名字）",
                (unsigned long)MIN((NSInteger)QLRInstalledApps().count, (NSInteger)QLRMenuMaxItems)];
    }
    return [NSString stringWithFormat:@"环上的应用：已选 %lu 个", (unsigned long)count];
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
