// SPDX-License-Identifier: MIT
//
// The arrow a back swipe shows while it is only a pull: a capsule hugging the
// edge the finger came from, with a chevron pointing the way it has to go.
#pragma once

#import <UIKit/UIKit.h>

@interface QLRBackView : UIView

/// `progress` runs from 0 at the edge to 1 once the pull is long enough to read
/// as deliberate; `point` is the finger in this view's space, which is the
/// display, so the arrow follows the finger's height down the edge. `armed`
/// says the release would already count, and brightens the arrow to say so.
- (void)updateWithProgress:(CGFloat)progress
                     point:(CGPoint)point
                  fromLeft:(BOOL)left
                     armed:(BOOL)armed;

/// Takes the arrow away without animating: the pull ended, or became the menu.
- (void)reset;

@end