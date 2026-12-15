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
@interface QLRPanelPickerController : QLRItemsPickerController
/// 1, 2 or 3: the panel this page ticks.
- (NSInteger)panelNumber;
@end

@interface QLRPanel1PickerController : QLRPanelPickerController
@end

@interface QLRPanel2PickerController : QLRPanelPickerController
@end

@interface QLRPanel3PickerController : QLRPanelPickerController
@end

/// The two-step shortcut picker: the first page lists the apps that have
/// shortcuts of their own, tapping one lists that app's shortcuts, and a tick
/// stores `shortcut:<bundle id>:<type>` in the same key the page it was pushed
/// from writes — the ring's `items`, or a panel's — so a shortcut is chosen
/// wherever an app can be.
@interface QLRShortcutPickerController : QLRTableController
/// The domain key the ticks go to: the key of the page that pushes this one.
- (void)setSelectionKey:(NSString *)selectionKey;
@end
