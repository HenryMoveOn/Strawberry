// SPDX-License-Identifier: MIT
//
// Opening an app inside PullOver X's floating panel instead of full screen.
//
// PullOver X (com.mlgm.pulloverx, the fork with POXExternalAPI) loads its own
// tweak into SpringBoard and exports a small Objective-C API for other tweaks
// that live there too. Nothing is linked: the class is looked up by name, so
// this build runs unchanged on a device without PullOver and simply says so.
//
// The API is main-thread work of its own: asked from another thread it hops to
// the main thread itself, and its completion runs there too, possibly seconds
// later (it waits for the hosted window to become visible). It never blocks,
// which is why this is safe from the menu's launch queue.
#pragma once

#import <Foundation/Foundation.h>

/// YES when PullOver X is installed and its external API answers.
BOOL QLRPullOverAvailable(void);

/// Asks PullOver to host `bundleID` in its panel. `completion` is called once,
/// on the main thread, with YES when the app is up inside the panel and NO when
/// PullOver refused or timed out — the caller then opens the app itself.
///
/// Returns NO, without calling `completion`, when there is no PullOver to ask;
/// the caller opens the app itself in that case too.
BOOL QLRPullOverOpenBundleID(NSString *bundleID, void (^completion)(BOOL hosted));
