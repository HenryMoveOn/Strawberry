// SPDX-License-Identifier: MIT
#import <UIKit/UIKit.h>

/// TEMPORARY (remove before shipping): writes what the display, the scene and
/// the gesture report into one small file, so a case that cannot be reasoned
/// about away from the device can be measured on it. iOS keeps no log history,
/// so this is the only way to read a state that has already happened.
void QLRDiagRecord(NSString *event, NSString *detail);

/// `430x932@0,0`, for the numbers handed to QLRDiagRecord.
NSString *QLRDiagRectText(CGRect rect);

/// TEMPORARY (remove before shipping): a black tile with big white text, put at
/// a known place in display space so a screen read can tell where things really
/// came out when the view hierarchy and the drawing disagree.
UIView *QLRDiagProbe(CGRect frame, NSString *text);

/// TEMPORARY (remove before shipping): true while `qlr-probe` sits next to this
/// file in caches, which is what makes the marker layer appear at all.
BOOL QLRDiagProbeShown(void);

/// TEMPORARY (remove before shipping): lays five named markers at the edges and
/// the middle of `bounds` (display space) inside `container`, or takes them away.
void QLRDiagLayProbes(UIView *container, CGRect bounds);

/// TEMPORARY (remove before shipping): writes each marker's frame in the
/// container, in its window and on the layer chain, so the numbers can be
/// compared with where the eye found the marker.
void QLRDiagLogProbes(UIView *container, UIView *window);
