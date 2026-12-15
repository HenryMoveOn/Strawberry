// SPDX-License-Identifier: MIT
//
// The pane's two app pickers, so the front page can name them as the
// controllers its link rows push, exactly as a Root.plist row names them.
#pragma once

#import "QLRTableController.h"

@interface QLRAppPickerController : QLRTableController
@end

/// The ring's apps, ticked in the order they will appear, stored as `items`.
@interface QLRItemsPickerController : QLRAppPickerController
@end

/// The one app in the middle of the ring, stored as `centerBundleID`.
@interface QLRCenterPickerController : QLRAppPickerController
@end

/// A panel's own items, stored as `panel1Items` … `panel3Items`: the same list,
/// the same order and the same 68 tiles as the ring, one page per panel. A class
/// per panel, because a pane row names the page it pushes by class.
@interface QLRPanel1PickerController : QLRItemsPickerController
@end

@interface QLRPanel2PickerController : QLRItemsPickerController
@end

@interface QLRPanel3PickerController : QLRItemsPickerController
@end
