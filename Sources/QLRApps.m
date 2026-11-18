// SPDX-License-Identifier: MIT
#import "QLRApps.h"
#import <objc/message.h>
#import <dlfcn.h>

#import "QLRLayout.h"
#import "QLRSettings.h"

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

static BOOL QLRProxyIsUserApp(id proxy) {
    NSString *type = QLRProxyString(proxy, @"applicationType");
    if (type.length > 0 && ![type isEqualToString:@"User"]) {
        return NO;
    }
    NSString *bundleID = QLRProxyString(proxy, @"bundleIdentifier");
    if (bundleID.length == 0) {
        return NO;
    }
    // SpringBoard, the daemons and the system apps are not what a quick menu is for.
    if ([bundleID hasPrefix:@"com.apple."] || [bundleID hasPrefix:@"com.strawberry."]) {
        return NO;
    }
    return YES;
}

NSArray<QLRApp *> *QLRInstalledApps(void) {
    NSMutableArray<QLRApp *> *apps = [NSMutableArray array];
    for (id proxy in QLRInstalledProxies()) {
        if (!QLRProxyIsUserApp(proxy)) {
            continue;
        }
        NSString *bundleID = QLRProxyString(proxy, @"bundleIdentifier");
        QLRApp *app = [[QLRApp alloc] init];
        app.bundleID = bundleID;
        NSString *name = QLRProxyString(proxy, @"localizedName");
        app.name = name.length > 0 ? name : QLRProxyString(proxy, @"itemName") ?: bundleID;
        [apps addObject:app];
    }
    [apps sortUsingComparator:^NSComparisonResult(QLRApp *left, QLRApp *right) {
        return [left.name localizedStandardCompare:right.name];
    }];
    return apps;
}

QLRApp *QLRAppWithBundleID(NSString *bundleID) {
    if (bundleID.length == 0) {
        return nil;
    }
    for (id proxy in QLRInstalledProxies()) {
        NSString *candidate = QLRProxyString(proxy, @"bundleIdentifier");
        if (![candidate isEqualToString:bundleID]) {
            continue;
        }
        QLRApp *app = [[QLRApp alloc] init];
        app.bundleID = candidate;
        NSString *name = QLRProxyString(proxy, @"localizedName");
        app.name = name.length > 0 ? name : candidate;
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

UIImage *QLRIconForBundleID(NSString *bundleID, CGFloat size) {
    if (bundleID.length == 0) {
        return nil;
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
    if (icon == nil) {
        return nil;
    }

    // One render per icon and size: a rounded, shadowed picture the menu then
    // only has to move. Drawing the shadow, the mask and the corners per frame
    // in SpringBoard's process is what made the reveal stutter.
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
    if (display != nil) {
        [QLRIconCache() setObject:display forKey:key];
    }
    return display;
}

static NSArray<QLRApp *> *gCachedApps;

static id QLRCacheLock(void) {
    static id lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lock = [[NSObject alloc] init];
    });
    return lock;
}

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
