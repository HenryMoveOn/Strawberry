// SPDX-License-Identifier: MIT
//
// The pane's two app pickers, so the front page can name them as the
// controllers its link rows push, exactly as a Root.plist row names them.
#pragma once

#import <Preferences/PSListController.h>

@interface QLRAppPickerController : PSListController
@end

/// The ring's apps, ticked in the order they will appear, stored as `items`.
@interface QLRItemsPickerController : QLRAppPickerController
@end

/// The one app in the middle of the ring, stored as `centerBundleID`.
@interface QLRCenterPickerController : QLRAppPickerController
@end
