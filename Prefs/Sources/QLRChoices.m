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
    return @[QLROption(@"left", @"左边缘", @"菜单贴在左边，从左往右划出"),
             QLROption(@"right", @"右边缘", @"菜单贴在右边，从右往左划出")];
}

static NSArray<NSDictionary *> *QLRTriggerWidthOptions(void) {
    return @[QLROption(@18.0, @"窄", @"只有很靠边时才划得出"),
             QLROption(@28.0, @"标准", @"推荐，与应用的手势互不打扰"),
             QLROption(@40.0, @"宽", @"更容易划出，多占一点应用手势"),
             QLROption(@56.0, @"很宽", @"随手一划就出，贴边手势多半失灵")];
}

static NSArray<NSDictionary *> *QLRTopInsetOptions(void) {
    return @[QLROption(@0.0, @"无", @"感应区一直贴到屏幕上端"),
             QLROption(@44.0, @"标准", @"上端让开控制中心"),
             QLROption(@88.0, @"大", @"上端空出更多，只从中间开始")];
}

static NSArray<NSDictionary *> *QLRBottomInsetOptions(void) {
    return @[QLROption(@0.0, @"无", @"感应区一直贴到屏幕下端"),
             QLROption(@34.0, @"标准", @"下端让开底部横条"),
             QLROption(@72.0, @"大", @"下端空出更多")];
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
             QLROption(@4, @"直接舒展", @"随手指把图标直接推出去")];
}

NSArray<NSDictionary *> *QLRChoiceOptions(NSString *key) {
    if ([key isEqualToString:@"side"]) {
        return QLRSideOptions();
    }
    if ([key isEqualToString:@"triggerWidth"]) {
        return QLRTriggerWidthOptions();
    }
    if ([key isEqualToString:@"triggerTopInset"]) {
        return QLRTopInsetOptions();
    }
    if ([key isEqualToString:@"triggerBottomInset"]) {
        return QLRBottomInsetOptions();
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
    if ([key isEqualToString:@"triggerWidth"]) {
        return @28.0;
    }
    if ([key isEqualToString:@"triggerTopInset"]) {
        return @44.0;
    }
    if ([key isEqualToString:@"triggerBottomInset"]) {
        return @34.0;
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
    if ([key isEqualToString:@"triggerWidth"]) {
        return @"感应区宽度";
    }
    if ([key isEqualToString:@"triggerTopInset"]) {
        return @"上端留白";
    }
    if ([key isEqualToString:@"triggerBottomInset"]) {
        return @"下端留白";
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
        return @"菜单贴在选定的那条边上，从这条边朝里划就会展开。切换后立刻生效。";
    }
    if ([key isEqualToString:@"triggerWidth"]) {
        return @"这条带子里朝里的滑动由菜单接管：宽度越大越容易划出，但带子里的拖动应用自己就收不到了。";
    }
    if ([key isEqualToString:@"triggerTopInset"]) {
        return @"感应区从屏幕顶端往下空出的距离，用来避开从右上角划下来的控制中心。";
    }
    if ([key isEqualToString:@"triggerBottomInset"]) {
        return @"感应区到屏幕底端空出的距离，用来避开底部的横条手势。";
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
