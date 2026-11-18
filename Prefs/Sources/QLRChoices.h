// SPDX-License-Identifier: MIT
//
// What the pane offers for each value it stores: the options of a choice page,
// how a stored value is named, and what the page says about it. The front page,
// whose rows carry the current choice, and the choice pages both read it here,
// so an option is described in one place and the two can never disagree.
//
// Nothing here shows a raw number: every option has a name a reader
// understands, with the value it stores kept to itself.
#pragma once

#import <Foundation/Foundation.h>

/// One option. `QLRChoiceValueKey` is what the domain stores (NSNumber or
/// NSString), `QLRChoiceTitleKey` the row's text, `QLRChoiceNoteKey` the line
/// under it.
extern NSString *const QLRChoiceValueKey;
extern NSString *const QLRChoiceTitleKey;
extern NSString *const QLRChoiceNoteKey;

/// The heading of the value's page, e.g. 图标大小.
NSString *QLRChoicePageTitle(NSString *key);
/// The sentence under the page's rows: what the value does at all.
NSString *QLRChoicePageNote(NSString *key);
/// The options, in the order the page lists them.
NSArray<NSDictionary *> *QLRChoiceOptions(NSString *key);

/// The value the domain holds for `key`; the one the tweak falls back to when
/// nothing is stored. Never nil for a key this pane offers.
id QLRChoiceCurrentValue(NSString *key);
/// How the current value reads: the option's title, or 自定义（…） for a value
/// the page does not offer — one written by an older version, or by `icli`.
NSString *QLRChoiceCurrentTitle(NSString *key);
/// YES when a stored value is the option's own.
BOOL QLRChoiceValueMatches(id optionValue, id storedValue);

/// A key of the com.moveon.radial domain, nil when it was never set.
id QLRDomainValue(NSString *key);
/// Stores a key (nil removes it), then posts the Darwin notification the tweak
/// listens for and rereads the settings this bundle itself uses.
void QLRDomainSetValue(NSString *key, id value);
