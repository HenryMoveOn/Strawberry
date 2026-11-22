// SPDX-License-Identifier: MIT
//
// The back swipe: SpringBoard has no "go back" to hand an app, so one is played
// into the HID event system instead — a left-edge swipe, the gesture every app
// that owns a navigation stack already answers.
#pragma once

#import <CoreGraphics/CoreGraphics.h>

/// Whether the private IOKit calls a swipe needs are all present.
BOOL QLRBackAvailable(void);

/// Plays a left-edge swipe from `start` to `end`. Both are points in the space
/// SpringBoard's own scene is laid out in — the one that is never turned — and
/// `size` is that scene's size, which the coordinate convention the event system
/// expects is measured in. The swipe runs on its own queue and takes about a
/// quarter of a second; a swipe already playing swallows the next one. Returns
/// NO when the calls are missing, so the caller can say so once.
BOOL QLRBackPerform(CGPoint start, CGPoint end, CGSize size);