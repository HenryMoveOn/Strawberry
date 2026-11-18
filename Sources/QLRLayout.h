// SPDX-License-Identifier: MIT
//
// The radial menu's geometry. Pure numbers: no views, no screen, no UIKit
// statics, so the same layout can be checked off the device.
//
// The disc is tangent to the activated screen edge: its centre sits one outer
// radius in from that edge. That keeps the circle against the very edge in
// both orientations, which is what a landscape offset breaks when the geometry
// comes from a portrait-sized screen or from the safe-area insets.
#pragma once

#import <UIKit/UIKit.h>

#import "QLRSettings.h"

#define QLRLayoutMaxItems QLRMenuMaxItems
#define QLRLayoutMaxRings 6

typedef struct {
    CGPoint center;                             // disc centre, in the overlay's coordinates
    NSInteger count;                            // items placed
    CGFloat iconSize;                           // side of one icon, after fitting
    CGFloat centerRadius;                       // radius of the centre button
    CGFloat maxRadius;                          // radius of the disc, i.e. icon edge at its outermost
    NSInteger ringCount;
    CGFloat ringRadii[QLRLayoutMaxRings];       // ring radii, innermost first
    NSInteger ringCounts[QLRLayoutMaxRings];    // items on that ring
    CGFloat angles[QLRLayoutMaxItems];          // final angle of each item, radians
    CGFloat radii[QLRLayoutMaxItems];           // final distance of each item from the centre
} QLRLayout;

/// Fits `count` items into `bounds`, anchored at the left or right edge and at
/// `anchorY`, shrinking the icons until the disc fits inside the shorter side.
QLRLayout QLRMakeLayout(CGSize bounds,
                        BOOL leftSide,
                        CGFloat anchorY,
                        NSInteger count,
                        CGFloat preferredIconSize,
                        CGFloat preferredGap);

/// The point an item's icon centre rests at when the menu is fully unfurled.
CGPoint QLRLayoutItemPoint(QLRLayout layout, NSInteger index);
