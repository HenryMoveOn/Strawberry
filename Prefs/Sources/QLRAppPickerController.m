// SPDX-License-Identifier: MIT
//
// The two app pickers the pane links to: which apps the ring shows (several,
// in the order they are ticked) and which app sits in the centre (one). Both
// write the domain through QLRDomainSetValue, so the tweak hears about them the
// same way it hears about a switch on the front page.
#import <Preferences/PSListController.h>

#import "QLRAppPicker.h"
#import "QLRApps.h"
#import "QLRChoices.h"
#import "QLRSettings.h"

@implementation QLRAppPickerController

- (BOOL)allowsMultipleSelection {
    return NO;
}

- (NSString *)selectionKey {
    return @"items";
}

- (NSArray<NSString *> *)currentSelection {
    QLRSettings *settings = [QLRSettings shared];
    [settings reload];
    if (self.allowsMultipleSelection) {
        return settings.itemBundleIDs ?: @[];
    }
    NSString *bundleID = settings.centerBundleID;
    return bundleID.length > 0 ? @[bundleID] : @[];
}

- (NSArray *)specifiers {
    if (_specifiers != nil) {
        return _specifiers;
    }
    NSMutableArray *rows = [NSMutableArray array];
    NSString *header = self.allowsMultipleSelection ? @"菜单里显示的应用" : @"中心按钮显示的应用";
    PSSpecifier *group = [PSSpecifier groupSpecifierWithName:header];
    [group setProperty:(self.allowsMultipleSelection
                        ? @"勾选的先后就是图标在环上的次序，再点一次取消。一个都不选时按名字显示全部应用。环上最多放 68 个，满了再勾会先取消一个。"
                        : @"选一个应用放在圆盘正中，点它就是打开它。不选时正中是那个四格圆点，点它只收起菜单。")
                forKey:@"footerText"];
    [rows addObject:group];

    // The system actions come first: there are few of them, they are not apps,
    // and without them this page would be one long list with nothing to tell
    // them apart.
    PSSpecifier *actionGroup = [PSSpecifier groupSpecifierWithName:@"系统功能"];
    [actionGroup setProperty:(self.allowsMultipleSelection
                              ? @"控制中心、通知中心、蓝牙开关、Wi-Fi 开关也能放在环上，和应用一起勾选、一起排次序。两个开关点一下就是切换。"
                              : @"也可以把系统功能放在圆盘正中，点它就执行。")
                    forKey:@"footerText"];
    [rows addObject:actionGroup];
    for (QLRApp *action in QLRSystemActions()) {
        [rows addObject:[self pickerRowForEntry:action]];
    }

    NSArray<QLRApp *> *apps = QLRInstalledApps();
    if (apps.count > 0) {
        [rows addObject:[PSSpecifier groupSpecifierWithName:@"已安装的应用"]];
    }
    for (QLRApp *app in apps) {
        [rows addObject:[self pickerRowForEntry:app]];
    }
    if (apps.count == 0) {
        [rows addObject:[PSSpecifier groupSpecifierWithName:@"读不到已安装的应用，稍后再试"]];
    }
    _specifiers = rows;
    return _specifiers;
}

/// One tick row: the stored value is the bundle id, or the action's id for one
/// of the system functions.
- (PSSpecifier *)pickerRowForEntry:(QLRApp *)app {
    PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:app.name
                                                      target:self
                                                         set:@selector(setApp:forSpecifier:)
                                                         get:@selector(appSelected:)
                                                      detail:nil
                                                        cell:PSSwitchCell
                                                        edit:nil];
    [row setProperty:app.bundleID forKey:@"qlrBundleID"];
    return row;
}

- (id)appSelected:(PSSpecifier *)specifier {
    NSString *bundleID = [specifier propertyForKey:@"qlrBundleID"];
    return @([self.currentSelection containsObject:bundleID]);
}

- (void)setApp:(id)value forSpecifier:(PSSpecifier *)specifier {
    NSString *bundleID = [specifier propertyForKey:@"qlrBundleID"];
    if (bundleID.length == 0) {
        return;
    }
    NSMutableArray<NSString *> *selection = [[self currentSelection] mutableCopy];
    if ([value boolValue]) {
        if (!self.allowsMultipleSelection) {
            [selection removeAllObjects];
        }
        if (![selection containsObject:bundleID]) {
            // The disc lays out 68 items at most: once the list is full, the
            // oldest tick makes room for the new one rather than the tap doing
            // nothing.
            while (self.allowsMultipleSelection && (NSInteger)selection.count >= QLRMenuMaxItems) {
                [selection removeObjectAtIndex:0];
            }
            [selection addObject:bundleID];
        }
    } else {
        [selection removeObject:bundleID];
    }
    [self storeSelection:selection];
    // Another row's switch may have gone off, and its cell has to show that.
    [self reloadSpecifiers];
}

- (void)storeSelection:(NSArray<NSString *> *)selection {
    if (self.allowsMultipleSelection) {
        QLRDomainSetValue(self.selectionKey, selection);
        return;
    }
    NSString *first = selection.firstObject;
    QLRDomainSetValue(self.selectionKey, first.length > 0 ? first : nil);
}

@end

@implementation QLRItemsPickerController

- (BOOL)allowsMultipleSelection {
    return YES;
}

- (NSString *)selectionKey {
    return @"items";
}

@end

@implementation QLRCenterPickerController

- (BOOL)allowsMultipleSelection {
    return NO;
}

- (NSString *)selectionKey {
    return @"centerBundleID";
}

@end
