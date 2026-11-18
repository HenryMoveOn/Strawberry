// SPDX-License-Identifier: MIT
#import "QLRHost.h"

#import <os/log.h>
#import <objc/message.h>

#import "QLRApps.h"
#import "QLRLayout.h"
#import "QLRMenuView.h"
#import "QLRSettings.h"

// The activation band against the edge, in points, comes from the settings
// pane (`triggerWidth`, `triggerTopInset`, `triggerBottomInset`), whose
// defaults live in QLRSettings.
// How far the finger drags inward, as a fraction of the first ring, for the
// menu to be fully unfurled: the finger then ends inside the ring it picks from.
static const CGFloat QLRRevealFraction = 0.92;
static const NSTimeInterval QLRCloseDuration = 0.18;
// The window scene is replaced on a respring of SpringBoard and follows the
// interface orientation; a slow tick re-attaches the gesture after either.
static const NSTimeInterval QLRReattachInterval = 1.0;
// A pan recognizer only begins after the finger has travelled a little, and
// that travel is not part of its translation. It is added back, so the reveal
// follows the finger from where it actually went down.
static const CGFloat QLRPanTravelAllowance = 10.0;

static os_log_t QLRHostLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "radial.host");
    });
    return log;
}

/// Where apps are opened from. Serial, because a launch blocks until the app is
/// in front and two at once would only queue up behind each other anyway.
static dispatch_queue_t QLRLaunchQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.moveon.radial.launch", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

#pragma mark - Windows

@interface QLRRootViewController : UIViewController
@end

@implementation QLRRootViewController

- (BOOL)shouldAutorotate {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

@end

/// The menu's own window: it is drawn above whatever app is in front, but it
/// never takes a touch, so the finger that opened it keeps driving the gesture.
@interface QLRMenuWindow : UIWindow
@end

@implementation QLRMenuWindow

- (BOOL)canBecomeKeyWindow {
    return NO;
}

@end

#pragma mark - Host

@interface QLRHost () <QLRMenuViewDelegate, UIGestureRecognizerDelegate>

@property (nonatomic, strong) QLRMenuWindow *menuWindow;
@property (nonatomic, strong) UIView *container;
@property (nonatomic, strong) QLRMenuView *menuView;
@property (nonatomic, strong) NSTimer *attachTimer;
@property (nonatomic, strong) UIImpactFeedbackGenerator *feedback;
@property (nonatomic, weak) UIWindowScene *scene;
@property (nonatomic, strong) id gestureManager;
@property (nonatomic, strong) UIPanGestureRecognizer *gesture;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL active;
@property (nonatomic, assign) BOOL gestureEligible;
@property (nonatomic, assign) BOOL reachedFullReveal;
@property (nonatomic, assign) CGFloat revealDistance;
@property (nonatomic, assign) CGFloat maxProgress;
@property (nonatomic, assign) CGPoint touchStart;
@property (nonatomic, assign) BOOL menuOpening;

- (void)settingsDidChange;

@end

static void QLRHostSettingsChanged(CFNotificationCenterRef center,
                                   void *observer,
                                   CFNotificationName name,
                                   const void *object,
                                   CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[QLRHost sharedHost] settingsDidChange];
    });
}

@implementation QLRHost

+ (instancetype)sharedHost {
    static QLRHost *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[QLRHost alloc] init];
    });
    return shared;
}

- (void)start {
    if (self.started) {
        return;
    }
    self.started = YES;

    QLRSettings *settings = [QLRSettings shared];
    QLRWarmAppCache(settings.iconSize);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge const void *)self,
                                    QLRHostSettingsChanged,
                                    (__bridge CFStringRef)QLRSettingsChangedNotificationString(),
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);

    [self refreshStrip];
    self.attachTimer = [NSTimer scheduledTimerWithTimeInterval:QLRReattachInterval
                                                        target:self
                                                      selector:@selector(attachTick:)
                                                      userInfo:nil
                                                       repeats:YES];
    self.attachTimer.tolerance = 0.4;
}

- (void)attachTick:(NSTimer *)timer {
    [self refreshStrip];
}

- (void)settingsDidChange {
    QLRSettings *settings = [QLRSettings shared];
    [settings reload];
    QLRWarmAppCache(settings.iconSize);
    os_log(QLRHostLog(),
           "settings: enabled %{public}d side %{public}s portrait %{public}.0fx%{public}.0f@%{public}.2f landscape %{public}.0fx%{public}.0f@%{public}.2f icon %{public}.0f",
           settings.enabled, settings.leftSide ? "left" : "right",
           settings.triggerWidth, settings.triggerHeight, settings.triggerPosition,
           settings.landscapeTriggerWidth, settings.landscapeTriggerHeight,
           settings.landscapeTriggerPosition, settings.iconSize);
    [self dismissMenuAnimated:NO];
    [self refreshStrip];
}

#pragma mark Attaching

- (UIWindowScene *)targetScene {
    UIApplication *application = [UIApplication sharedApplication];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (UIWindow *window in application.windows) {
        if (window.windowScene != nil) {
            return window.windowScene;
        }
    }
#pragma clang diagnostic pop
    for (UIScene *scene in application.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            return (UIWindowScene *)scene;
        }
    }
    return nil;
}

- (void)refreshStrip {
    QLRSettings *settings = [QLRSettings shared];
    UIWindowScene *scene = [self targetScene];
    if (scene == nil) {
        return;
    }
    if (!settings.enabled) {
        [self dismissMenuAnimated:NO];
        if (self.gesture != nil && (self.scene != nil || self.gestureManager != nil)) {
            [self removeSystemGesture];
        }
        return;
    }

    // The scene's own bounds, never a screen size: in landscape they are the
    // landscape ones, which is what keeps the menu on the edge it came from.
    CGRect bounds = scene.coordinateSpace.bounds;
    BOOL landscape = bounds.size.width > bounds.size.height;
    if (landscape && !settings.landscapeEnabled) {
        if (self.active) {
            [self dismissMenuAnimated:NO];
        }
        return;
    }

    if (self.scene != scene || self.gesture == nil) {
        [self dismissMenuAnimated:NO];
        [self installSystemGestureForScene:scene];
        return;
    }
    if (self.active && !CGRectEqualToRect(bounds, self.menuWindow.bounds)) {
        // Turned while the menu was out: its geometry belongs to the old one.
        [self dismissMenuAnimated:NO];
    }
}

// SpringBoard itself only receives touches while it is the front app, so a
// window of its own never sees a touch that starts over another app. The edge
// drag is registered as a system gesture instead, the way Control Center's is:
// SpringBoard then gets the chance to claim an edge touch before the app does.
- (void)installSystemGestureForScene:(UIWindowScene *)scene {
    SEL managerSelector = NSSelectorFromString(@"systemGestureManager");
    if (![scene respondsToSelector:managerSelector]) {
        os_log(QLRHostLog(), "no systemGestureManager on the scene");
        return;
    }
    id manager = ((id (*)(id, SEL))objc_msgSend)(scene, managerSelector);
    SEL addSelector = NSSelectorFromString(@"addGestureRecognizer:withType:");
    if (manager == nil || ![manager respondsToSelector:addSelector]) {
        os_log(QLRHostLog(), "no addGestureRecognizer:withType: on %{public}s",
               manager != nil ? NSStringFromClass([manager class]).UTF8String : "nil");
        return;
    }

    [self removeSystemGesture];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    pan.minimumNumberOfTouches = 1;
    pan.maximumNumberOfTouches = 1;
    pan.delegate = self;
    NSString *type = @"com.moveon.radial.edge";
    ((void (*)(id, SEL, id, id))objc_msgSend)(manager, addSelector, pan, type);

    self.scene = scene;
    self.gestureManager = manager;
    self.gesture = pan;
    os_log(QLRHostLog(), "system gesture registered (%{public}s, view %{public}s)",
           NSStringFromClass([manager class]).UTF8String,
           pan.view != nil ? NSStringFromClass([pan.view class]).UTF8String : "nil");
}

- (void)removeSystemGesture {
    if (self.gesture != nil && self.gestureManager != nil) {
        SEL selector = NSSelectorFromString(@"removeGestureRecognizer:");
        if ([self.gestureManager respondsToSelector:selector]) {
            ((void (*)(id, SEL, id))objc_msgSend)(self.gestureManager, selector, self.gesture);
        }
    }
    self.gesture = nil;
    self.gestureManager = nil;
}

#pragma mark Gesture

/// A point in the scene's coordinate space for a recognizer reading.
- (CGPoint)scenePoint:(CGPoint)point inView:(UIView *)view {
    if (view == nil) {
        return point;
    }
    return [view convertPoint:point toView:nil];
}

- (BOOL)edgeEligibleAtPoint:(CGPoint)point {
    QLRSettings *settings = [QLRSettings shared];
    UIWindowScene *scene = self.scene;
    if (scene == nil || !settings.enabled) {
        return NO;
    }
    CGRect bounds = scene.coordinateSpace.bounds;
    BOOL landscape = bounds.size.width > bounds.size.height;
    if (landscape && !settings.landscapeEnabled) {
        return NO;
    }
    // Each orientation keeps its own zone, so a landscape zone tuned for a
    // wide screen is never applied to a tall one.
    CGFloat width = landscape ? settings.landscapeTriggerWidth : settings.triggerWidth;
    CGFloat height = landscape ? settings.landscapeTriggerHeight : settings.triggerHeight;
    CGFloat position = landscape ? settings.landscapeTriggerPosition : settings.triggerPosition;
    BOOL leftSide = settings.leftSide;
    CGFloat edge = leftSide ? point.x - CGRectGetMinX(bounds) : CGRectGetMaxX(bounds) - point.x;
    // The zone the pane configures: a touch that starts further in belongs to
    // the app in front.
    if (edge > MAX(6.0, width)) {
        return NO;
    }
    CGFloat extent = CGRectGetHeight(bounds);
    CGFloat band = MIN(MAX(44.0, height), extent);
    CGFloat travel = MAX(0.0, extent - band);
    CGFloat top = CGRectGetMinY(bounds) + MIN(MAX(position, 0.0), 1.0) * travel;
    return point.y >= top && point.y <= top + band;
}

// A touch anywhere else must reach the app in front untouched, so the gesture
// only ever begins in the edge band.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (recognizer != self.gesture) {
        return YES;
    }
    CGPoint point = [recognizer locationInView:recognizer.view];
    UIPanGestureRecognizer *pan = [recognizer isKindOfClass:[UIPanGestureRecognizer class]]
                                      ? (UIPanGestureRecognizer *)recognizer
                                      : nil;
    CGPoint translation = pan != nil ? [pan translationInView:nil] : CGPointZero;
    CGPoint start = CGPointMake(point.x - translation.x, point.y - translation.y);
    CGPoint sceneStart = [self scenePoint:start inView:recognizer.view];
    BOOL eligible = [self edgeEligibleAtPoint:sceneStart];
    if (eligible) {
        os_log(QLRHostLog(), "edge drag at %{public}.0f,%{public}.0f", sceneStart.x, sceneStart.y);
    }
    return eligible;
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint point = [pan locationInView:pan.view];
    CGPoint scenePoint = [self scenePoint:point inView:pan.view];
    // A pan only begins after the finger has already travelled, so the touch
    // down point is the location minus the travel so far: counting from where
    // UIGestureRecognizer noticed the drag would lose the first ~10 points and
    // leave the menu a little short of unfurled.
    CGPoint translation = [pan translationInView:nil];
    CGPoint delta = CGPointMake(scenePoint.x - self.touchStart.x, scenePoint.y - self.touchStart.y);

    switch (pan.state) {
        case UIGestureRecognizerStateBegan: {
            CGPoint start = CGPointMake(point.x - translation.x, point.y - translation.y);
            self.touchStart = [self scenePoint:start inView:pan.view];
            delta = CGPointZero;
            self.menuOpening = NO;
            self.maxProgress = 0.0;
            self.gestureEligible = [self edgeEligibleAtPoint:self.touchStart];
            os_log(QLRHostLog(), "gesture began %{public}.0f,%{public}.0f eligible %{public}d",
                   self.touchStart.x, self.touchStart.y, self.gestureEligible);
            break;
        }
        case UIGestureRecognizerStateChanged:
            [self dragToPoint:scenePoint delta:delta];
            break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            BOOL opening = self.menuOpening;
            BOOL eligible = self.gestureEligible;
            self.menuOpening = NO;
            self.gestureEligible = NO;
            if (!opening) {
                if (eligible) {
                    os_log(QLRHostLog(), "gesture ended, menu never opened (inward %{public}.0f)",
                           [QLRSettings shared].leftSide ? delta.x : -delta.x);
                }
                break;
            }
            [self finishMenuAtPoint:scenePoint];
            break;
        }
        default:
            break;
    }
}

- (void)dragToPoint:(CGPoint)scenePoint delta:(CGPoint)delta {
    if (!self.gestureEligible) {
        return;
    }
    BOOL leftSide = [QLRSettings shared].leftSide;
    CGFloat rawInward = leftSide ? delta.x : -delta.x;

    if (!self.menuOpening) {
        // Only a drag inward and roughly sideways opens the menu; a vertical
        // scrub along the edge does not.
        if (rawInward < 8.0 || fabs(delta.x) < fabs(delta.y)) {
            return;
        }
        self.menuOpening = YES;
        os_log(QLRHostLog(), "opening: inward %{public}.0f dy %{public}.0f", rawInward, delta.y);
        [self beginMenuAtPoint:self.touchStart];
    }
    CGFloat inward = rawInward + QLRPanTravelAllowance;
    if (self.menuView == nil) {
        return;
    }

    self.maxProgress = MAX(self.maxProgress, MIN(MAX(inward / MAX(1.0, self.revealDistance), 0.0), 1.0));
    [self.menuView setProgress:self.maxProgress];
    if (self.maxProgress < 0.98) {
        return;
    }
    if (!self.reachedFullReveal) {
        self.reachedFullReveal = YES;
        [self impact];
    }
    self.menuView.highlightedIndex = [self.menuView indexForPoint:scenePoint];
}

#pragma mark Menu life

- (NSArray<QLRApp *> *)appsForSettings:(QLRSettings *)settings {
    NSArray<QLRApp *> *installed = QLRCachedUserApps();
    NSMutableDictionary<NSString *, QLRApp *> *byBundleID = [NSMutableDictionary dictionaryWithCapacity:installed.count];
    for (QLRApp *app in installed) {
        if (app.bundleID.length > 0) {
            byBundleID[app.bundleID] = app;
        }
    }

    NSMutableArray<QLRApp *> *apps = [NSMutableArray array];
    for (NSString *bundleID in settings.itemBundleIDs) {
        if (apps.count >= QLRLayoutMaxItems) {
            break;
        }
        QLRApp *app = byBundleID[bundleID];
        if (app == nil) {
            // Saved, but not installed any more: keep the slot, the icon falls
            // back to a tile with its initial.
            app = [[QLRApp alloc] init];
            app.bundleID = bundleID;
            app.name = bundleID;
        }
        [apps addObject:app];
    }

    if (apps.count == 0) {
        // Nothing chosen: every user app on the rings, in name order, as many
        // as they can hold.
        NSInteger limit = MIN((NSInteger)installed.count, (NSInteger)QLRLayoutMaxItems);
        for (NSInteger index = 0; index < limit; index++) {
            [apps addObject:installed[(NSUInteger)index]];
        }
    }
    return apps;
}

- (QLRApp *)centerAppForSettings:(QLRSettings *)settings {
    NSString *bundleID = settings.centerBundleID;
    if (bundleID.length == 0) {
        return nil;
    }
    QLRApp *app = [[QLRApp alloc] init];
    app.bundleID = bundleID;
    for (QLRApp *candidate in QLRCachedUserApps()) {
        if ([candidate.bundleID isEqualToString:bundleID]) {
            app.name = candidate.name;
            break;
        }
    }
    if (app.name.length == 0) {
        app.name = bundleID;
    }
    return app;
}

/// The window the menu is drawn in, made once and kept hidden between
/// gestures: creating one costs a scene attach, which the finger that opens
/// the menu should not have to wait for.
- (UIView *)containerForScene:(UIWindowScene *)scene bounds:(CGRect)bounds {
    if (self.menuWindow == nil || self.menuWindow.windowScene != scene) {
        self.menuWindow.hidden = YES;
        QLRRootViewController *root = [[QLRRootViewController alloc] init];
        UIView *container = [[UIView alloc] initWithFrame:bounds];
        container.backgroundColor = [UIColor clearColor];
        // The finger belongs to the system gesture; the menu only shows what it does.
        container.userInteractionEnabled = NO;
        root.view = container;

        QLRMenuWindow *window = [[QLRMenuWindow alloc] initWithWindowScene:scene];
        window.rootViewController = root;
        window.frame = bounds;
        window.backgroundColor = [UIColor clearColor];
        window.opaque = NO;
        window.windowLevel = UIWindowLevelStatusBar + 3;
        window.hidden = YES;

        self.menuWindow = window;
        self.container = container;
        return container;
    }
    self.menuWindow.frame = bounds;
    self.container.frame = bounds;
    return self.container;
}

- (void)beginMenuAtPoint:(CGPoint)point {
    [self dismissMenuAnimated:NO];

    QLRSettings *settings = [QLRSettings shared];
    UIWindowScene *scene = self.scene != nil ? self.scene : [self targetScene];
    if (!settings.enabled || scene == nil) {
        os_log(QLRHostLog(), "begin skipped: enabled %{public}d scene %{public}d",
               settings.enabled, scene != nil);
        return;
    }

    CGRect bounds = scene.coordinateSpace.bounds;
    NSArray<QLRApp *> *apps = [self appsForSettings:settings];
    if (apps.count == 0) {
        os_log(QLRHostLog(), "begin skipped: no apps");
        return;
    }

    QLRLayout layout = QLRMakeLayout(bounds.size,
                                     settings.leftSide,
                                     point.y,
                                     (NSInteger)apps.count,
                                     settings.iconSize,
                                     settings.ringGap);
    if (layout.count <= 0) {
        return;
    }
    if ((NSInteger)apps.count > layout.count) {
        apps = [apps subarrayWithRange:NSMakeRange(0, (NSUInteger)layout.count)];
    }

    CFTimeInterval started = CACurrentMediaTime();
    UIView *container = [self containerForScene:scene bounds:bounds];
    QLRMenuView *menu = [[QLRMenuView alloc] initWithApps:apps
                                                  layout:layout
                                          animationStyle:settings.animationStyle
                                               centerApp:[self centerAppForSettings:settings]];
    menu.frame = bounds;
    menu.delegate = self;
    menu.interactive = NO;
    [menu setProgress:0.0];
    [container addSubview:menu];
    self.menuWindow.hidden = NO;

    self.menuView = menu;
    self.active = YES;
    self.reachedFullReveal = NO;
    self.maxProgress = 0.0;
    CGFloat firstRing = layout.ringCount > 0 ? layout.ringRadii[0] : layout.maxRadius * 0.5;
    self.revealDistance = MAX(56.0, firstRing * QLRRevealFraction);
    os_log(QLRHostLog(), "menu %ld items, radius %{public}.0f, reveal %{public}.0f, center %{public}.0f,%{public}.0f, built %{public}.0fms",
           (long)apps.count, layout.maxRadius, self.revealDistance,
           layout.center.x, layout.center.y, (CACurrentMediaTime() - started) * 1000.0);
}

- (void)finishMenuAtPoint:(CGPoint)point {
    if (!self.active) {
        return;
    }
    self.active = NO;

    NSString *chosen = nil;
    NSInteger index = -1;
    if (self.menuView != nil && self.menuView.progress >= 0.98) {
        index = [self.menuView indexForPoint:point];
        NSArray<QLRApp *> *apps = self.menuView.apps;
        if (index >= 0 && index < (NSInteger)apps.count) {
            chosen = apps[(NSUInteger)index].bundleID;
        }
    }

    if (chosen.length == 0) {
        os_log(QLRHostLog(), "released at %{public}.0f,%{public}.0f progress %{public}.2f index %ld -> no target",
               point.x, point.y, self.menuView.progress, (long)index);
        [self dismissMenuAnimated:YES];
        return;
    }

    [self impact];
    // The menu goes at once, and the launch is asked for off this thread, so
    // SpringBoard's own opening animation never shares a frame with the menu's
    // teardown. Waiting for the close animation first is what used to make
    // opening an app feel stuck.
    NSString *bundleID = [chosen copy];
    [self tearDownMenu];
    [self openBundleID:bundleID index:index];
}

#pragma mark - Opening

/// Opens an app without blocking SpringBoard's main thread. The launch only
/// returns once the app is in front, and getting it there is work the main
/// thread does: asked from the main thread, SpringBoard waited for itself and
/// the whole system froze for the ten seconds until the request timed out, the
/// lock button with it.
///
/// `index` is the ring position the finger landed on, -1 for the centre button.
- (void)openBundleID:(NSString *)bundleID index:(NSInteger)index {
    if (bundleID.length == 0) {
        return;
    }
    dispatch_async(QLRLaunchQueue(), ^{
        if (QLROpenBundleID(bundleID)) {
            os_log(QLRHostLog(), "chose %{public}s (index %ld, opened)", bundleID.UTF8String, (long)index);
            return;
        }
        // SpringBoard's own launcher is main thread only, and only asked once
        // LaunchServices has refused the bundle id.
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL opened = QLROpenBundleIDFromSpringBoard(bundleID);
            os_log(QLRHostLog(), "chose %{public}s (index %ld, %{public}s)", bundleID.UTF8String, (long)index,
                   opened ? "opened by SpringBoard" : "refused");
        });
    });
}

- (void)dismissMenuAnimated:(BOOL)animated {
    self.active = NO;
    self.reachedFullReveal = NO;
    QLRMenuView *menu = self.menuView;
    if (menu == nil || !animated) {
        [self tearDownMenu];
        return;
    }
    __weak QLRHost *weakSelf = self;
    [menu animateProgressTo:0.0 duration:QLRCloseDuration completion:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf tearDownMenu];
        });
    }];
}

- (void)tearDownMenu {
    [self.menuView invalidate];
    // The menu view has to leave the container, or the next gesture would find
    // the last one still drawn under the new one: the window itself is reused.
    [self.menuView removeFromSuperview];
    self.menuView = nil;
    self.menuWindow.hidden = YES;
    self.active = NO;
    self.reachedFullReveal = NO;
}

- (void)impact {
    if (![QLRSettings shared].hapticsEnabled) {
        return;
    }
    if (self.feedback == nil) {
        self.feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    }
    [self.feedback prepare];
    [self.feedback impactOccurred];
}

#pragma mark QLRMenuViewDelegate

- (void)radialMenu:(QLRMenuView *)menuView didChooseBundleID:(NSString *)bundleID {
    [self dismissMenuAnimated:YES];
    [self openBundleID:bundleID index:-1];
}

- (void)radialMenuDidRequestDismiss:(QLRMenuView *)menuView {
    [self dismissMenuAnimated:YES];
}

@end
