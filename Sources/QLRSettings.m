// SPDX-License-Identifier: MIT
#import "QLRSettings.h"

NSString *QLRSettingsDomainString(void) {
    static NSString *domain;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        domain = [NSString stringWithUTF8String:APELIN_PACKAGE_ID];
    });
    return domain;
}

NSString *QLRSettingsChangedNotificationString(void) {
    static NSString *name;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        name = [QLRSettingsDomainString() stringByAppendingString:@"/changed"];
    });
    return name;
}

static id QLRPref(NSString *key) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)QLRSettingsDomainString());
    return value ? CFBridgingRelease(value) : nil;
}

static BOOL QLRBool(NSString *key, BOOL fallback) {
    id value = QLRPref(key);
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : fallback;
}

static double QLRDouble(NSString *key, double fallback) {
    id value = QLRPref(key);
    return [value isKindOfClass:[NSNumber class]] ? [value doubleValue] : fallback;
}

static NSString *QLRString(NSString *key, NSString *fallback) {
    id value = QLRPref(key);
    return [value isKindOfClass:[NSString class]] ? value : fallback;
}

/// A stored list of entries, without the empty strings or non-strings a
/// hand-edited plist can hold.
static NSArray<NSString *> *QLRStoredStringArray(NSString *key) {
    NSMutableArray<NSString *> *entries = [NSMutableArray array];
    id stored = QLRPref(key);
    if ([stored isKindOfClass:[NSArray class]]) {
        for (id entry in (NSArray *)stored) {
            if ([entry isKindOfClass:[NSString class]] && [(NSString *)entry length] > 0) {
                [entries addObject:entry];
            }
        }
    }
    return entries;
}

@implementation QLRSettings

+ (instancetype)shared {
    static QLRSettings *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[QLRSettings alloc] init];
        [shared reload];
    });
    return shared;
}

- (void)reload {
    CFPreferencesAppSynchronize((__bridge CFStringRef)QLRSettingsDomainString());

    self.enabled = QLRBool(@"enabled", YES);
    // "left"/"right" are what the pane has always written; "both" is the third
    // option, and the only one that keeps two bands: which edge a drag belongs to
    // is then decided by where the finger went down.
    NSString *side = QLRString(@"side", @"right");
    if ([side isEqualToString:@"left"]) {
        self.side = QLRTriggerSideLeft;
    } else if ([side isEqualToString:@"both"]) {
        self.side = QLRTriggerSideBoth;
    } else {
        self.side = QLRTriggerSideRight;
    }
    self.landscapeEnabled = QLRBool(@"landscapeEnabled", YES);
    self.hapticsEnabled = QLRBool(@"hapticsEnabled", YES);
    self.showLaunchToast = QLRBool(@"showLaunchToast", YES);
    self.iconSize = MAX(28.0, MIN(80.0, QLRDouble(@"iconSize", 52.0)));
    self.ringGap = MAX(2.0, MIN(30.0, QLRDouble(@"ringGap", 12.0)));

    // The activation zone. 28 points in from the edge is what the gesture has
    // always used, so a device that never opened the pane keeps behaving as
    // before; the height starts at 640 points of the edge, which is most of it,
    // and the position at the middle. Landscape keeps its own numbers, as the
    // original tweak's two groups did.
    self.triggerWidth = MAX(12.0, MIN(320.0, QLRDouble(@"triggerWidth", 28.0)));
    self.triggerHeight = MAX(44.0, MIN(1600.0, QLRDouble(@"triggerHeight", 640.0)));
    self.triggerPosition = MAX(0.0, MIN(1.0, QLRDouble(@"triggerPosition", 0.5)));
    self.landscapeTriggerWidth = MAX(12.0, MIN(320.0, QLRDouble(@"landscapeTriggerWidth", 28.0)));
    self.landscapeTriggerHeight = MAX(44.0, MIN(1600.0, QLRDouble(@"landscapeTriggerHeight", 640.0)));
    self.landscapeTriggerPosition = MAX(0.0, MIN(1.0, QLRDouble(@"landscapeTriggerPosition", 0.5)));

    // 60 points of pull is a deliberate swipe across the edge band, and short
    // enough that it still feels like opening something rather than dragging.
    self.pullOutDistance = MAX(12.0, MIN(320.0, QLRDouble(@"pullOutDistance", 60.0)));

    // 150% by default: the band reaches half again as far in, answers a little
    // further off the edge, and 40 points of pull opens the menu instead of 60.
    // The range allows a band too narrow to be hit and one wide enough that the
    // app underneath rarely sees the edge at all; both stay inside the screen.
    self.triggerSensitivity = MAX(0.5, MIN(2.5, QLRDouble(@"triggerSensitivityPercent", 150.0) / 100.0));

    self.pullOverEnabled = QLRBool(@"pullOverEnabled", NO);

    self.showTriggerZone = QLRBool(@"showTriggerZone", NO);
    self.showLandscapeTriggerZone = QLRBool(@"showLandscapeTriggerZone", YES);

    // The pane's slider states the speed in percent; anything outside the range
    // the row offers is clamped to it, so a hand-edited plist cannot make the
    // menu play at a speed that would never finish or finish invisibly.
    self.animationSpeed = MAX(0.1, MIN(3.0, QLRDouble(@"animationSpeedPercent", 100.0) / 100.0));

    id style = QLRPref(@"animationStyle");
    NSInteger number = [style isKindOfClass:[NSNumber class]] ? [style integerValue] : 0;
    self.animationStyle = (QLRAnimationStyle)MAX(0, MIN(5, number));

    NSString *center = QLRString(@"centerBundleID", @"");
    self.centerBundleID = center.length > 0 ? center : nil;

    self.itemBundleIDs = QLRStoredStringArray(@"items");
    self.panel1ItemBundleIDs = QLRStoredStringArray(@"panel1Items");
    self.panel2ItemBundleIDs = QLRStoredStringArray(@"panel2Items");
    self.panel3ItemBundleIDs = QLRStoredStringArray(@"panel3Items");

    NSMutableArray<NSDictionary<NSString *, NSString *> *> *urlItems = [NSMutableArray array];
    NSMutableSet<NSString *> *urlIDs = [NSMutableSet set];
    id storedURLs = QLRPref(@"urlItems");
    if ([storedURLs isKindOfClass:[NSArray class]]) {
        for (id value in (NSArray *)storedURLs) {
            if (![value isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            NSDictionary *record = (NSDictionary *)value;
            NSString *identifier = record[@"id"];
            NSString *name = record[@"name"];
            NSString *url = record[@"url"];
            if (![identifier isKindOfClass:[NSString class]] || identifier.length == 0 ||
                [url isKindOfClass:[NSString class]] == NO || url.length == 0 ||
                [urlIDs containsObject:identifier]) {
                continue;
            }
            if (![name isKindOfClass:[NSString class]] || name.length == 0) {
                name = url;
            }
            [urlIDs addObject:identifier];
            [urlItems addObject:@{ @"id": identifier, @"name": name, @"url": url }];
        }
    }
    self.urlItems = urlItems;
}

- (NSArray<NSString *> *)panelItemBundleIDsAtIndex:(NSInteger)index {
    switch (index) {
        case 1:
            return self.panel1ItemBundleIDs ?: @[];
        case 2:
            return self.panel2ItemBundleIDs ?: @[];
        case 3:
            return self.panel3ItemBundleIDs ?: @[];
        default:
            return @[];
    }
}

@end
