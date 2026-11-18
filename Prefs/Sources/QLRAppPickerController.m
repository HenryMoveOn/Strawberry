// SPDX-License-Identifier: MIT
//
// The two app pickers the pane links to: which apps the ring shows (several,
// in the order they are ticked) and which app sits in the centre (one). Both
// write the domain and post the notification the tweak listens for, exactly
// as a Root.plist row would.
#import <Preferences/PSListController.h>

#import "QLRApps.h"
#import "QLRSettings.h"

@interface QLRAppPickerController : PSListController
/// NO when only one app may be chosen.
- (BOOL)allowsMultipleSelection;
/// The domain key the picker writes.
- (NSString *)selectionKey;
@end

@interface QLRItemsPickerController : QLRAppPickerController
@end

@interface QLRCenterPickerController : QLRAppPickerController
@end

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
    if (!self.allowsMultipleSelection) {
        [group setProperty:@"选一个应用显示在圆盘中央。" forKey:@"footerText"];
    }
    [rows addObject:group];

    NSArray<QLRApp *> *apps = QLRInstalledApps();
    for (QLRApp *app in apps) {
        PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:app.name
                                                          target:self
                                                             set:@selector(setApp:forSpecifier:)
                                                             get:@selector(appSelected:)
                                                          detail:nil
                                                            cell:PSSwitchCell
                                                            edit:nil];
        [row setProperty:app.bundleID forKey:@"qlrBundleID"];
        [rows addObject:row];
    }
    if (apps.count == 0) {
        [rows addObject:[PSSpecifier groupSpecifierWithName:@"读不到已安装的应用，稍后再试"]];
    }
    _specifiers = rows;
    return _specifiers;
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
    CFStringRef domain = (__bridge CFStringRef)QLRSettingsDomainString();
    CFStringRef key = (__bridge CFStringRef)self.selectionKey;
    if (self.allowsMultipleSelection) {
        CFPreferencesSetAppValue(key, (__bridge CFPropertyListRef)selection, domain);
    } else {
        NSString *first = selection.firstObject;
        CFPreferencesSetAppValue(key, first.length > 0 ? (__bridge CFPropertyListRef)first : NULL, domain);
    }
    CFPreferencesAppSynchronize(domain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge CFStringRef)QLRSettingsChangedNotificationString(),
                                        NULL, NULL, true);
    [[QLRSettings shared] reload];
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
