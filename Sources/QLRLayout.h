// SPDX-License-Identifier: MIT
//
// The radial menu's geometry. Pure numbers: no views, no screen, no UIKit
// statics, so the same layout can be checked off the device.
//
// The disc sits in the middle of the overlay in both orientations. A ring of a
// few apps is small, and pressed against the edge it was both half out of the
// thumb's reach and crowded by the screen edge; in the middle the finger has
// the whole ring around it. The geometry comes from the bounds the overlay is
// laid out in, never from a screen size or from the safe-area insets, which is
// what would put a landscape disc off centre.
#pragma once

#import <UIKit/UIKit.h>

#import "QLRSettings.h"

#define QLRLayoutMaxItems QLRMenuMaxItems
#define QLRLayoutMaxRings 6

typedef struct {
    CGPoint center;                             // disc centre, in the overlay's coordinates
    NSInteger count;                            // items placed
    CGFloat iconSize;                           // side of one icon, after fitting
    CGFloat centerRadius;                       // radius of the centre button, and of its tap target
    CGFloat maxRadius;                          // radius of the disc, i.e. icon edge at its outermost
    NSInteger ringCount;
    CGFloat ringRadii[QLRLayoutMaxRings];       // ring radii, innermost first
    NSInteger ringCounts[QLRLayoutMaxRings];    // items on that ring
    CGFloat angles[QLRLayoutMaxItems];          // final angle of each item, radians
    CGFloat radii[QLRLayoutMaxItems];           // final distance of each item from the centre
} QLRLayout;

/// Fits `count` items into `bounds`, centred on it, shrinking the icons until
/// the disc fits inside the shorter side.
QLRLayout QLRMakeLayout(CGSize bounds,
                        NSInteger count,
                        CGFloat preferredIconSize,
                        CGFloat preferredGap);

/// The point an item's icon centre rests at when the menu is fully unfurled.
CGPoint QLRLayoutItemPoint(QLRLayout layout, NSInteger index);
