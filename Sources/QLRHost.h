// SPDX-License-Identifier: MIT
//
// The host lives in SpringBoard: it keeps a slim activation band against one
// screen edge, unfurls the radial menu under the finger that drags inward from
// it, and opens the app the finger is released on.
#pragma once

#import <UIKit/UIKit.h>

@interface QLRHost : NSObject

+ (instancetype)sharedHost;

/// Starts watching for the gesture and keeps the activation band attached to
/// the current window scene. Safe to call more than once.
- (void)start;

@end
