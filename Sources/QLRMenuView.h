// SPDX-License-Identifier: MIT
//
// The circular menu itself: a dimmed backdrop, the centre button with its halo,
// the ripple circles of the reveal and the ring of app icons. There is no plate
// or disc behind them: the icons and the middle are the menu.
//
// Everything visible is a function of `progress` (0 hidden, 1 fully
// unfurled), so a finger can drive the reveal and a release can animate it.
#pragma once

#import <UIKit/UIKit.h>
#import "QLRApps.h"
#import "QLRLayout.h"
#import "QLRSettings.h"

@class QLRMenuView;

@protocol QLRMenuViewDelegate <NSObject>
- (void)radialMenu:(QLRMenuView *)menuView didChooseBundleID:(NSString *)bundleID;
- (void)radialMenuDidRequestDismiss:(QLRMenuView *)menuView;
@end

@interface QLRMenuView : UIView

@property (nonatomic, weak) id<QLRMenuViewDelegate> delegate;
@property (nonatomic, readonly) QLRLayout layout;
@property (nonatomic, readonly) NSArray<QLRApp *> *apps;
@property (nonatomic, readonly) CGFloat progress;
@property (nonatomic, assign) NSInteger highlightedIndex;  // -1 for none
/// The press-like state of the middle button while a finger is on it.
@property (nonatomic, assign) BOOL centerHighlighted;
@property (nonatomic, assign) BOOL interactive;
/// Where the icons of QLRAnimationStyleEdgeFly leave from, in the space this view
/// is drawn in: the point the finger went down at, in the trigger band. Other
/// styles ignore it.
@property (nonatomic, assign) CGPoint originPoint;

- (instancetype)initWithApps:(NSArray<QLRApp *> *)apps
                      layout:(QLRLayout)layout
              animationStyle:(QLRAnimationStyle)animationStyle
                   centerApp:(QLRApp *)centerApp;

/// Sets the reveal, redrawing everything that depends on it.
- (void)setProgress:(CGFloat)progress;

/// Animates the reveal to a value, for the auto open and the auto close.
- (void)animateProgressTo:(CGFloat)progress duration:(NSTimeInterval)duration completion:(void (^)(void))completion;

/// The item under a point, or -1. Used while a finger drags over the rings.
- (NSInteger)indexForPoint:(CGPoint)point;

/// Whether a point is on the middle button, whose app opens when a finger is
/// released there.
- (BOOL)isPointInCenter:(CGPoint)point;

/// Drops all targets and timers; call before removing the view.
- (void)invalidate;

@end
