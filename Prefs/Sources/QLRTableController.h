// SPDX-License-Identifier: MIT
//
// The base every page of this bundle is built on. All three pages answer
// `specifiers` with rows they make in code, and `PSListController` only fills
// its own section bookkeeping when it loads a plist — so a page that builds its
// rows is asked for the wrong number of them, and a row lookup lands on the
// wrong specifier. This base answers the table's questions from the page's own
// specifiers, and pushes or performs what a row names, leaving the drawing of
// a row the page does not draw to the framework.
#pragma once

#import <Preferences/PSListController.h>

/// A row's value: the page this controller pushes when that row is tapped.
extern NSString *const QLRRowDetailKey;
/// A row's value: the selector name this controller sends to the row's target
/// when that row is tapped.
extern NSString *const QLRRowActionKey;

@interface QLRTableController : PSListController

/// The rows the page builds, and the one at a row number (nil when there is
/// none).
- (NSArray *)specifiers;
- (PSSpecifier *)specifierAtRow:(NSInteger)row;

/// The rows a page wants in place before the table is told to draw them again,
/// nil for a page that builds them when asked. A reload with nothing behind it
/// lets the framework's own section bookkeeping fall behind the page's, which is
/// what makes a lookup land on the wrong specifier.
- (NSMutableArray *)buildSpecifiers;

/// The cell for one of the page's own rows, or nil when the framework draws it.
- (UITableViewCell *)cellForRow:(NSInteger)row inTable:(UITableView *)tableView;

/// The height of one of the page's own rows; -1 is the plain row height.
- (CGFloat)heightForRow:(NSInteger)row;

/// A switch row's value, and what flipping its switch stores. The base keeps the
/// value in the domain under the row's `qlrKey` (with `qlrFallback` when nothing
/// is stored); a page that keeps its own selection answers instead.
- (BOOL)valueForSwitchRow:(PSSpecifier *)specifier;
- (void)setValue:(BOOL)value forSwitchRow:(PSSpecifier *)specifier;

/// A tap on a row that names no page and no action: YES when the page took it.
- (BOOL)selectRow:(NSInteger)row inTable:(UITableView *)tableView;

/// The table the framework keeps, found by shape: the public header names
/// neither the table nor a property holding it.
- (UITableView *)table;

@end
