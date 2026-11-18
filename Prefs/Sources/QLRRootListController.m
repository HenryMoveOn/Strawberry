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

@interface QLRRootListController : PSListController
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

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // A page that was just used has changed a value, and each value row carries
    // its value in its label: the rows are made again so they say the new one.
    _specifiers = [self buildSpecifiers];
    [self reloadSpecifiers];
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
    [edgeGroup setProperty:@"圆盘大小跟着屏幕走，横竖屏都贴在选定的那条边上。"
                    forKey:@"footerText"];
    [rows addObject:edgeGroup];
    [rows addObject:[self choiceRowForKey:@"side" page:[QLRSideChoiceController class]]];
    [rows addObject:[self choiceRowForKey:@"triggerWidth" page:[QLRTriggerWidthChoiceController class]]];
    [rows addObject:[self choiceRowForKey:@"triggerTopInset" page:[QLRTopInsetChoiceController class]]];
    [rows addObject:[self choiceRowForKey:@"triggerBottomInset" page:[QLRBottomInsetChoiceController class]]];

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

/// A value row: the label names the value, the detail controller is the page of
/// options for it.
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
    return row;
}

- (PSSpecifier *)linkRow:(NSString *)label page:(Class)page {
    return [PSSpecifier preferenceSpecifierNamed:label
                                          target:self
                                             set:NULL
                                             get:NULL
                                          detail:page
                                            cell:PSLinkCell
                                            edit:nil];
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

- (NSString *)itemsLabel {
    NSUInteger count = [QLRSettings shared].itemBundleIDs.count;
    if (count == 0) {
        return @"环上的应用：按名字取前 8 个";
    }
    return [NSString stringWithFormat:@"环上的应用：已选 %lu 个", (unsigned long)count];
}

- (NSString *)centerLabel {
    NSString *bundleID = [QLRSettings shared].centerBundleID;
    QLRApp *app = bundleID.length > 0 ? QLRAppWithBundleID(bundleID) : nil;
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
