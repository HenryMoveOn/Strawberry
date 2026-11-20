// SPDX-License-Identifier: MIT
#import "QLRChoices.h"

#import <math.h>

#import "QLRSettings.h"

NSString *const QLRChoiceValueKey = @"value";
NSString *const QLRChoiceTitleKey = @"title";
NSString *const QLRChoiceNoteKey = @"note";

static NSDictionary *QLROption(id value, NSString *title, NSString *note) {
    return @{QLRChoiceValueKey: value, QLRChoiceTitleKey: title, QLRChoiceNoteKey: note};
}

#pragma mark - The options

static NSArray<NSDictionary *> *QLRSideOptions(void) {
    return @[QLROption(@"left", @"左边缘", @"菜单从左边朝里划出"),
             QLROption(@"right", @"右边缘", @"菜单从右边朝里划出"),
             QLROption(@"both", @"左右都行", @"左右两条边都能划出，从哪条边起手就用哪条")];
}

static NSArray<NSDictionary *> *QLRTriggerPositionOptions(void) {
    return @[QLROption(@0.0, @"顶到屏幕顶端", @"感应区贴着上沿开始"),
             QLROption(@0.25, @"偏上", @"感应区上移，下半屏留给应用"),
             QLROption(@0.5, @"居中", @"感应区在屏幕中间一段"),
             QLROption(@0.75, @"偏下", @"感应区下移，上半屏留给应用"),
             QLROption(@1.0, @"贴到屏幕底端", @"感应区从上沿之下一直到底端")];
}

static NSArray<NSDictionary *> *QLRIconSizeOptions(void) {
    return @[QLROption(@36.0, @"小", @"环上能放下更多图标"),
             QLROption(@52.0, @"标准", @"推荐"),
             QLROption(@64.0, @"大", @"更好点中"),
             QLROption(@76.0, @"特大", @"最醒目，图标可能有点挤")];
}

static NSArray<NSDictionary *> *QLRRingGapOptions(void) {
    return @[QLROption(@4.0, @"紧凑", @"图标之间靠得近"),
             QLROption(@12.0, @"标准", @"推荐"),
             QLROption(@24.0, @"宽松", @"图标之间拉得开")];
}

static NSArray<NSDictionary *> *QLRAnimationOptions(void) {
    return @[QLROption(@0, @"轨道旋入", @"图标绕一段弧线转进环上"),
             QLROption(@1, @"聚集扩散", @"从中心散开到各自的位置"),
             QLROption(@2, @"螺旋归位", @"先靠近圆心，再螺旋落到环上"),
             QLROption(@3, @"波浪入场", @"一圈接一圈依次出现"),
             QLROption(@4, @"直接舒展", @"随手指把图标直接推出去"),
             QLROption(@5, @"从起手处飞出", @"图标从手指起手的那条边上飞出来，落到环上")];
}

NSArray<NSDictionary *> *QLRChoiceOptions(NSString *key) {
    if ([key isEqualToString:@"side"]) {
        return QLRSideOptions();
    }
    if ([key isEqualToString:@"triggerPosition"] || [key isEqualToString:@"landscapeTriggerPosition"]) {
        return QLRTriggerPositionOptions();
    }
    if ([key isEqualToString:@"iconSize"]) {
        return QLRIconSizeOptions();
    }
    if ([key isEqualToString:@"ringGap"]) {
        return QLRRingGapOptions();
    }
    if ([key isEqualToString:@"animationStyle"]) {
        return QLRAnimationOptions();
    }
    return @[];
}

/// What QLRSettings falls back to, so an untouched install shows the option the
/// menu actually runs with.
static id QLRChoiceFallback(NSString *key) {
    if ([key isEqualToString:@"side"]) {
        return @"right";
    }
    if ([key isEqualToString:@"triggerPosition"] || [key isEqualToString:@"landscapeTriggerPosition"]) {
        return @0.5;
    }
    if ([key isEqualToString:@"iconSize"]) {
        return @52.0;
    }
    if ([key isEqualToString:@"ringGap"]) {
        return @12.0;
    }
    if ([key isEqualToString:@"animationStyle"]) {
        return @0;
    }
    return nil;
}

NSString *QLRChoicePageTitle(NSString *key) {
    if ([key isEqualToString:@"side"]) {
        return @"触发边缘";
    }
    if ([key isEqualToString:@"triggerPosition"] || [key isEqualToString:@"landscapeTriggerPosition"]) {
        return @"感应区上下位置";
    }
    if ([key isEqualToString:@"iconSize"]) {
        return @"图标大小";
    }
    if ([key isEqualToString:@"ringGap"]) {
        return @"图标间距";
    }
    if ([key isEqualToString:@"animationStyle"]) {
        return @"展开动画";
    }
    return @"";
}

NSString *QLRChoicePageNote(NSString *key) {
    if ([key isEqualToString:@"side"]) {
        return @"菜单从选定的那条边朝里划出，圆盘仍然展开在屏幕正中。选「左右都行」时两条边各有一条感应区，从哪条边起手都行；左右指的是屏幕当前的左右，横屏时就是两条短边。切换后立刻生效。";
    }
    if ([key isEqualToString:@"triggerPosition"] || [key isEqualToString:@"landscapeTriggerPosition"]) {
        return @"感应区沿这条边放在哪一段：往上移就只在上半屏起手，往下移就只在下半屏起手。高度没占到整条边时位置才看得出来。";
    }
    if ([key isEqualToString:@"iconSize"]) {
        return @"环上每个图标画多大，改完下一次展开就生效。";
    }
    if ([key isEqualToString:@"ringGap"]) {
        return @"相邻两个图标之间留出多少空当，改完下一次展开就生效。";
    }
    if ([key isEqualToString:@"animationStyle"]) {
        return @"菜单随手指展开时图标怎么出现，改完下一次展开就生效。";
    }
    return @"";
}

#pragma mark - Values

BOOL QLRChoiceValueMatches(id optionValue, id storedValue) {
    if (optionValue == nil || storedValue == nil) {
        return NO;
    }
    if ([optionValue isKindOfClass:[NSNumber class]] && [storedValue isKindOfClass:[NSNumber class]]) {
        return fabs([optionValue doubleValue] - [storedValue doubleValue]) < 0.01;
    }
    if ([optionValue isKindOfClass:[NSString class]] && [storedValue isKindOfClass:[NSString class]]) {
        return [optionValue isEqualToString:storedValue];
    }
    return NO;
}

id QLRChoiceCurrentValue(NSString *key) {
    id stored = QLRDomainValue(key);
    if (stored != nil) {
        return stored;
    }
    return QLRChoiceFallback(key);
}

static NSString *QLRChoiceValueText(id value) {
    if ([value isKindOfClass:[NSNumber class]]) {
        return [NSString stringWithFormat:@"%.0f", [value doubleValue]];
    }
    return value != nil ? [value description] : @"";
}

NSString *QLRChoiceCurrentTitle(NSString *key) {
    id current = QLRChoiceCurrentValue(key);
    for (NSDictionary *option in QLRChoiceOptions(key)) {
        if (QLRChoiceValueMatches(option[QLRChoiceValueKey], current)) {
            return option[QLRChoiceTitleKey];
        }
    }
    return [NSString stringWithFormat:@"自定义（%@）", QLRChoiceValueText(current)];
}

#pragma mark - The domain

id QLRDomainValue(NSString *key) {
    if (key.length == 0) {
        return nil;
    }
    CFStringRef domain = (__bridge CFStringRef)QLRSettingsDomainString();
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key, domain);
    return value != NULL ? (__bridge_transfer id)value : nil;
}

void QLRDomainSetValue(NSString *key, id value) {
    if (key.length == 0) {
        return;
    }
    CFStringRef domain = (__bridge CFStringRef)QLRSettingsDomainString();
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, domain);
    CFPreferencesAppSynchronize(domain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)QLRSettingsChangedNotificationString(),
                                         NULL, NULL, true);
    [[QLRSettings shared] reload];
}
