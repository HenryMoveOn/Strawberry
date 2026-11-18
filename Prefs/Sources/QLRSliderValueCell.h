// SPDX-License-Identifier: MIT
//
// A slider row that can also be typed into. The title and the slider stay where
// the framework puts them; the number the slider shows becomes a field, so a
// value that is hard to hit with a thumb — a width of 37, a height of 912 — is
// typed in directly instead of nudged into place point by point.
//
// The field keeps the slider and the preference in step: a whole number is
// clamped to the row's range and stored at once, a typed number shows as soon as
// Return is pressed.
#pragma once

#import <Preferences/PSListController.h>

/// The cell a slider row of this bundle is drawn in. The page fills it with
/// `configureWithValue:low:high:unit:changed:` every time the table asks for the
/// row, and the block runs when a number is typed in.
@interface QLRSliderValueCell : UITableViewCell <UITextFieldDelegate>

/// `unit` follows the number while the field is not being edited ("点",
/// "%", or empty); `changed` runs with the typed value already clamped.
- (void)configureWithValue:(double)value
                       low:(double)low
                      high:(double)high
                      unit:(NSString *)unit
                   changed:(void (^)(double value))changed;

@end
