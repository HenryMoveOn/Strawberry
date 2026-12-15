// SPDX-License-Identifier: MIT
#import "QLRApps.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <os/log.h>
#import <unistd.h>

#import "QLRLayout.h"
#import "QLRSettings.h"

// Defined with the built-in actions further down; the icon path needs it here
// so an action tile goes through the same baking as an app icon.
static UIImage *QLRActionIcon(NSString *bundleID, CGFloat side);

static os_log_t QLRActionLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "radial.action");
    });
    return log;
}

@implementation QLRApp
@end

static Class QLRWorkspaceClass(void) {
    static Class workspace;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        workspace = objc_getClass("LSApplicationWorkspace");
        if (workspace != Nil) {
            return;
        }
        static const char *candidates[] = {
            "/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices",
            "/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices",
            "/System/Library/PrivateFrameworks/LaunchServices.framework/LaunchServices",
        };
        for (size_t index = 0; index < sizeof(candidates) / sizeof(candidates[0]); index++) {
            void *handle = dlopen(candidates[index], RTLD_NOW);
            if (handle == NULL) {
                continue;
            }
            workspace = objc_getClass("LSApplicationWorkspace");
            if (workspace != Nil) {
                return;
            }
        }
    });
    return workspace;
}

static id QLRWorkspace(void) {
    Class workspaceClass = QLRWorkspaceClass();
    if (workspaceClass == Nil) {
        return nil;
    }
    SEL selector = NSSelectorFromString(@"defaultWorkspace");
    if (![workspaceClass respondsToSelector:selector]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(workspaceClass, selector);
}

static NSArray *QLRInstalledProxies(void) {
    id workspace = QLRWorkspace();
    if (workspace == nil) {
        return @[];
    }
    SEL selector = NSSelectorFromString(@"allInstalledApplications");
    if (![workspace respondsToSelector:selector]) {
        return @[];
    }
    id applications = ((id (*)(id, SEL))objc_msgSend)(workspace, selector);
    return [applications isKindOfClass:[NSArray class]] ? applications : @[];
}

static NSString *QLRProxyString(id proxy, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (proxy == nil || ![proxy respondsToSelector:selector]) {
        return nil;
    }
    id value = ((id (*)(id, SEL))objc_msgSend)(proxy, selector);
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

/// Whether the system puts a tile for this bundle on the home screen. The ones
/// it does not are the services behind other apps' screens (view controllers,
/// remote UI, the in-call screen): LaunchServices tags those "hidden", and a
/// quick menu has nothing to open there. System apps proper — 备忘录, 计算器,
/// Safari — are not hidden, so they belong in the list as much as App Store ones.
static BOOL QLRProxyIsTileWorthy(id proxy) {
    NSString *bundleID = QLRProxyString(proxy, @"bundleIdentifier");
    if (bundleID.length == 0) {
        return NO;
    }
    // SpringBoard is the process this tweak runs inside, the pane opens in
    // Settings, and `com.apple.webapp` is the empty shell behind a web clip.
    static NSArray<NSString *> *blocked;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        blocked = @[ @"com.apple.springboard", @"com.apple.webapp", @"com.moveon.radial" ];
    });
    if ([blocked containsObject:bundleID]) {
        return NO;
    }
    SEL tagsSelector = NSSelectorFromString(@"appTags");
    if (![proxy respondsToSelector:tagsSelector]) {
        return YES;
    }
    NSArray *tags = ((id (*)(id, SEL))objc_msgSend)(proxy, tagsSelector);
    if (![tags isKindOfClass:[NSArray class]]) {
        return YES;
    }
    for (id tag in tags) {
        if ([tag isKindOfClass:[NSString class]] && [tag isEqualToString:@"hidden"]) {
            return NO;
        }
    }
    return YES;
}

static id QLRCacheLock(void) {
    static id lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lock = [[NSObject alloc] init];
    });
    return lock;
}

// One LaunchServices round trip is what this list costs — a couple of hundred
// milliseconds on a device with a few hundred bundles, measured on the phone —
// and a page asks for it several times while it builds: the labels, the rows,
// the rows again after a tick, and once per stored entry. A short cache makes
// that one lookup; an app installed meanwhile shows up as soon as it ages out.
static const CFTimeInterval QLRAppsCacheLifetime = 30.0;
static NSArray<QLRApp *> *gAppsList;
static NSDictionary<NSString *, QLRApp *> *gAppsByBundleID;
static CFAbsoluteTime gAppsListBuilt;

/// The cached list while it is still fresh, otherwise nil.
static NSArray<QLRApp *> *QLRFreshAppList(void) {
    @synchronized (QLRCacheLock()) {
        if (gAppsList != nil && CFAbsoluteTimeGetCurrent() - gAppsListBuilt < QLRAppsCacheLifetime) {
            return gAppsList;
        }
    }
    return nil;
}

static void QLRStoreAppList(NSArray<QLRApp *> *apps) {
    NSMutableDictionary<NSString *, QLRApp *> *byBundleID = [NSMutableDictionary dictionaryWithCapacity:apps.count];
    for (QLRApp *app in apps) {
        if (app.bundleID.length > 0) {
            byBundleID[app.bundleID] = app;
        }
    }
    @synchronized (QLRCacheLock()) {
        gAppsList = [apps copy];
        gAppsByBundleID = byBundleID;
        gAppsListBuilt = CFAbsoluteTimeGetCurrent();
    }
}

/// A couple of apps are known here by a Chinese name while LaunchServices
/// answers in the device's own language — "Shortcuts" on an English device is
/// the app this pane's reader looks for as 快捷指令. The row then carries both,
/// so it is found under either name in the search field while the list still
/// sorts by the name the system uses.
static NSString *QLRDisplayName(NSString *name, NSString *bundleID) {
    static NSDictionary<NSString *, NSString *> *aliases;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        aliases = @{ @"com.apple.shortcuts": @"快捷指令" };
    });
    NSString *alias = aliases[bundleID];
    if (alias.length == 0 || name.length == 0 || [name containsString:alias]) {
        return name;
    }
    return [NSString stringWithFormat:@"%@（%@）", name, alias];
}

/// The list as LaunchServices answers right now.
static NSArray<QLRApp *> *QLRBuildAppList(void) {
    NSMutableArray<QLRApp *> *apps = [NSMutableArray array];
    for (id proxy in QLRInstalledProxies()) {
        if (!QLRProxyIsTileWorthy(proxy)) {
            continue;
        }
        NSString *bundleID = QLRProxyString(proxy, @"bundleIdentifier");
        QLRApp *app = [[QLRApp alloc] init];
        app.bundleID = bundleID;
        NSString *name = QLRProxyString(proxy, @"localizedName");
        app.name = name.length > 0 ? QLRDisplayName(name, bundleID)
                                   : (QLRProxyString(proxy, @"itemName") ?: bundleID);
        [apps addObject:app];
    }
    [apps sortUsingComparator:^NSComparisonResult(QLRApp *left, QLRApp *right) {
        return [left.name localizedStandardCompare:right.name];
    }];
    return apps;
}

NSArray<QLRApp *> *QLRInstalledApps(void) {
    NSArray<QLRApp *> *cached = QLRFreshAppList();
    if (cached != nil) {
        return cached;
    }
    NSArray<QLRApp *> *built = QLRBuildAppList();
    QLRStoreAppList(built);
    return built;
}

void QLRPreloadInstalledApps(void) {
    if (QLRFreshAppList() != nil) {
        return;
    }
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.strawberry.radial.apps", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(queue, ^{
        (void)QLRInstalledApps();
    });
}

QLRApp *QLRAppWithBundleID(NSString *bundleID) {
    if (bundleID.length == 0) {
        return nil;
    }
    // The picker asks this once per stored entry, so the answer comes from the
    // cached list: asking LaunchServices again for each one is what made the
    // page wait for a second.
    (void)QLRInstalledApps();  // builds the map when it is empty or stale
    QLRApp *found = nil;
    @synchronized (QLRCacheLock()) {
        found = gAppsByBundleID[bundleID];
    }
    if (found != nil) {
        QLRApp *app = [[QLRApp alloc] init];
        app.bundleID = found.bundleID;
        app.name = found.name;
        return app;
    }
    // Not installed any more, but the saved record still names it.
    QLRApp *app = [[QLRApp alloc] init];
    app.bundleID = bundleID;
    app.name = bundleID;
    return app;
}

static NSCache<NSString *, UIImage *> *QLRIconCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 320;
    });
    return cache;
}

static UIImage *QLRFallbackIcon(NSString *bundleID, CGFloat size) {
    CGFloat side = MAX(size, 16.0);
    UIColor *ground = [UIColor colorWithWhite:0.28 alpha:1.0];
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side) cornerRadius:side * 0.24];
        [ground setFill];
        [path fill];

        NSString *initial = bundleID.length > 0 ? [[bundleID substringToIndex:1] uppercaseString] : @"?";
        UIFont *font = [UIFont systemFontOfSize:side * 0.46 weight:UIFontWeightSemibold];
        NSDictionary *attributes = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: [UIColor whiteColor] };
        CGSize textSize = [initial sizeWithAttributes:attributes];
        [initial drawAtPoint:CGPointMake((side - textSize.width) / 2.0, (side - textSize.height) / 2.0)
              withAttributes:attributes];
    }];
}

static NSDictionary<NSString *, NSString *> *QLRURLRecordForStoredEntry(NSString *entry) {
    if (!QLRIsURLBundleID(entry)) {
        return nil;
    }
    NSString *identifier = [entry substringFromIndex:QLRURLPrefix.length];
    for (NSDictionary<NSString *, NSString *> *record in [QLRSettings shared].urlItems) {
        if ([record[@"id"] isEqualToString:identifier]) {
            return record;
        }
    }
    return nil;
}

static QLRApp *QLRAppForURLRecord(NSDictionary<NSString *, NSString *> *record) {
    if (record == nil) {
        return nil;
    }
    QLRApp *app = [[QLRApp alloc] init];
    app.bundleID = [QLRURLPrefix stringByAppendingString:record[@"id"]];
    app.name = record[@"name"];
    app.urlString = record[@"url"];
    return app;
}

static UIImage *QLRURLIcon(NSString *bundleID, CGFloat side);
static UIImage *QLRPanelIcon(NSString *bundleID, CGFloat side);
static UIImage *QLRShortcutIcon(NSString *bundleID, CGFloat side);
static NSDictionary<NSString *, NSString *> *QLRShortcutRecord(NSString *shortcutID);
static QLRApp *QLRShortcutApp(NSDictionary<NSString *, NSString *> *record);

UIImage *QLRIconForBundleID(NSString *bundleID, CGFloat size) {
    if (bundleID.length == 0) {
        return nil;
    }
    if (QLRIsActionBundleID(bundleID)) {
        return QLRActionIcon(bundleID, MAX(size, 24.0));
    }
    if (QLRIsURLBundleID(bundleID)) {
        return QLRURLIcon(bundleID, MAX(size, 24.0));
    }
    if (QLRIsPanelBundleID(bundleID)) {
        return QLRPanelIcon(bundleID, MAX(size, 24.0));
    }
    if (QLRIsShortcutBundleID(bundleID)) {
        return QLRShortcutIcon(bundleID, MAX(size, 24.0));
    }
    UIImage *cached = [QLRIconCache() objectForKey:bundleID];
    if (cached != nil) {
        return cached;
    }
    UIImage *icon = nil;
    static SEL iconSelector;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        iconSelector = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    });
    Class imageClass = [UIImage class];
    if (iconSelector != NULL && [imageClass respondsToSelector:iconSelector]) {
        id image = ((id (*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)(imageClass, iconSelector, bundleID, 2, 3.0);
        if ([image isKindOfClass:[UIImage class]]) {
            icon = image;
        }
    }
    if (icon == nil) {
        icon = QLRFallbackIcon(bundleID, MAX(size, 64.0));
    }
    if (icon != nil) {
        [QLRIconCache() setObject:icon forKey:bundleID];
    }
    return icon;
}

// The margin the baked icon keeps around itself for its shadow, in points.
static const CGFloat QLRDisplayIconPad = 6.0;

static NSString *QLRDisplayIconKey(NSString *bundleID, CGFloat size) {
    return [NSString stringWithFormat:@"%@#%.0f", bundleID, MAX(1.0, size)];
}

/// An icon on the shadowed, rounded plate the menu draws. One render per icon
/// and size, so a frame only ever has to move a picture.
static UIImage *QLRBakeDisplay(UIImage *icon, CGFloat iconSide) {
    if (icon == nil) {
        return nil;
    }
    CGFloat pad = QLRDisplayIconPad;
    CGFloat side = iconSide + pad * 2.0;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)
                                                                              format:format];
    UIImage *display = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef cg = context.CGContext;
        CGRect rect = CGRectMake(pad, pad, iconSide, iconSide);
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:iconSide * 0.235];
        CGContextSetShadowWithColor(cg, CGSizeMake(0, pad * 0.30), pad * 0.9,
                                    [UIColor colorWithWhite:0.0 alpha:0.38].CGColor);
        CGContextSetFillColorWithColor(cg, [UIColor blackColor].CGColor);
        CGContextAddPath(cg, path.CGPath);
        CGContextFillPath(cg);  // paints the shadow the icon then sits on
        CGContextSetShadowWithColor(cg, CGSizeZero, 0.0, NULL);
        CGContextSaveGState(cg);
        CGContextAddPath(cg, path.CGPath);
        CGContextClip(cg);
        [icon drawInRect:rect];
        CGContextRestoreGState(cg);
    }];
    return display;
}

UIImage *QLRDisplayIconForBundleID(NSString *bundleID, CGFloat size) {
    if (bundleID.length == 0) {
        return nil;
    }
    NSString *key = QLRDisplayIconKey(bundleID, size);
    UIImage *cached = [QLRIconCache() objectForKey:key];
    if (cached != nil) {
        return cached;
    }
    CGFloat iconSide = MAX(size, 24.0);
    UIImage *icon = QLRIconForBundleID(bundleID, iconSide);
    UIImage *display = QLRBakeDisplay(icon, iconSide);
    if (display != nil) {
        [QLRIconCache() setObject:display forKey:key];
    }
    return display;
}

static NSArray<QLRApp *> *gCachedApps;

void QLRWarmAppCache(CGFloat iconSize) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.strawberry.radial.warm", DISPATCH_QUEUE_SERIAL);
    });
    CGFloat size = MAX(24.0, iconSize);
    dispatch_async(queue, ^{
        NSArray<QLRApp *> *apps = QLRInstalledApps();
        @synchronized (QLRCacheLock()) {
            gCachedApps = apps;
        }
        // The baked icons take longest and the menu shows only a handful, so
        // only those are rendered ahead: the configured ones, or the same
        // fallback the host picks when nothing is configured.
        QLRSettings *settings = [QLRSettings shared];
        NSMutableArray<NSString *> *wanted = [NSMutableArray array];
        if (settings.itemBundleIDs.count > 0) {
            [wanted addObjectsFromArray:settings.itemBundleIDs];
        } else {
            NSInteger limit = MIN((NSInteger)apps.count, (NSInteger)QLRLayoutMaxItems);
            for (NSInteger index = 0; index < limit; index++) {
                [wanted addObject:apps[(NSUInteger)index].bundleID];
            }
        }
        if (settings.centerBundleID.length > 0) {
            [wanted addObject:settings.centerBundleID];
        }
        for (NSString *bundleID in wanted) {
            (void)QLRDisplayIconForBundleID(bundleID, size);
        }
    });
}

NSArray<QLRApp *> *QLRCachedUserApps(void) {
    NSArray<QLRApp *> *apps;
    @synchronized (QLRCacheLock()) {
        apps = gCachedApps;
    }
    if (apps != nil) {
        return apps;
    }
    return QLRInstalledApps();
}

BOOL QLROpenBundleID(NSString *bundleID) {
    if (bundleID.length == 0) {
        return NO;
    }
    id workspace = QLRWorkspace();
    SEL openSelector = NSSelectorFromString(@"openApplicationWithBundleID:");
    if (workspace != nil && [workspace respondsToSelector:openSelector]) {
        return ((BOOL (*)(id, SEL, NSString *))objc_msgSend)(workspace, openSelector, bundleID);
    }
    return NO;
}

BOOL QLROpenBundleIDFromSpringBoard(NSString *bundleID) {
    if (bundleID.length == 0) {
        return NO;
    }
    id application = [UIApplication sharedApplication];
    SEL launchSelector = NSSelectorFromString(@"launchApplicationWithIdentifier:suspended:");
    if ([application respondsToSelector:launchSelector]) {
        return ((BOOL (*)(id, SEL, NSString *, BOOL))objc_msgSend)(application, launchSelector, bundleID, NO);
    }
    return NO;
}

#pragma mark - Built-in actions

NSString *const QLRActionPrefix = @"action:";
NSString *const QLRURLPrefix = @"url:";

BOOL QLRIsURLBundleID(NSString *bundleID) {
    return bundleID.length > QLRURLPrefix.length && [bundleID hasPrefix:QLRURLPrefix];
}

NSArray<QLRApp *> *QLRURLItems(void) {
    NSMutableArray<QLRApp *> *apps = [NSMutableArray array];
    for (NSDictionary<NSString *, NSString *> *record in [QLRSettings shared].urlItems) {
        QLRApp *app = QLRAppForURLRecord(record);
        if (app != nil) {
            [apps addObject:app];
        }
    }
    return apps;
}

NSString *QLRValidatedURLString(NSString *string) {
    if (![string isKindOfClass:[NSString class]]) {
        return nil;
    }
    NSString *trimmed = [string stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0 ||
        [trimmed rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location != NSNotFound) {
        return nil;
    }
    NSURLComponents *components = [NSURLComponents componentsWithString:trimmed];
    NSString *scheme = components.scheme.lowercaseString;
    if (scheme.length == 0 || components.URL.absoluteString.length == 0) {
        return nil;
    }
    if (([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) &&
        components.host.length == 0) {
        return nil;
    }
    return components.URL.absoluteString;
}

NSString *QLRURLStringForStoredEntry(NSString *entry) {
    return QLRValidatedURLString(QLRURLRecordForStoredEntry(entry)[@"url"]);
}

BOOL QLROpenURLString(NSString *urlString) {
    NSString *validated = QLRValidatedURLString(urlString);
    if (validated.length == 0 || ![NSThread isMainThread]) {
        return NO;
    }
    NSURL *url = [NSURL URLWithString:validated];
    // Do not log an address: URL queries can contain tokens or private data.
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL success) {
        os_log(QLRActionLog(), "URL request %{public}s", success ? "opened" : "refused");
    }];
    return YES;
}

/// The actions offered beside the apps. `symbol` is an SF Symbol, drawn on a
/// blue tile so one reads as an icon like an app's does.
static NSArray<NSDictionary<NSString *, NSString *> *> *QLRActionTable(void) {
    static NSArray<NSDictionary<NSString *, NSString *> *> *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = @[
            @{ @"id": @"controlCenter", @"name": @"控制中心", @"symbol": @"switch.2" },
            @{ @"id": @"notificationCenter", @"name": @"通知中心", @"symbol": @"bell.fill" },
            @{ @"id": @"bluetooth", @"name": @"蓝牙开关", @"symbol": @"bolt.horizontal.fill" },
            @{ @"id": @"wifi", @"name": @"Wi-Fi 开关", @"symbol": @"wifi" },
            // Not a system action: choosing it opens the search pad, which lets
            // one find and open any installed app. QLRHost presents it.
            @{ @"id": @"search", @"name": @"搜索台", @"symbol": @"magnifyingglass" },
        ];
    });
    return table;
}

BOOL QLRIsActionBundleID(NSString *bundleID) {
    return bundleID.length > QLRActionPrefix.length && [bundleID hasPrefix:QLRActionPrefix];
}

/// The one entry in the action table that is not a system action but a piece of
/// UI the host opens: the search pad.
BOOL QLRIsSearchActionBundleID(NSString *bundleID) {
    return [bundleID isEqualToString:[QLRActionPrefix stringByAppendingString:@"search"]];
}

static NSString *QLRActionIDFromBundleID(NSString *bundleID) {
    return QLRIsActionBundleID(bundleID) ? [bundleID substringFromIndex:QLRActionPrefix.length] : nil;
}

static NSDictionary<NSString *, NSString *> *QLRActionRecord(NSString *actionID) {
    for (NSDictionary<NSString *, NSString *> *record in QLRActionTable()) {
        if ([record[@"id"] isEqualToString:actionID]) {
            return record;
        }
    }
    return nil;
}

static QLRApp *QLRActionApp(NSDictionary<NSString *, NSString *> *record) {
    QLRApp *action = [[QLRApp alloc] init];
    action.actionID = record[@"id"];
    action.bundleID = [QLRActionPrefix stringByAppendingString:record[@"id"]];
    action.name = record[@"name"];
    return action;
}

NSArray<QLRApp *> *QLRSystemActions(void) {
    NSMutableArray<QLRApp *> *actions = [NSMutableArray array];
    for (NSDictionary<NSString *, NSString *> *record in QLRActionTable()) {
        [actions addObject:QLRActionApp(record)];
    }
    return actions;
}

QLRApp *QLRAppForStoredEntry(NSString *entry) {
    if (entry.length == 0) {
        return nil;
    }
    if (QLRIsURLBundleID(entry)) {
        QLRApp *app = QLRAppForURLRecord(QLRURLRecordForStoredEntry(entry));
        if (app != nil) {
            return app;
        }
        QLRApp *missing = [[QLRApp alloc] init];
        missing.bundleID = entry;
        missing.name = @"已删除的 URL";
        return missing;
    }
    if (QLRIsPanelBundleID(entry)) {
        NSInteger number = QLRPanelNumberForEntry(entry);
        for (QLRApp *panel in QLRPanels()) {
            if (panel.panelNumber == number) {
                return panel;
            }
        }
    }
    if (QLRIsShortcutBundleID(entry)) {
        NSDictionary<NSString *, NSString *> *record =
            QLRShortcutRecord([entry substringFromIndex:QLRShortcutPrefix.length]);
        if (record != nil) {
            return QLRShortcutApp(record);
        }
        // A shortcut this build no longer has: keep the slot and a name.
        QLRApp *missing = [[QLRApp alloc] init];
        missing.bundleID = entry;
        missing.name = @"已删除的快捷方式";
        return missing;
    }
    if (!QLRIsActionBundleID(entry)) {
        return QLRAppWithBundleID(entry);
    }
    NSDictionary<NSString *, NSString *> *record = QLRActionRecord(QLRActionIDFromBundleID(entry));
    if (record != nil) {
        return QLRActionApp(record);
    }
    // An action this build no longer has: keep the slot and a readable name.
    QLRApp *unknown = [[QLRApp alloc] init];
    unknown.bundleID = entry;
    unknown.actionID = QLRActionIDFromBundleID(entry);
    unknown.name = unknown.actionID;
    return unknown;
}

#pragma mark - Panels

NSString *const QLRPanelPrefix = @"panel:";

NSInteger QLRPanelNumberForEntry(NSString *entry) {
    if (entry.length <= QLRPanelPrefix.length || ![entry hasPrefix:QLRPanelPrefix]) {
        return 0;
    }
    NSString *suffix = [entry substringFromIndex:QLRPanelPrefix.length];
    if (suffix.length == 0 || suffix.length > 2) {
        return 0;
    }
    NSInteger number = suffix.integerValue;
    if (number < 1 || number > QLRPanelCount) {
        return 0;
    }
    // "panel:1x" reads as 1 to integerValue; only the plain number is a panel.
    return [[NSString stringWithFormat:@"%ld", (long)number] isEqualToString:suffix] ? number : 0;
}

BOOL QLRIsPanelBundleID(NSString *bundleID) {
    return QLRPanelNumberForEntry(bundleID) > 0;
}

NSArray<QLRApp *> *QLRPanels(void) {
    NSMutableArray<QLRApp *> *panels = [NSMutableArray array];
    for (NSInteger number = 1; number <= QLRPanelCount; number++) {
        QLRApp *panel = [[QLRApp alloc] init];
        panel.panelNumber = number;
        panel.bundleID = [QLRPanelPrefix stringByAppendingFormat:@"%ld", (long)number];
        panel.name = [NSString stringWithFormat:@"面板 %ld", (long)number];
        [panels addObject:panel];
    }
    return panels;
}

/// The tile a panel shows on the ring: its number on a coloured square, which is
/// what tells the three apart without a label under each one.
static UIImage *QLRPanelIcon(NSString *bundleID, CGFloat side) {
    UIImage *cached = [QLRIconCache() objectForKey:bundleID];
    if (cached != nil) {
        return cached;
    }
    NSInteger number = QLRPanelNumberForEntry(bundleID);
    // Blue, green, orange, so a glance at the ring says which panel is which.
    static const CGFloat palette[QLRPanelCount][2][3] = {
        { { 0.30, 0.66, 1.00 }, { 0.10, 0.32, 0.86 } },
        { { 0.36, 0.84, 0.52 }, { 0.08, 0.52, 0.30 } },
        { { 1.00, 0.72, 0.30 }, { 0.88, 0.40, 0.08 } },
    };
    NSInteger index = MAX(1, MIN(QLRPanelCount, number)) - 1;
    CGFloat tileSide = MAX(side, 24.0);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(tileSide, tileSide)
                                                                              format:format];
    UIImage *tile = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef cg = context.CGContext;
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, tileSide, tileSide)
                                                           cornerRadius:tileSide * 0.235];
        CGContextSaveGState(cg);
        CGContextAddPath(cg, path.CGPath);
        CGContextClip(cg);
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        UIColor *top = [UIColor colorWithRed:palette[index][0][0] green:palette[index][0][1]
                                       blue:palette[index][0][2] alpha:1.0];
        UIColor *bottom = [UIColor colorWithRed:palette[index][1][0] green:palette[index][1][1]
                                          blue:palette[index][1][2] alpha:1.0];
        NSArray *colors = @[ (id)top.CGColor, (id)bottom.CGColor ];
        CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
        if (gradient != NULL) {
            CGContextDrawLinearGradient(cg, gradient, CGPointMake(0, 0), CGPointMake(0, tileSide), 0);
            CGGradientRelease(gradient);
        }
        CGColorSpaceRelease(space);
        CGContextRestoreGState(cg);

        NSString *text = [NSString stringWithFormat:@"%ld", (long)MAX(1, MIN(QLRPanelCount, number))];
        NSDictionary<NSAttributedStringKey, id> *attributes = @{
            NSFontAttributeName: [UIFont systemFontOfSize:tileSide * 0.52 weight:UIFontWeightHeavy],
            NSForegroundColorAttributeName: [UIColor whiteColor],
        };
        CGSize textSize = [text sizeWithAttributes:attributes];
        [text drawAtPoint:CGPointMake((tileSide - textSize.width) / 2.0, (tileSide - textSize.height) / 2.0)
           withAttributes:attributes];
    }];
    if (tile != nil) {
        [QLRIconCache() setObject:tile forKey:bundleID];
    }
    return tile;
}

#pragma mark - App shortcuts

NSString *const QLRShortcutPrefix = @"shortcut:";

/// The shortcuts the picker offers: one per URL scheme that opens something
/// worth a tile of its own. The table is the one RemoteCompanion's `open` uses,
/// with 微信扫一扫 in front because that is the scan a QR code needs; the entry's
/// id is stable, its `items` entry is `shortcut:<id>`.
static NSArray<NSDictionary<NSString *, NSString *> *> *QLRShortcutTable(void) {
    static NSArray<NSDictionary<NSString *, NSString *> *> *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = @[
            @{ @"id": @"wechatScan", @"name": @"微信扫一扫", @"scheme": @"weixin://dl/scan", @"symbol": @"qrcode.viewfinder" },
            @{ @"id": @"spotify", @"name": @"Spotify", @"scheme": @"spotify://", @"symbol": @"music.note" },
            @{ @"id": @"music", @"name": @"音乐", @"scheme": @"music://", @"symbol": @"music.note.list" },
            @{ @"id": @"youtube", @"name": @"YouTube", @"scheme": @"youtube://", @"symbol": @"play.rectangle.fill" },
            @{ @"id": @"safari", @"name": @"Safari", @"scheme": @"x-web-search://", @"symbol": @"safari" },
            @{ @"id": @"settings", @"name": @"设置", @"scheme": @"App-prefs://", @"symbol": @"gearshape.fill" },
            @{ @"id": @"camera", @"name": @"相机", @"scheme": @"camera://", @"symbol": @"camera.fill" },
            @{ @"id": @"photos", @"name": @"照片", @"scheme": @"photos-redirect://", @"symbol": @"photo.fill" },
            @{ @"id": @"maps", @"name": @"地图", @"scheme": @"maps://", @"symbol": @"map.fill" },
            @{ @"id": @"messages", @"name": @"信息", @"scheme": @"sms://", @"symbol": @"message.fill" },
            @{ @"id": @"phone", @"name": @"电话", @"scheme": @"tel:", @"symbol": @"phone.fill" },
            @{ @"id": @"mail", @"name": @"邮件", @"scheme": @"mailto:", @"symbol": @"envelope.fill" },
            @{ @"id": @"notes", @"name": @"备忘录", @"scheme": @"mobilenotes://", @"symbol": @"note.text" },
            @{ @"id": @"reminders", @"name": @"提醒事项", @"scheme": @"x-apple-reminderkit://", @"symbol": @"list.bullet" },
            @{ @"id": @"calendar", @"name": @"日历", @"scheme": @"calshow://", @"symbol": @"calendar" },
            @{ @"id": @"clock", @"name": @"时钟", @"scheme": @"clock-alarm://", @"symbol": @"clock.fill" },
            @{ @"id": @"weather", @"name": @"天气", @"scheme": @"weather://", @"symbol": @"cloud.sun.fill" },
            @{ @"id": @"shortcuts", @"name": @"快捷指令", @"scheme": @"shortcuts://", @"symbol": @"square.stack.3d.up.fill" },
        ];
    });
    return table;
}

static NSDictionary<NSString *, NSString *> *QLRShortcutRecord(NSString *shortcutID) {
    for (NSDictionary<NSString *, NSString *> *record in QLRShortcutTable()) {
        if ([record[@"id"] isEqualToString:shortcutID]) {
            return record;
        }
    }
    return nil;
}

static QLRApp *QLRShortcutApp(NSDictionary<NSString *, NSString *> *record) {
    QLRApp *shortcut = [[QLRApp alloc] init];
    shortcut.shortcutID = record[@"id"];
    shortcut.bundleID = [QLRShortcutPrefix stringByAppendingString:record[@"id"]];
    shortcut.name = record[@"name"];
    return shortcut;
}

BOOL QLRIsShortcutBundleID(NSString *bundleID) {
    return bundleID.length > QLRShortcutPrefix.length && [bundleID hasPrefix:QLRShortcutPrefix];
}

NSArray<QLRApp *> *QLRShortcuts(void) {
    NSMutableArray<QLRApp *> *shortcuts = [NSMutableArray array];
    for (NSDictionary<NSString *, NSString *> *record in QLRShortcutTable()) {
        [shortcuts addObject:QLRShortcutApp(record)];
    }
    return shortcuts;
}

NSString *QLRURLStringForShortcutEntry(NSString *entry) {
    if (!QLRIsShortcutBundleID(entry)) {
        return nil;
    }
    NSString *scheme = QLRShortcutRecord([entry substringFromIndex:QLRShortcutPrefix.length])[@"scheme"];
    return scheme.length > 0 ? scheme : nil;
}

NSString *QLRURLStringForEntry(NSString *entry) {
    if (QLRIsURLBundleID(entry)) {
        return QLRURLStringForStoredEntry(entry);
    }
    if (QLRIsShortcutBundleID(entry)) {
        return QLRURLStringForShortcutEntry(entry);
    }
    return nil;
}

/// The tile an app shortcut shows: its symbol on a teal square, distinct from
/// the blue of a system action and the pink of a custom URL.
static UIImage *QLRShortcutIcon(NSString *bundleID, CGFloat side) {
    UIImage *cached = [QLRIconCache() objectForKey:bundleID];
    if (cached != nil) {
        return cached;
    }
    NSString *record = QLRShortcutRecord([bundleID substringFromIndex:QLRShortcutPrefix.length])[@"symbol"];
    CGFloat tileSide = MAX(side, 24.0);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(tileSide, tileSide)
                                                                              format:format];
    UIImage *tile = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef cg = context.CGContext;
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, tileSide, tileSide)
                                                           cornerRadius:tileSide * 0.235];
        CGContextSaveGState(cg);
        CGContextAddPath(cg, path.CGPath);
        CGContextClip(cg);
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        NSArray *colors = @[ (id)[UIColor colorWithRed:0.20 green:0.76 blue:0.62 alpha:1.0].CGColor,
                             (id)[UIColor colorWithRed:0.04 green:0.42 blue:0.40 alpha:1.0].CGColor ];
        CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
        if (gradient != NULL) {
            CGContextDrawLinearGradient(cg, gradient, CGPointMake(0, 0), CGPointMake(tileSide, tileSide), 0);
            CGGradientRelease(gradient);
        }
        CGColorSpaceRelease(space);
        CGContextRestoreGState(cg);

        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:tileSide * 0.44 weight:UIFontWeightSemibold];
        UIImage *glyph = (record.length > 0 ? [UIImage systemImageNamed:record withConfiguration:configuration] : nil);
        if (glyph == nil) {
            glyph = [UIImage systemImageNamed:@"bolt.fill" withConfiguration:configuration];
        }
        glyph = [glyph imageWithTintColor:[UIColor whiteColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (glyph != nil) {
            CGSize glyphSize = glyph.size;
            [glyph drawInRect:CGRectMake((tileSide - glyphSize.width) / 2.0, (tileSide - glyphSize.height) / 2.0,
                                         glyphSize.width, glyphSize.height)];
        }
    }];
    if (tile != nil) {
        [QLRIconCache() setObject:tile forKey:bundleID];
    }
    return tile;
}

static UIImage *QLRURLIcon(NSString *bundleID, CGFloat side) {
    UIImage *cached = [QLRIconCache() objectForKey:bundleID];
    if (cached != nil) {
        return cached;
    }

    NSDictionary<NSString *, NSString *> *record = QLRURLRecordForStoredEntry(bundleID);
    NSString *scheme = [record[@"url"] componentsSeparatedByString:@":"].firstObject.lowercaseString;
    NSString *symbolName = @"link";
    if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
        symbolName = @"globe";
    } else if ([scheme isEqualToString:@"mailto"]) {
        symbolName = @"envelope.fill";
    } else if ([scheme isEqualToString:@"tel"]) {
        symbolName = @"phone.fill";
    }

    CGFloat tileSide = MAX(side, 24.0);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(tileSide, tileSide)
                                                                                  format:format];
    UIImage *tile = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef cg = context.CGContext;
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, tileSide, tileSide)
                                                           cornerRadius:tileSide * 0.235];
        CGContextSaveGState(cg);
        CGContextAddPath(cg, path.CGPath);
        CGContextClip(cg);
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        NSArray *colors = @[ (id)[UIColor colorWithRed:0.84 green:0.35 blue:0.68 alpha:1.0].CGColor,
                             (id)[UIColor colorWithRed:0.28 green:0.16 blue:0.78 alpha:1.0].CGColor ];
        CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
        if (gradient != NULL) {
            CGContextDrawLinearGradient(cg, gradient, CGPointMake(0, 0), CGPointMake(tileSide, tileSide), 0);
            CGGradientRelease(gradient);
        }
        CGColorSpaceRelease(space);
        CGContextRestoreGState(cg);

        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:tileSide * 0.44 weight:UIFontWeightSemibold];
        UIImage *glyph = [UIImage systemImageNamed:symbolName withConfiguration:configuration];
        if (glyph == nil) {
            glyph = [UIImage systemImageNamed:@"link" withConfiguration:configuration];
        }
        glyph = [glyph imageWithTintColor:[UIColor whiteColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (glyph != nil) {
            CGSize glyphSize = glyph.size;
            [glyph drawInRect:CGRectMake((tileSide - glyphSize.width) / 2.0, (tileSide - glyphSize.height) / 2.0,
                                         glyphSize.width, glyphSize.height)];
        }
    }];
    if (tile != nil) {
        [QLRIconCache() setObject:tile forKey:bundleID];
    }
    return tile;
}

static UIImage *QLRActionIcon(NSString *bundleID, CGFloat side) {
    UIImage *cached = [QLRIconCache() objectForKey:bundleID];
    if (cached != nil) {
        return cached;
    }
    NSDictionary<NSString *, NSString *> *record = QLRActionRecord(QLRActionIDFromBundleID(bundleID));
    CGFloat tileSide = MAX(side, 24.0);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(tileSide, tileSide)
                                                                              format:format];
    UIImage *tile = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef cg = context.CGContext;
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, tileSide, tileSide)
                                                           cornerRadius:tileSide * 0.235];
        CGContextSaveGState(cg);
        CGContextAddPath(cg, path.CGPath);
        CGContextClip(cg);
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        NSArray *colors = @[ (id)[UIColor colorWithRed:0.36 green:0.62 blue:1.0 alpha:1.0].CGColor,
                             (id)[UIColor colorWithRed:0.10 green:0.30 blue:0.86 alpha:1.0].CGColor ];
        CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
        if (gradient != NULL) {
            CGContextDrawLinearGradient(cg, gradient, CGPointMake(0, 0), CGPointMake(0, tileSide), 0);
            CGGradientRelease(gradient);
        }
        CGColorSpaceRelease(space);
        CGContextRestoreGState(cg);

        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:tileSide * 0.44 weight:UIFontWeightSemibold];
        UIImage *glyph = record[@"symbol"] != nil
                             ? [UIImage systemImageNamed:record[@"symbol"] withConfiguration:configuration]
                             : nil;
        if (glyph == nil) {
            glyph = [UIImage systemImageNamed:@"circle.fill" withConfiguration:configuration];
        }
        glyph = [glyph imageWithTintColor:[UIColor whiteColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (glyph != nil) {
            CGSize glyphSize = glyph.size;
            [glyph drawInRect:CGRectMake((tileSide - glyphSize.width) / 2.0, (tileSide - glyphSize.height) / 2.0,
                                         glyphSize.width, glyphSize.height)];
        }
    }];
    if (tile != nil) {
        [QLRIconCache() setObject:tile forKey:bundleID];
    }
    return tile;
}

#pragma mark Reaching SpringBoard's own controllers

// Everything below is private API reached by name through the runtime: a
// selector that is not there is never called, and when none of them is, the
// names the class does have are logged so the next build can be written against
// them instead of against a guess.

static Class QLRClassNamed(NSString *name, const char *framework) {
    Class cls = NSClassFromString(name);
    if (cls != Nil || framework == NULL) {
        return cls;
    }
    dlopen(framework, RTLD_NOW);
    return NSClassFromString(name);
}

static id QLRSharedInstance(Class cls) {
    if (cls == Nil) {
        return nil;
    }
    for (NSString *name in @[ @"sharedInstance", @"sharedInstanceIfExists", @"shared" ]) {
        SEL selector = NSSelectorFromString(name);
        if ([cls respondsToSelector:selector]) {
            id instance = ((id (*)(id, SEL))objc_msgSend)(cls, selector);
            if (instance != nil) {
                return instance;
            }
        }
    }
    return nil;
}

static BOOL QLRSendVoid(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (target == nil || ![target respondsToSelector:selector]) {
        return NO;
    }
    ((void (*)(id, SEL))objc_msgSend)(target, selector);
    return YES;
}

static BOOL QLRSendVoidBool(id target, NSString *name, BOOL value) {
    SEL selector = NSSelectorFromString(name);
    if (target == nil || ![target respondsToSelector:selector]) {
        return NO;
    }
    ((void (*)(id, SEL, BOOL))objc_msgSend)(target, selector, value);
    return YES;
}

static BOOL QLRSendVoidBoolBool(id target, NSString *name, BOOL first, BOOL second) {
    SEL selector = NSSelectorFromString(name);
    if (target == nil || ![target respondsToSelector:selector]) {
        return NO;
    }
    ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(target, selector, first, second);
    return YES;
}

static BOOL QLRSendVoidBoolDone(id target, NSString *name, BOOL value) {
    SEL selector = NSSelectorFromString(name);
    if (target == nil || ![target respondsToSelector:selector]) {
        return NO;
    }
    ((void (*)(id, SEL, BOOL, id))objc_msgSend)(target, selector, value, nil);
    return YES;
}

static BOOL QLRSendVoidBoolBoolDone(id target, NSString *name, BOOL first, BOOL second) {
    SEL selector = NSSelectorFromString(name);
    if (target == nil || ![target respondsToSelector:selector]) {
        return NO;
    }
    ((void (*)(id, SEL, BOOL, BOOL, id))objc_msgSend)(target, selector, first, second, nil);
    return YES;
}

static BOOL QLRReadBool(id target, NSString *name, BOOL *outValue) {
    SEL selector = NSSelectorFromString(name);
    if (target == nil || ![target respondsToSelector:selector]) {
        return NO;
    }
    BOOL value = ((BOOL (*)(id, SEL))objc_msgSend)(target, selector);
    if (outValue != NULL) {
        *outValue = value;
    }
    return YES;
}

static void QLRLogSelectorsMentioning(Class cls, NSArray<NSString *> *needles) {
    if (cls == Nil) {
        os_log(QLRActionLog(), "no such class");
        return;
    }
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    if (methods == NULL) {
        return;
    }
    NSInteger logged = 0;
    for (unsigned int index = 0; index < count && logged < 60; index++) {
        NSString *name = NSStringFromSelector(method_getName(methods[index]));
        NSString *lowercase = name.lowercaseString;
        for (NSString *needle in needles) {
            if ([lowercase containsString:needle]) {
                os_log(QLRActionLog(), "%{public}s -%{public}s", class_getName(cls), name.UTF8String);
                logged += 1;
                break;
            }
        }
    }
    free(methods);
}

static BOOL QLRActivateControlCenter(void) {
    Class cls = QLRClassNamed(@"SBControlCenterController", NULL);
    id controller = QLRSharedInstance(cls);
    if (controller == nil) {
        os_log(QLRActionLog(), "control center: no SBControlCenterController instance");
        QLRLogSelectorsMentioning(cls, @[ @"shared" ]);
        return NO;
    }
    if (QLRSendVoidBoolDone(controller, @"presentAnimated:completion:", YES)) {
        return YES;
    }
    if (QLRSendVoidBool(controller, @"presentAnimated:", YES)) {
        return YES;
    }
    if (QLRSendVoid(controller, @"present")) {
        return YES;
    }
    QLRLogSelectorsMentioning(cls, @[ @"present", @"show", @"activate" ]);
    return NO;
}

static BOOL QLRPresentNotificationCenter(void) {
    Class cls = QLRClassNamed(@"SBCoverSheetPresentationManager", NULL);
    id manager = QLRSharedInstance(cls);
    if (manager != nil) {
        if (QLRSendVoidBoolBoolDone(manager, @"setCoverSheetPresented:animated:withCompletion:", YES, YES)) {
            return YES;
        }
        if (QLRSendVoidBoolBool(manager, @"setCoverSheetPresented:animated:", YES, YES)) {
            return YES;
        }
        if (QLRSendVoidBoolDone(manager, @"presentCoverSheetAnimated:completion:", YES)) {
            return YES;
        }
        if (QLRSendVoidBool(manager, @"presentCoverSheetAnimated:", YES)) {
            return YES;
        }
        if (QLRSendVoid(manager, @"presentCoverSheet")) {
            return YES;
        }
    }
    QLRLogSelectorsMentioning(cls, @[ @"present", @"show", @"coversheet" ]);
    return NO;
}

static BOOL QLRToggleBluetooth(void) {
    Class cls = QLRClassNamed(@"BluetoothManager",
                              "/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager");
    id manager = QLRSharedInstance(cls);
    if (manager == nil) {
        os_log(QLRActionLog(), "bluetooth: no BluetoothManager instance");
        return NO;
    }
    BOOL current = NO;
    BOOL known = QLRReadBool(manager, @"enabled", &current);
    if (!known) {
        known = QLRReadBool(manager, @"powered", &current);
    }
    // Nothing to read means nothing to flip: switch it on, which is the one
    // state a glance at the menu makes obvious.
    BOOL wanted = known ? !current : YES;
    if (QLRSendVoidBool(manager, @"setEnabled:", wanted)) {
        os_log(QLRActionLog(), "bluetooth -> %{public}d (was %{public}d)", wanted, current);
        return YES;
    }
    if (QLRSendVoidBool(manager, @"setPowered:", wanted)) {
        os_log(QLRActionLog(), "bluetooth -> %{public}d (was %{public}d)", wanted, current);
        return YES;
    }
    QLRLogSelectorsMentioning(cls, @[ @"enab", @"power" ]);
    return NO;
}

// Wi-Fi, three ways. iOS 17 dropped `-isWiFiEnabled` from SBWiFiManager (only
// `-isPowered` and `-wiFiEnabled` are left), and the first version read that
// missing selector: the read failed, every tap therefore asked for "on", and a
// menu item that only ever switches Wi-Fi on looks broken. Worse, none of the
// setters can be trusted to report the truth, so every call here is read back
// from the radio before the next one is tried.

static id QLRWiFiManager(void) {
    return QLRSharedInstance(QLRClassNamed(@"SBWiFiManager", NULL));
}

static BOOL QLRWiFiManagerPower(id manager, BOOL *outValue) {
    return QLRReadBool(manager, @"isPowered", outValue)
        || QLRReadBool(manager, @"wiFiEnabled", outValue);
}

// The MobileWiFi C client, the API wifi itself answers to. Loaded by name so
// nothing links a private framework.
static void *QLRMobileWiFiHandle(void) {
    static void *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi", RTLD_NOW);
    });
    return handle;
}

static void *QLRMobileWiFiClient(void) {
    static void *client;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *handle = QLRMobileWiFiHandle();
        void *(*create)(void *, int) = handle == NULL ? NULL : dlsym(handle, "WiFiManagerClientCreate");
        if (create != NULL) {
            client = create(NULL, 0);
        }
    });
    return client;
}

static BOOL QLRWiFiMobileRead(BOOL *outValue) {
    void *client = QLRMobileWiFiClient();
    void *handle = QLRMobileWiFiHandle();
    if (client == NULL || handle == NULL) {
        return NO;
    }
    BOOL (*getPower)(void *) = dlsym(handle, "WiFiManagerClientGetPower");
    if (getPower == NULL) {
        return NO;
    }
    *outValue = getPower(client);
    return YES;
}

static BOOL QLRWiFiMobileSet(BOOL wanted) {
    void *client = QLRMobileWiFiClient();
    void *handle = QLRMobileWiFiHandle();
    if (client == NULL || handle == NULL) {
        return NO;
    }
    void (*setPower)(void *, BOOL) = dlsym(handle, "WiFiManagerClientSetPower");
    if (setPower == NULL) {
        return NO;
    }
    setPower(client, wanted);
    return YES;
}

// CoreWiFi's own interface object, the third way: it is what wifi's XPC does.
static BOOL QLRWiFiCoreSet(BOOL wanted) {
    Class cls = QLRClassNamed(@"CWFInterface",
                              "/System/Library/PrivateFrameworks/CoreWiFi.framework/CoreWiFi");
    if (cls == Nil) {
        return NO;
    }
    id interface = ((id (*)(id, SEL))objc_msgSend)(((id (*)(id, SEL))objc_msgSend)(cls, @selector(alloc)),
                                                  @selector(init));
    if (interface == nil) {
        return NO;
    }
    if ([interface respondsToSelector:@selector(activate)]) {
        ((void (*)(id, SEL))objc_msgSend)(interface, @selector(activate));
    }
    BOOL accepted = NO;
    if ([interface respondsToSelector:@selector(setPower:error:)]) {
        NSError *error = nil;
        accepted = ((BOOL (*)(id, SEL, BOOL, NSError **))objc_msgSend)(interface, @selector(setPower:error:),
                                                                     wanted, &error);
        if (!accepted && error != nil) {
            os_log(QLRActionLog(), "wifi: CWFInterface refused: %{public}s", error.localizedDescription.UTF8String);
        }
    }
    if ([interface respondsToSelector:@selector(invalidate)]) {
        ((void (*)(id, SEL))objc_msgSend)(interface, @selector(invalidate));
    }
    return accepted;
}

BOOL QLRWiFiPowerState(BOOL *outValue) {
    BOOL value = NO;
    if (QLRWiFiManagerPower(QLRWiFiManager(), &value)) {
        if (outValue != NULL) {
            *outValue = value;
        }
        return YES;
    }
    return QLRWiFiMobileRead(outValue);
}

// One call per strategy, in the order that is most likely to work: SpringBoard
// asking its own manager, then the manager's other setter, then the radio's own
// clients.
static BOOL QLRWiFiTryStep(NSInteger step, BOOL wanted) {
    id manager = QLRWiFiManager();
    switch (step) {
        case 0: return QLRSendVoidBool(manager, @"setWiFiEnabled:", wanted);
        case 1: return QLRSendVoidBool(manager, @"setPowered:", wanted);
        case 2: return QLRWiFiMobileSet(wanted);
        case 3: return QLRWiFiCoreSet(wanted);
        default: return NO;
    }
}

BOOL QLRWiFiSetPower(BOOL wanted, NSString **viaOut, BOOL *confirmedOut) {
    static NSString *const names[] = {
        @"setWiFiEnabled:", @"setPowered:", @"WiFiManagerClientSetPower", @"CWFInterface",
    };
    const NSInteger steps = (NSInteger)(sizeof(names) / sizeof(names[0]));
    if (viaOut != NULL) {
        *viaOut = nil;
    }
    if (confirmedOut != NULL) {
        *confirmedOut = NO;
    }
    BOOL asked = NO;
    for (NSInteger step = 0; step < steps; step++) {
        if (!QLRWiFiTryStep(step, wanted)) {
            continue;
        }
        asked = YES;
        if (viaOut != NULL) {
            *viaOut = names[step];
        }
        // The radio takes a moment to move, and a setter that returns YES may
        // not have moved it at all: wait for the state itself.
        for (int poll = 0; poll < 10; poll++) {
            usleep(120 * 1000);
            BOOL state = NO;
            if (QLRWiFiPowerState(&state) && state == wanted) {
                if (confirmedOut != NULL) {
                    *confirmedOut = YES;
                }
                return YES;
            }
        }
    }
    return asked;
}

static dispatch_queue_t QLRWiFiQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.moveon.radial.wifi", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(queue, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

BOOL QLRPerformAction(NSString *bundleID) {
    NSString *actionID = QLRActionIDFromBundleID(bundleID);
    if (actionID.length == 0) {
        return NO;
    }
    if ([actionID isEqualToString:@"search"]) {
        // The search pad is UI, not a system action; QLRHost presents it and
        // never reaches here.
        os_log(QLRActionLog(), "search: presented by the host, not an action");
        return NO;
    }
    BOOL done = NO;
    if ([actionID isEqualToString:@"controlCenter"]) {
        done = QLRActivateControlCenter();
    } else if ([actionID isEqualToString:@"notificationCenter"]) {
        done = QLRPresentNotificationCenter();
    } else if ([actionID isEqualToString:@"bluetooth"]) {
        done = QLRToggleBluetooth();
    } else if ([actionID isEqualToString:@"wifi"]) {
        // Off SpringBoard's main thread: flipping the radio means waiting for it
        // to agree, and the menu is already gone by then.
        dispatch_async(QLRWiFiQueue(), ^{
            BOOL current = NO;
            BOOL known = QLRWiFiPowerState(&current);
            BOOL wanted = known ? !current : YES;
            NSString *via = nil;
            BOOL confirmed = NO;
            BOOL asked = QLRWiFiSetPower(wanted, &via, &confirmed);
            os_log(QLRActionLog(), "wifi -> %{public}d (was %{public}d) via %{public}s: %{public}s",
                   wanted, current, via == nil ? "-" : via.UTF8String,
                   confirmed ? "confirmed" : (asked ? "unconfirmed" : "not attempted"));
        });
        done = YES;
    }
    os_log(QLRActionLog(), "action %{public}s -> %{public}s", actionID.UTF8String, done ? "done" : "failed");
    return done;
}
