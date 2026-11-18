// SPDX-License-Identifier: MIT
//
// ProMotion inside SpringBoard. A display link only gets frames faster than
// 60 Hz in a process whose Info.plist carries CADisableMinimumFrameDurationOnPhone,
// and SpringBoard's does not; `preferredFrameRateRange` alone is honoured up to
// 60 there, which is the 16.7 ms a frame the reveal was measured at.
//
// The key is answered for SpringBoard's own bundle instead, through the two
// lookups CoreFoundation and Foundation offer for it. The plist on disk is left
// untouched: it is a sealed system volume, and nothing here writes to it.
#pragma once

#import <Foundation/Foundation.h>

/// Installs the lookups. Called from the constructor, before SpringBoard is up,
/// because the value is read once and then cached by whoever asks first.
void QLRFrameRatePrepare(void);

/// How many times the lookups above were asked for the key. 0 after the menu has
/// been opened says CoreAnimation reads the plist another way, and the reveal
/// stays at 60 Hz whatever this file does.
unsigned long QLRFrameRatePlistAsks(void);
