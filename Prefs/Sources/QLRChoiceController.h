// SPDX-License-Identifier: MIT
//
// A page of options for one value of the domain: the one that is stored is
// ticked, tapping another stores it and goes back. The options themselves come
// from QLRChoices, so the page never repeats what the front page's row says.
//
// The page draws its own rows. That is what lets each option carry the line
// under its title that says what it does, and the tick that says it is the one
// in use — the framework's cell classes show neither.
#pragma once

#import <Preferences/PSListController.h>

@interface QLRChoiceController : PSListController
/// The domain key the page reads and writes. Every subclass names one.
- (NSString *)domainKey;
@end

@interface QLRSideChoiceController : QLRChoiceController
@end

@interface QLRTriggerWidthChoiceController : QLRChoiceController
@end

@interface QLRTopInsetChoiceController : QLRChoiceController
@end

@interface QLRBottomInsetChoiceController : QLRChoiceController
@end

@interface QLRIconSizeChoiceController : QLRChoiceController
@end

@interface QLRRingGapChoiceController : QLRChoiceController
@end

@interface QLRAnimationChoiceController : QLRChoiceController
@end
