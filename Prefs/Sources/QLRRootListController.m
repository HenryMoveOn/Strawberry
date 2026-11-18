// SPDX-License-Identifier: MIT
//
// The pane's front page: Root.plist describes the rows, Preferences reads and
// writes their values in the com.moveon.radial domain and posts the Darwin
// notification the tweak listens for. Only the reset button needs code.
#import <Preferences/PSListController.h>

#import "QLRSettings.h"

@interface QLRRootListController : PSListController
@end

@implementation QLRRootListController

- (NSArray *)specifiers {
    if (_specifiers == nil) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"圆形快捷菜单";
}

/// Root.plist's last row: every stored key of the domain goes, which is what
/// the tweak's own defaults are.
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
    [self reloadSpecifiers];
}

@end
