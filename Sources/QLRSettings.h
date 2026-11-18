// SPDX-License-Identifier: MIT
//
// The radial menu's stored preferences, read from the package's preferences
// domain that the Settings pane writes.
#pragma once

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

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

/// The activation band: how far in from the edge a touch may start, and how
/// much of the edge's ends stay clear of it. Points.
@property (nonatomic, assign) CGFloat triggerWidth;
@property (nonatomic, assign) CGFloat triggerTopInset;
@property (nonatomic, assign) CGFloat triggerBottomInset;

@property (nonatomic, assign) QLRAnimationStyle animationStyle;
@property (nonatomic, copy) NSString *centerBundleID;
@property (nonatomic, copy) NSArray<NSString *> *itemBundleIDs;

+ (instancetype)shared;
- (void)reload;

@end
