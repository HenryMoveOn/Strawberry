// SPDX-License-Identifier: MIT
//
// Installed applications, their icons and opening one. LaunchServices is
// reached through the Objective-C runtime, so the tweak links nothing private.
#pragma once

#import <UIKit/UIKit.h>

@interface QLRApp : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *name;
/// Set for a user-created URL tile. `bundleID` is its stable `url:<id>` entry.
@property (nonatomic, copy) NSString *urlString;
/// Set for a built-in action (Control Center, Bluetooth and the like) instead
/// of an app: the menu lets one be picked wherever an app can, and choosing it
/// runs that action rather than opening anything.
@property (nonatomic, copy) NSString *actionID;
/// Set for one of the three panels. `bundleID` is its `panel:<n>` entry and the
/// menu opens that panel's own ring instead of launching anything.
@property (nonatomic, assign) NSInteger panelNumber;
/// Set for an app shortcut: the app's own shortcut type (an
/// `SBSApplicationShortcutItem` type). `bundleID` is its
/// `shortcut:<app bundle id>:<type>` entry.
@property (nonatomic, copy) NSString *shortcutID;
@end

/// Every built-in action is stored under this prefix, so one `items` entry can
/// say whether it names an app or something SpringBoard does.
extern NSString *const QLRActionPrefix;

/// Every custom URL is stored under this prefix; the suffix is a UUID whose
/// record lives in the `urlItems` preference key.
extern NSString *const QLRURLPrefix;

/// Every panel is stored under this prefix: `panel:1`, `panel:2`, `panel:3`.
extern NSString *const QLRPanelPrefix;

/// Every app shortcut is stored under this prefix. A native one is
/// `shortcut:<app bundle id>:<type>`, the app's own shortcut as the home screen
/// offers it; an entry of the first version, `shortcut:<id>`, names one of the
/// URL schemes it shipped with and keeps working.
extern NSString *const QLRShortcutPrefix;

/// How many panels the ring offers.
#define QLRPanelCount 3

BOOL QLRIsActionBundleID(NSString *bundleID);
/// Whether an entry names one of the three panels.
BOOL QLRIsPanelBundleID(NSString *bundleID);
/// 1 to QLRPanelCount for a panel entry, 0 for anything else.
NSInteger QLRPanelNumberForEntry(NSString *entry);
/// Whether an entry names an app shortcut (native or a first-version one).
BOOL QLRIsShortcutBundleID(NSString *bundleID);
/// The three panel tiles, in order, for the picker and the ring.
NSArray<QLRApp *> *QLRPanels(void);
/// The apps that carry shortcuts of their own, by name: what the pane's two-step
/// picker lists first. Read from the cache SpringBoard keeps, since the pane's
/// own process has no application list of SpringBoard's kind.
NSArray<QLRApp *> *QLRShortcutApps(void);
/// One app's shortcuts, in the order the app itself lists them.
NSArray<QLRApp *> *QLRShortcutsForBundleID(NSString *bundleID);
/// The type of a native shortcut entry (`shortcut:<bundle>:<type>`), nil for an
/// app and for a first-version entry.
NSString *QLRShortcutTypeForEntry(NSString *entry);
/// The app a native shortcut entry belongs to, nil for anything else.
NSString *QLRShortcutBundleIDForEntry(NSString *entry);
/// The name the cache holds for a native shortcut entry, so a tile is named
/// even before the app is asked again. Nil when the entry is not cached.
NSString *QLRShortcutTitleForEntry(NSString *entry);
/// SpringBoard only, main thread: asks every installed app for its shortcuts
/// and stores the answer in the preferences domain for the pane to read, then
/// posts the notification the pane listens for. Without it the pane's two-step
/// picker has nothing to list.
void QLRRefreshShortcutCache(void);
/// The notification SpringBoard posts after filling that cache, and the pane
/// posts to ask for one.
NSString *QLRShortcutsChangedNotificationString(void);
/// The notification the pane posts to ask SpringBoard for a fresh cache; the
/// answer comes back on `QLRShortcutsChangedNotificationString`.
NSString *QLRShortcutsRefreshNotificationString(void);
/// Runs a shortcut entry as the app registered it. SpringBoard only, main
/// thread, and only while the device is unlocked; answers NO when the app or the
/// shortcut is gone, or when SpringBoard's own caller is missing.
BOOL QLRActivateShortcutEntry(NSString *entry);
/// The URL a first-version shortcut entry opens, or nil for a native one.
NSString *QLRURLStringForShortcutEntry(NSString *entry);
/// The URL any entry opens when it has one: a custom URL tile's address or a
/// built-in shortcut's scheme. Nil for apps, actions and panels.
NSString *QLRURLStringForEntry(NSString *entry);
/// Whether an entry names one of the user-created URL tiles.
BOOL QLRIsURLBundleID(NSString *bundleID);
/// The URL tiles available to the picker, in the order they were added.
NSArray<QLRApp *> *QLRURLItems(void);
/// The address stored for a URL entry, or nil when its record is gone/invalid.
NSString *QLRURLStringForStoredEntry(NSString *entry);
/// Trims and validates an absolute URL; web URLs require a host. The returned
/// string is escaped by NSURLComponents, so Unicode names survive intact.
NSString *QLRValidatedURLString(NSString *string);

/// Whether this entry is the search pad (`action:search`) rather than a system
/// action: the host opens the pad instead of calling QLRPerformAction.
BOOL QLRIsSearchActionBundleID(NSString *bundleID);

/// The built-in actions, in the order the pane lists them.
NSArray<QLRApp *> *QLRSystemActions(void);

/// The app or the action a stored entry names. Never nil for a non-empty entry:
/// an app that is gone comes back as a tile with its bundle id as the name.
QLRApp *QLRAppForStoredEntry(NSString *entry);

/// Runs a built-in action by its bundle id (`action:bluetooth`). Main thread
/// only. Returns NO when the system refused or the action could not be reached,
/// and logs why.
BOOL QLRPerformAction(NSString *bundleID);

/// Wi-Fi's power state, read the way SpringBoard reads it (SBWiFiManager's own
/// `isPowered`, then the MobileWiFi client as a second opinion). NO when
/// neither could answer, in which case nothing is written to `outValue`.
BOOL QLRWiFiPowerState(BOOL *outValue);

/// Turns Wi-Fi on or off and waits for the radio to agree, trying
/// SBWiFiManager's two setters, the MobileWiFi client and CoreWiFi's
/// CWFInterface in that order. Off the main thread only: it sleeps between
/// polls. Answers NO when no call could be made at all; `viaOut` names the call
/// that moved the radio and `confirmedOut` says whether the readback agreed.
BOOL QLRWiFiSetPower(BOOL wanted, NSString **viaOut, BOOL *confirmedOut);

/// User applications, sorted by name. Empty when LaunchServices is missing.
/// The list is kept for half a minute, so calling it repeatedly while a page
/// builds costs one LaunchServices lookup rather than one per call.
NSArray<QLRApp *> *QLRInstalledApps(void);

/// Builds that list off the main thread when it is not there yet: call it as
/// soon as a page that will need the list appears, so the page that shows it
/// does not wait for LaunchServices.
void QLRPreloadInstalledApps(void);

/// The application with that bundle id, or nil when it is not installed.
QLRApp *QLRAppWithBundleID(NSString *bundleID);

/// The app's icon, or a generated tile with its initial when the icon service
/// cannot answer. Cached by bundle id.
UIImage *QLRIconForBundleID(NSString *bundleID, CGFloat size);

/// The icon as the menu draws it: rounded corners and a soft shadow baked into
/// the image, which costs one render instead of a masked layer and a live
/// shadow path per frame. The image is `size` points of icon plus a margin, so
/// it is centred on the icon; cached by bundle id and size.
UIImage *QLRDisplayIconForBundleID(NSString *bundleID, CGFloat size);

/// Warms the app list and the icons the menu will show, off the main thread,
/// so a gesture never pays for a LaunchServices lookup or an icon render.
void QLRWarmAppCache(CGFloat iconSize);

/// The user apps from the cache QLRWarmAppCache fills, or what it can read
/// when that has not run yet. Cheap: safe to call on the main thread.
NSArray<QLRApp *> *QLRCachedUserApps(void);

/// Asks LaunchServices to open the app. Returns NO when it was refused.
///
/// Never call it on SpringBoard's main thread: the call only returns once the
/// app is in front, and getting it there is work the main thread has to do, so
/// from there SpringBoard would be waiting for itself — the whole system
/// freezes until the launch request times out. QLRHost opens apps on a queue of
/// its own for that reason.
BOOL QLROpenBundleID(NSString *bundleID);

/// SpringBoard's own launcher, the fallback for a bundle id LaunchServices
/// refuses. Main thread only, and only worth calling when QLROpenBundleID said
/// NO: it blocks for as long as the app takes to come up.
BOOL QLROpenBundleIDFromSpringBoard(NSString *bundleID);

/// Opens a configured URL from SpringBoard without waiting for the destination
/// application. Main thread only, like other UI work in the host.
BOOL QLROpenURLString(NSString *urlString);