// SPDX-License-Identifier: MIT
//
// The screen as the user holds it, and the map between it and a view that lives
// in SpringBoard's scene.
//
// SpringBoard's own scene never turns — its bounds stay 430 x 932 whatever the
// device does — while the screen's coordinate space does. So anything the tweak
// draws in the user's own space (the activation band, the menu, the search
// panel) is measured and placed in display space, and the one view that holds it
// is turned by the inverse of the map that view reports into the screen.
#pragma once

#import <UIKit/UIKit.h>

/// The display's bounds in the orientation the device is held.
CGRect QLRDisplayBounds(void);

/// Whether that display is wider than it is tall.
BOOL QLRDisplayIsLandscape(void);

/// One view's map into the screen's space: the view is asked to carry three of
/// its own points there, and the map through those three answers is what the
/// rest of the view means by "the screen".
CGAffineTransform QLRViewToScreenTransform(UIView *view);

/// The map that carries display space into the space a view is drawn in: the
/// inverse of how that view reaches the screen. Measured off the view itself —
/// no other window's answer is consulted, since a window's map is its own
/// business and the one that matters here is the one the content is drawn in.
CGAffineTransform QLRDisplayToViewTransform(UIView *view, CGRect display);