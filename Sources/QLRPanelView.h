// SPDX-License-Identifier: MIT
//
// The card a `panel:<n>` tile opens: the middle of the screen, so a panel reads
// as a place of its own rather than as a second ring. Every entry of the panel
// is one icon with its name under it — shortcuts of one app all share that
// app's icon, and the name is the only thing that tells them apart.
//
// A tap on an entry picks it, a tap on anything else closes the card. It lives
// on a window of its own, built like the search pad's: the scene's portrait
// rectangle with the card laid out in the display's space inside a container
// turned by the display map's inverse, so the card is upright in either
// orientation.
#pragma once

#import <UIKit/UIKit.h>

#import "QLRApps.h"

@class QLRPanelView;

@protocol QLRPanelViewDelegate <NSObject>
- (void)panelView:(QLRPanelView *)panelView didChooseEntry:(NSString *)entry index:(NSInteger)index;
- (void)panelViewDidRequestDismiss:(QLRPanelView *)panelView;
@end

@interface QLRPanelView : NSObject

@property (nonatomic, weak) id<QLRPanelViewDelegate> delegate;
/// The display rectangle the card was laid out for.
@property (nonatomic, readonly) CGRect display;

/// Opens the card for `entry` (`panel:1` … `panel:3`), named `title`, listing
/// `apps` in the order they were stored. Nil when there is no display to lay it
/// out in.
+ (instancetype)presentInScene:(UIWindowScene *)scene
                         entry:(NSString *)entry
                         title:(NSString *)title
                          apps:(NSArray<QLRApp *> *)apps;

- (void)dismissAnimated:(BOOL)animated;

- (CGSize)displaySize;

@end
