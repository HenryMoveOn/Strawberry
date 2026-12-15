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
    QLRAnimationStyleEdgeFly = 5, // 从起手处飞出
};

/// Which edge the activation band sits on. "Both" puts one on each side, so a
/// drag inward from either one opens the menu; which edge a drag belongs to is
/// then decided by where the finger went down.
typedef NS_ENUM(NSInteger, QLRTriggerSide) {
    QLRTriggerSideLeft = 0,
    QLRTriggerSideRight = 1,
    QLRTriggerSideBoth = 2,
};

@interface QLRSettings : NSObject

@property (nonatomic, assign) BOOL enabled;
/// Which edge the menu is pulled from. `side` in the domain is "left", "right"
/// or "both"; anything else means the right edge, as before the option existed.
@property (nonatomic, assign) QLRTriggerSide side;
@property (nonatomic, assign) BOOL landscapeEnabled;
@property (nonatomic, assign) BOOL hapticsEnabled;
/// Show a brief app icon/name toast after a ring app is selected.
@property (nonatomic, assign) BOOL showLaunchToast;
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

/// How far the finger has to drag inward from the band before the menu opens.
/// A short drag inside the band belongs to the app underneath; this is what
/// makes opening the menu a deliberate gesture rather than a wobble near the
/// edge. Clamped to what a thumb can reach.
@property (nonatomic, assign) CGFloat pullOutDistance;

/// How eager the edge gesture is, as a multiple: the band reaches this much
/// further in from the edge and answers this much further off it, and the pull
/// that opens the menu gets this much shorter. The pane sets it as a percentage
/// (100% = the numbers above read exactly as they are), so one row makes the
/// whole gesture easier to hit without touching any other number.
@property (nonatomic, assign) CGFloat triggerSensitivity;

/// Open the chosen app inside PullOver X's floating panel rather than full
/// screen. Off by default: it does nothing unless PullOver is installed and the
/// menu falls back to a normal launch when it is not.
@property (nonatomic, assign) BOOL pullOverEnabled;

/// Draw the activation band as a translucent blue strip, so it is visible which
/// part of the edge opens the menu. Off by default: it is a thing to look at
/// while tuning the zone, not something to keep on screen.
@property (nonatomic, assign) BOOL showTriggerZone;

/// The same strip in landscape, with a switch of its own: a landscape zone is
/// often tuned over a while, and the strip is worth keeping on only while that
/// is happening. On by default, so a turned-on landscape zone is seen at once.
@property (nonatomic, assign) BOOL showLandscapeTriggerZone;

@property (nonatomic, assign) QLRAnimationStyle animationStyle;

/// How fast the reveal, the close and the edge-fly sequence play, as a multiple
/// of the timing tuned for this device: 1.0 is the built-in speed. The pane sets
/// it as a percentage (10% is the slowest, 300% the fastest), and a device that
/// never opened the pane stays at 1.0.
@property (nonatomic, assign) CGFloat animationSpeed;
@property (nonatomic, copy) NSString *centerBundleID;
@property (nonatomic, copy) NSArray<NSString *> *itemBundleIDs;
/// User-created URL tiles. Each record has string keys `id`, `name` and `url`;
/// `items` stores the corresponding `url:<id>` entry alongside app bundle ids.
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *urlItems;

/// The stored entries of the three panels, in the order they sit on that panel's
/// own ring. A panel is opened by `panel:1` … `panel:3` on the main ring, and its
/// items are the same kind of entry that ring holds: an app, a system action, a
/// shortcut, or a custom URL.
@property (nonatomic, copy) NSArray<NSString *> *panel1ItemBundleIDs;
@property (nonatomic, copy) NSArray<NSString *> *panel2ItemBundleIDs;
@property (nonatomic, copy) NSArray<NSString *> *panel3ItemBundleIDs;
/// The entries of panel `index` (1 … 3); an empty list for anything else.
- (NSArray<NSString *> *)panelItemBundleIDsAtIndex:(NSInteger)index;

+ (instancetype)shared;
- (void)reload;

@end
