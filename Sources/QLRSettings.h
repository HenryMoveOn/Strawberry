// SPDX-License-Identifier: MIT
//
// The radial menu's stored preferences, read from the package's preferences
// domain that the Settings pane writes.
#pragma once

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// The most items the disc lays out at once, and the most the app picker will
/// tick: the original tweak's ceiling.
#define QLRMenuMaxItems 68

/// The package's preferences domain, and the Darwin notification the Settings
/// pane posts after a change. Both are the package id, read from the build.
NSString *QLRSettingsDomainString(void);
NSString *QLRSettingsChangedNotificationString(void);

typedef NS_ENUM(NSInteger, QLRAnimationStyle) {
    QLRAnimationStyleOrbit = 0,   // 轨道旋入
    QLRAnimationStyleGather = 1,  // 聚集扩散
    QLRAnimationStyleSpiral = 2,  // 螺旋归位
    QLRAnimationStyleWave = 3,    // 波浪入场
    QLRAnimationStyleUnfold = 4,  // 原有舒展
};

@interface QLRSettings : NSObject

@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL leftSide;
@property (nonatomic, assign) BOOL landscapeEnabled;
@property (nonatomic, assign) BOOL hapticsEnabled;
@property (nonatomic, assign) CGFloat iconSize;
@property (nonatomic, assign) CGFloat ringGap;

/// The activation zone on one edge: a band `triggerWidth` points wide, measured
/// in from the edge, and `triggerHeight` points tall, placed along it at
/// `triggerPosition` (0 = its top end, 1 = its bottom end). Portrait and
/// landscape keep their own three numbers, as the original tweak did.
@property (nonatomic, assign) CGFloat triggerWidth;
@property (nonatomic, assign) CGFloat triggerHeight;
@property (nonatomic, assign) CGFloat triggerPosition;
@property (nonatomic, assign) CGFloat landscapeTriggerWidth;
@property (nonatomic, assign) CGFloat landscapeTriggerHeight;
@property (nonatomic, assign) CGFloat landscapeTriggerPosition;

/// Draw the activation band as a translucent blue strip, so it is visible which
/// part of the edge opens the menu. Off by default: it is a thing to look at
/// while tuning the zone, not something to keep on screen.
@property (nonatomic, assign) BOOL showTriggerZone;

@property (nonatomic, assign) QLRAnimationStyle animationStyle;
@property (nonatomic, copy) NSString *centerBundleID;
@property (nonatomic, copy) NSArray<NSString *> *itemBundleIDs;

+ (instancetype)shared;
- (void)reload;

@end
