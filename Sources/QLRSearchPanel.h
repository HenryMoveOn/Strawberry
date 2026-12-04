// SPDX-License-Identifier: MIT
//
// The search pad the menu opens when its 「搜索台」 tile is chosen: a text field
// and a list of every installed app, filtered as you type; tapping one opens it.
//
// It lives in a window of its own, not in the menu's: the menu window refuses
// every touch on purpose (it must never stand between the user and the app in
// front), so a field that has to type needs a window that does take touches and
// can become key for the keyboard.
#pragma once

#import <UIKit/UIKit.h>

@class QLRSearchPanel;

@protocol QLRSearchPanelDelegate <NSObject>
/// The user picked this app: the panel has already closed itself.
- (void)searchPanel:(QLRSearchPanel *)panel didChooseBundleID:(NSString *)bundleID;
/// The user tapped outside the card (or pressed the field's return key with
/// nothing matching): the panel has already closed itself.
- (void)searchPanelDidRequestDismiss:(QLRSearchPanel *)panel;
@end

@interface QLRSearchPanel : NSObject
@property (nonatomic, weak) id<QLRSearchPanelDelegate> delegate;
/// The display size the panel was laid out for. A different answer means the
/// device has turned and the panel has to come down rather than sit crooked.
@property (nonatomic, readonly) CGSize displaySize;
+ (instancetype)presentInScene:(UIWindowScene *)scene;
- (void)dismiss;
@end