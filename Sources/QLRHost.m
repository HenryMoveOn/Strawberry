// SPDX-License-Identifier: MIT
#import "QLRHost.h"

#import <os/log.h>
#import <objc/message.h>
#import <AudioToolbox/AudioToolbox.h>

#import "QLRApps.h"
#import "QLRFrameRate.h"
#import "QLRLayout.h"
#import "QLRMenuView.h"
#import "QLRPullOver.h"
#import "QLRSettings.h"

// The activation band against the edge, in points, comes from the settings
// pane (`triggerWidth`, `triggerHeight`, `triggerPosition`), whose defaults live
// in QLRSettings. How far the finger has to be pulled out of it before the menu
// opens is the pane's `pullOutDistance`, and the menu itself is centred on the
// screen rather than drawn at the edge the gesture came from.
static const NSTimeInterval QLRCloseDuration = 0.18;
// The window scene is replaced on a respring of SpringBoard and follows the
// interface orientation; a slow tick re-attaches the gesture after either.
static const NSTimeInterval QLRReattachInterval = 1.0;
// A pan recognizer only begins after the finger has travelled a little, and
// that travel is not part of its translation. It is added back, so the reveal
// follows the finger from where it actually went down.
static const CGFloat QLRPanTravelAllowance = 10.0;
// The reveal is not drawn once per touch sample but once per display frame, and
// it eases towards where the finger is with this time constant: fast enough to
// read as the finger itself, slow enough to fill in the gaps between samples.
static const CGFloat QLRRevealFollowTau = 0.055;
/// A display link in a process that never opted into ProMotion is served at
/// 60 Hz however high it asks: SpringBoard's Info.plist carries no
/// `CADisableMinimumFrameDurationOnPhone`, and the link came back at 16.67 ms a
/// frame. QLRFrameRate answers that key for SpringBoard's own bundle; the rate
/// asked for below is what the link uses once the screen offers it.
static const CGFloat QLRMaxFrameRate = 120.0;

/// The display as the user holds it. SpringBoard's own scene never turns — its
/// bounds stay 430 x 932 whatever the device does — while the screen's
/// coordinate space does, so this is the only honest answer to "which way up is
/// the screen", and the only thing a landscape zone can be keyed to.
static CGRect QLRDisplayBounds(void) {
    return [UIScreen mainScreen].coordinateSpace.bounds;
}

static BOOL QLRDisplayIsLandscape(void) {
    CGRect bounds = QLRDisplayBounds();
    return bounds.size.width > bounds.size.height;
}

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

/// No touch belongs to this window, and it says so itself: a `UIWindow` that
/// finds no subview under a point answers with itself, which would swallow every
/// tap meant for the home screen icons under it. Answering nil hands the touch to
/// the window below.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    return nil;
}

@end

/// The band a drag opens the menu from, drawn as a translucent blue strip. It
/// takes no touch, so turning it on never changes what the gesture does: it only
/// shows where that gesture has to start.
@interface QLRZoneView : UIView
@end

@implementation QLRZoneView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) {
        return nil;
    }
    self.userInteractionEnabled = NO;
    self.isAccessibilityElement = NO;
    self.backgroundColor = [UIColor colorWithRed:0.20 green:0.52 blue:1.0 alpha:0.18];
    self.layer.borderColor = [UIColor colorWithRed:0.45 green:0.70 blue:1.0 alpha:0.90].CGColor;
    self.layer.borderWidth = 1.5;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    return self;
}

@end

#pragma mark - Host

@interface QLRHost () <QLRMenuViewDelegate, UIGestureRecognizerDelegate>

@property (nonatomic, strong) QLRMenuWindow *menuWindow;
@property (nonatomic, strong) UIView *container;
@property (nonatomic, strong) QLRZoneView *zoneView;
@property (nonatomic, strong) QLRMenuView *menuView;
@property (nonatomic, strong) NSTimer *attachTimer;
@property (nonatomic, strong) UIImpactFeedbackGenerator *feedback;
@property (nonatomic, strong) UISelectionFeedbackGenerator *selectionFeedback;
@property (nonatomic, assign) CFTimeInterval selectionTime;
@property (nonatomic, weak) UIWindowScene *scene;
@property (nonatomic, strong) id gestureManager;
@property (nonatomic, strong) UIPanGestureRecognizer *gesture;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL active;
@property (nonatomic, assign) BOOL gestureEligible;
@property (nonatomic, assign) BOOL reachedFullReveal;
@property (nonatomic, assign) CGPoint touchStart;
@property (nonatomic, assign) BOOL menuOpening;
// The size the menu was laid out for, so turning the device with it out closes
// it instead of leaving a ring sized for the other orientation.
@property (nonatomic, assign) CGSize menuBoundsSize;

// The reveal, drawn on the display's clock: `targetProgress` is where the finger
// has asked the menu to be, `renderedProgress` where it is drawn.
@property (nonatomic, strong) CADisplayLink *dragLink;
@property (nonatomic, assign) CGFloat targetProgress;
@property (nonatomic, assign) CGFloat renderedProgress;
@property (nonatomic, assign) CGPoint latestPoint;
@property (nonatomic, assign) CFTimeInterval lastFrameTime;
@property (nonatomic, assign) NSInteger frameCount;
@property (nonatomic, assign) CFTimeInterval frameIntervalTotal;
@property (nonatomic, assign) CFTimeInterval frameWorkTotal;
// The period the display offered on each frame: 8.3 ms when Core Animation is
// drawing at 120 Hz, 16.7 ms when it is drawing at 60. Comparing it with the
// interval actually measured says whether a stutter is the display's rate or
// frames the main thread dropped.
@property (nonatomic, assign) CFTimeInterval displayPeriodTotal;
@property (nonatomic, assign) NSInteger displayPeriodCount;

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
    // Proof of what the screen offers and whether the plist key above was ever
    // asked for: 0 asks with a screen at 120 Hz means the reveal stays at 60.
    os_log(QLRHostLog(), "frame: screen max %ld Hz, plist key asked %lu times",
           (long)[UIScreen mainScreen].maximumFramesPerSecond, QLRFrameRatePlistAsks());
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

#pragma mark Display space

/// A point as the user sees it. The gesture's own view is fixed to SpringBoard's
/// portrait interface however the device is held, so a landscape drag has to be
/// carried into the screen's coordinate space or it lands nowhere near where the
/// finger is on the things that are drawn.
- (CGPoint)displayPointFromViewPoint:(CGPoint)point inView:(UIView *)view {
    if (view == nil) {
        return point;
    }
    CGPoint inWindow = [view convertPoint:point toView:nil];
    UIWindow *window = view.window;
    if (window == nil) {
        return inWindow;
    }
    return [window convertPoint:inWindow toCoordinateSpace:[UIScreen mainScreen].coordinateSpace];
}

/// The same for a rect: two corners carried across and squared up again, so a
/// quarter turn still comes back as an axis-aligned band.
- (CGRect)displayRectFromViewRect:(CGRect)rect inView:(UIView *)view {
    if (view == nil) {
        return rect;
    }
    CGPoint first = [self displayPointFromViewPoint:rect.origin inView:view];
    CGPoint second = [self displayPointFromViewPoint:CGPointMake(CGRectGetMaxX(rect), CGRectGetMaxY(rect))
                                              inView:view];
    CGFloat minX = MIN(first.x, second.x);
    CGFloat minY = MIN(first.y, second.y);
    return CGRectMake(minX, minY, MAX(first.x, second.x) - minX, MAX(first.y, second.y) - minY);
}

/// The space SpringBoard's own interface lives in, which is where the gesture
/// reports its touches: portrait bounds even while the display is turned.
- (CGRect)interfaceBounds {
    UIView *view = self.gesture.view;
    if (view != nil && view.bounds.size.width > 1.0) {
        return view.bounds;
    }
    UIWindowScene *scene = self.scene != nil ? self.scene : [self targetScene];
    return scene != nil ? scene.coordinateSpace.bounds : QLRDisplayBounds();
}

- (void)settingsDidChange {
    QLRSettings *settings = [QLRSettings shared];
    [settings reload];
    QLRWarmAppCache(settings.iconSize);
    os_log(QLRHostLog(),
           "settings: enabled %{public}d side %{public}s portrait %{public}.0fx%{public}.0f@%{public}.2f landscape %{public}.0fx%{public}.0f@%{public}.2f pull %{public}.0f icon %{public}.0f",
           settings.enabled, settings.leftSide ? "left" : "right",
           settings.triggerWidth, settings.triggerHeight, settings.triggerPosition,
           settings.landscapeTriggerWidth, settings.landscapeTriggerHeight,
           settings.landscapeTriggerPosition, settings.pullOutDistance, settings.iconSize);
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
    if (self.menuWindow != nil) {
        [self layoutContainerForScene:scene];
    }
    [self updateZoneOverlayForScene:scene];
    if (!settings.enabled) {
        [self dismissMenuAnimated:NO];
        if (self.gesture != nil && (self.scene != nil || self.gestureManager != nil)) {
            [self removeSystemGesture];
        }
        return;
    }

    // The display's own bounds, not the scene's: SpringBoard's scene never turns,
    // so its bounds read 430 x 932 in landscape too and the landscape branch
    // below would never be reached.
    if (QLRDisplayIsLandscape() && !settings.landscapeEnabled) {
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
    if (self.active && !CGSizeEqualToSize(self.menuBoundsSize, QLRDisplayBounds().size)) {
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

/// The band a drag may start in, in scene coordinates: the one place the
/// gesture, the overlay and the pane's numbers have to agree on, so it is
/// computed once and used by all of them.
- (CGRect)triggerZoneRectInBounds:(CGRect)bounds {
    QLRSettings *settings = [QLRSettings shared];
    // Each orientation keeps its own zone, so a landscape zone tuned for a
    // wide screen is never applied to a tall one.
    BOOL landscape = QLRDisplayIsLandscape();
    CGFloat width = landscape ? settings.landscapeTriggerWidth : settings.triggerWidth;
    CGFloat height = landscape ? settings.landscapeTriggerHeight : settings.triggerHeight;
    CGFloat position = landscape ? settings.landscapeTriggerPosition : settings.triggerPosition;
    CGFloat depth = MAX(6.0, width);
    CGFloat extent = CGRectGetHeight(bounds);
    CGFloat band = MIN(MAX(44.0, height), MAX(extent, 44.0));
    CGFloat travel = MAX(0.0, extent - band);
    CGFloat top = CGRectGetMinY(bounds) + MIN(MAX(position, 0.0), 1.0) * travel;
    CGFloat x = settings.leftSide ? CGRectGetMinX(bounds) : CGRectGetMaxX(bounds) - depth;
    return CGRectMake(x, top, depth, band);
}

- (BOOL)edgeEligibleAtPoint:(CGPoint)point {
    QLRSettings *settings = [QLRSettings shared];
    if (self.scene == nil || !settings.enabled) {
        return NO;
    }
    if (QLRDisplayIsLandscape() && !settings.landscapeEnabled) {
        return NO;
    }
    // A touch that starts further in belongs to the app in front.
    CGRect zone = [self triggerZoneRectInBounds:[self interfaceBounds]];
    return point.x >= CGRectGetMinX(zone) && point.x <= CGRectGetMaxX(zone) &&
           point.y >= CGRectGetMinY(zone) && point.y <= CGRectGetMaxY(zone);
}

/// Shows the band while the pane's switch is on, and nothing otherwise. It sits
/// under the menu and takes no touch, so it can never change what a drag does.
- (void)updateZoneOverlayForScene:(UIWindowScene *)scene {
    QLRSettings *settings = [QLRSettings shared];
    if (scene == nil) {
        [self.zoneView removeFromSuperview];
        self.zoneView = nil;
        return;
    }
    CGRect bounds = QLRDisplayBounds();
    BOOL landscape = bounds.size.width > bounds.size.height;
    // Each orientation has a switch of its own: the landscape band is tuned over
    // a while and usually wants the strip while the tall one does not.
    BOOL wanted = settings.enabled &&
                  (landscape ? (settings.landscapeEnabled && settings.showLandscapeTriggerZone)
                             : settings.showTriggerZone);

    if (!wanted) {
        [self.zoneView removeFromSuperview];
        self.zoneView = nil;
        return;
    }
    UIView *container = [self layoutContainerForScene:scene];
    if (self.zoneView == nil) {
        QLRZoneView *zone = [[QLRZoneView alloc] initWithFrame:CGRectZero];
        [container insertSubview:zone atIndex:0];
        self.zoneView = zone;
    } else if (self.zoneView.superview != container) {
        [container insertSubview:self.zoneView atIndex:0];
    }
    // The band is measured where the finger is (SpringBoard's portrait
    // interface), and drawn where the user sees it (the display): in landscape
    // the two differ by a quarter turn.
    CGRect band = [self triggerZoneRectInBounds:[self interfaceBounds]];
    self.zoneView.transform = CGAffineTransformIdentity;
    self.zoneView.frame = [self displayRectFromViewRect:band inView:self.gesture.view];
    self.zoneView.layer.cornerRadius = MIN(12.0, CGRectGetWidth(self.zoneView.frame) * 0.5);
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
    // Two readings of the same touch: where the finger is in SpringBoard's own
    // interface (which is where the band and the pull are measured, so that the
    // edge under the finger is the edge whatever way the device is held), and
    // where it is on the display the user is looking at (which is the space the
    // menu is drawn in).
    CGPoint scenePoint = [self scenePoint:point inView:pan.view];
    CGPoint displayPoint = [self displayPointFromViewPoint:point inView:pan.view];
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
            self.targetProgress = 0.0;
            self.renderedProgress = 0.0;
            self.latestPoint = [self displayPointFromViewPoint:start inView:pan.view];
            self.gestureEligible = [self edgeEligibleAtPoint:self.touchStart];
            os_log(QLRHostLog(), "gesture began %{public}.0f,%{public}.0f (display %{public}.0f,%{public}.0f) eligible %{public}d",
                   self.touchStart.x, self.touchStart.y,
                   self.latestPoint.x, self.latestPoint.y, self.gestureEligible);
            break;
        }
        case UIGestureRecognizerStateChanged:
            self.latestPoint = displayPoint;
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
            [self finishMenuAtPoint:displayPoint];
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
    QLRSettings *settings = [QLRSettings shared];
    CGFloat rawInward = settings.leftSide ? delta.x : -delta.x;
    // The pan begins a little after the finger went down, and that travel is not
    // part of its translation: it is added back, so the pull is counted from
    // where the finger really went down.
    CGFloat inward = rawInward + QLRPanTravelAllowance;

    if (!self.menuOpening) {
        // Two gates: the drag has to be inward and roughly sideways rather than
        // a scrub along the edge, and it has to be pulled out of the band by the
        // distance the pane asks for, so that a small wobble near the edge still
        // belongs to the app underneath.
        if (fabs(delta.x) < fabs(delta.y)) {
            return;
        }
        if (inward < settings.pullOutDistance) {
            return;
        }
        self.menuOpening = YES;
        os_log(QLRHostLog(), "opening: inward %{public}.0f of pull %{public}.0f, dy %{public}.0f",
               inward, settings.pullOutDistance, delta.y);
        [self beginMenuAtPoint:self.touchStart];
        if (self.menuView == nil) {
            return;
        }
        // The pull that opened it is the whole gesture: from here the menu opens
        // on its own and the finger only moves the highlight from tile to tile.
        self.targetProgress = 1.0;
        return;
    }
}

#pragma mark Reveal on the display's clock

- (void)startDragLink {
    [self stopDragLink];
    self.targetProgress = 0.0;
    self.renderedProgress = 0.0;
    self.lastFrameTime = 0.0;
    self.frameCount = 0;
    self.frameIntervalTotal = 0.0;
    self.frameWorkTotal = 0.0;
    self.displayPeriodTotal = 0.0;
    self.displayPeriodCount = 0;

    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(stepDrag:)];
    // 120 Hz where the screen has it: the reveal moves on the display's clock
    // instead of stepping once per touch sample.
    link.preferredFrameRateRange = CAFrameRateRangeMake(QLRMaxFrameRate * 0.5, QLRMaxFrameRate, QLRMaxFrameRate);
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.dragLink = link;
}

- (void)stopDragLink {
    [self.dragLink invalidate];
    self.dragLink = nil;
}

- (void)stepDrag:(CADisplayLink *)link {
    CFTimeInterval now = CACurrentMediaTime();
    if (self.lastFrameTime > 0.0) {
        self.frameIntervalTotal += now - self.lastFrameTime;
        self.frameCount += 1;
    }
    self.lastFrameTime = now;

    if (self.menuView == nil) {
        [self stopDragLink];
        return;
    }
    CFTimeInterval interval = link.targetTimestamp - link.timestamp;
    if (interval <= 0.0) {
        interval = 1.0 / QLRMaxFrameRate;
    }
    self.displayPeriodTotal += interval;
    self.displayPeriodCount += 1;
    // Ease towards the finger over about 55 ms: the gaps between touch samples
    // are filled in, and the motion reads as the finger's own rather than as a
    // series of jumps.
    CGFloat factor = 1.0 - exp(-interval / QLRRevealFollowTau);
    CGFloat current = self.renderedProgress;
    CGFloat next = current + (self.targetProgress - current) * factor;
    if (fabs(self.targetProgress - next) <= 0.0015) {
        next = self.targetProgress;
    }
    self.renderedProgress = next;

    CFTimeInterval work = CACurrentMediaTime();
    [self.menuView setProgress:next];
    self.frameWorkTotal += CACurrentMediaTime() - work;

    if (next < 0.98) {
        return;
    }
    if (!self.reachedFullReveal) {
        self.reachedFullReveal = YES;
        [self impact];
    }
    // Passing an icon is a pick of its own, so it ticks: the ring is invisible
    // enough that the finger needs to know when it is over something.
    NSInteger index = [self.menuView indexForPoint:self.latestPoint];
    BOOL onCenter = index < 0 && [self.menuView isPointInCenter:self.latestPoint];
    if (onCenter != self.menuView.centerHighlighted || index != self.menuView.highlightedIndex) {
        self.menuView.centerHighlighted = onCenter;
        self.menuView.highlightedIndex = index;
        if (index >= 0) {
            [self selection];
        }
    }
}

/// How the reveal actually ran, in the log: frames drawn, how far apart they
/// were, and how much of each frame the menu itself took. A stutter with a low
/// per-frame cost is the compositor's, a high one is the menu's.
- (void)logRevealFrames {
    if (self.frameCount <= 0) {
        return;
    }
    CGFloat average = (CGFloat)(self.frameIntervalTotal / (double)self.frameCount) * 1000.0;
    CGFloat work = (CGFloat)(self.frameWorkTotal / (double)self.frameCount) * 1000.0;
    CGFloat period = self.displayPeriodCount > 0
        ? (CGFloat)(self.displayPeriodTotal / (double)self.displayPeriodCount) * 1000.0
        : 0.0;
    os_log(QLRHostLog(), "reveal %ld frames, %{public}.2fms apart (%{public}.0f/s), display %{public}.2fms, %{public}.2fms of work per frame",
           (long)self.frameCount, average, average > 0.0 ? 1000.0 / average : 0.0, period, work);
}

#pragma mark Menu life

- (NSArray<QLRApp *> *)appsForSettings:(QLRSettings *)settings {
    NSArray<QLRApp *> *installed = QLRCachedUserApps();
    NSMutableArray<QLRApp *> *apps = [NSMutableArray array];
    for (NSString *entry in settings.itemBundleIDs) {
        if (apps.count >= QLRLayoutMaxItems) {
            break;
        }
        // An app or one of the built-in actions: both are chosen in the pane and
        // both are a tile on a ring.
        QLRApp *app = QLRAppForStoredEntry(entry);
        if (app != nil) {
            [apps addObject:app];
        }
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
    QLRApp *app = QLRAppForStoredEntry(bundleID);
    if (app.name.length == 0) {
        app.name = bundleID;
    }
    return app;
}

/// The window the menu is drawn in, made once and left up between gestures:
/// taking a window off screen and putting it back costs the first frames of the
/// reveal, and an empty clear window that takes no touch costs nothing. The
/// zone overlay lives in it too.
///
/// It is laid out for the display as it is held. A window's frame is in the
/// screen's coordinate space, so it is given the display's bounds:
/// SpringBoard's own scene is always the tall portrait one, and a menu sized to
/// it would sit off the screen in landscape.
- (UIView *)layoutContainerForScene:(UIWindowScene *)scene {
    CGRect bounds = QLRDisplayBounds();
    if (self.menuWindow == nil || self.menuWindow.windowScene != scene) {
        // A menu of the old scene cannot be carried over to a new one.
        [self.menuView removeFromSuperview];
        self.menuView = nil;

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
        window.hidden = NO;

        self.menuWindow = window;
        self.container = container;
        self.zoneView = nil;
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

    // Laid out for the display, not the scene: in landscape the scene is still
    // the tall portrait one, and a ring measured on it would be squeezed into
    // half the screen with the icons off the side. Points that arrive here are
    // already in display space, which is the space this view is drawn in.
    CGRect bounds = QLRDisplayBounds();
    NSArray<QLRApp *> *apps = [self appsForSettings:settings];
    if (apps.count == 0) {
        os_log(QLRHostLog(), "begin skipped: no apps");
        return;
    }

    QLRLayout layout = QLRMakeLayout(bounds.size,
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
    UIView *container = [self layoutContainerForScene:scene];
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
    self.menuBoundsSize = bounds.size;
    self.reachedFullReveal = NO;
    // The taptic engine is woken up now, so the buzz at full reveal comes at
    // once instead of after the engine has spun up.
    if ([QLRSettings shared].hapticsEnabled) {
        if (self.feedback == nil) {
            self.feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        }
        [self.feedback prepare];
    }
    // The menu opens on its own once the pull has cleared its threshold, so
    // there is no reveal distance to measure: the progress runs to 1 and the
    // finger only picks a tile.
    os_log(QLRHostLog(), "menu %ld items, radius %{public}.0f, icons %{public}.0f, center %{public}.0f,%{public}.0f, built %{public}.0fms",
           (long)apps.count, layout.maxRadius, layout.iconSize,
           layout.center.x, layout.center.y, (CACurrentMediaTime() - started) * 1000.0);
    // From here the reveal is drawn per display frame rather than per touch
    // sample, which is what makes it look like it follows the finger.
    [self startDragLink];
}

- (void)finishMenuAtPoint:(CGPoint)point {
    if (!self.active) {
        return;
    }
    [self stopDragLink];
    // The reveal eases towards the finger, so at a quick release it is a little
    // behind: it is put where the finger asked before the pick is measured.
    [self.menuView setProgress:self.targetProgress];
    self.renderedProgress = self.targetProgress;
    [self logRevealFrames];
    self.active = NO;

    NSString *chosen = nil;
    NSInteger index = -1;
    BOOL onCenter = NO;
    if (self.menuView != nil && self.menuView.progress >= 0.98) {
        index = [self.menuView indexForPoint:point];
        if (index >= 0) {
            NSArray<QLRApp *> *apps = self.menuView.apps;
            if (index < (NSInteger)apps.count) {
                chosen = apps[(NSUInteger)index].bundleID;
            }
        } else if ([self.menuView isPointInCenter:point]) {
            // The middle button is an app too: the finger reaches it on the way
            // in, and letting go there opens it.
            chosen = [QLRSettings shared].centerBundleID;
            onCenter = chosen.length > 0;
        }
    }

    if (chosen.length == 0) {
        os_log(QLRHostLog(), "released at %{public}.0f,%{public}.0f progress %{public}.2f index %ld center %{public}s -> no target",
               point.x, point.y, self.menuView.progress, (long)index, onCenter ? "yes" : "no");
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
/// With the pane's PullOver switch on, PullOver X is asked first to host the app
/// in its panel. Its API never blocks and answers on the main thread, so a
/// refusal can fall back to the normal launch from there.
///
/// `index` is the ring position the finger landed on, -1 for the centre button.
- (void)openBundleID:(NSString *)bundleID index:(NSInteger)index {
    if (bundleID.length == 0) {
        return;
    }
    NSString *where = index >= 0 ? [NSString stringWithFormat:@"index %ld", (long)index] : @"center";
    if (QLRIsActionBundleID(bundleID)) {
        // A built-in action is SpringBoard's own work, so it runs on
        // SpringBoard's thread, once the menu is already gone.
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL done = QLRPerformAction(bundleID);
            os_log(QLRHostLog(), "chose %{public}s (%{public}s, action %{public}s)", bundleID.UTF8String,
                   where.UTF8String, done ? "done" : "failed");
        });
        return;
    }

    // Read on the main thread, where the menu was asked for, so a launch that
    // runs a second later goes by the switch as it was then.
    BOOL wantsPullOver = [QLRSettings shared].pullOverEnabled;
    dispatch_async(QLRLaunchQueue(), ^{
        if (!wantsPullOver) {
            [self launchBundleIDNormally:bundleID where:where];
            return;
        }
        if (!QLRPullOverAvailable()) {
            os_log(QLRHostLog(), "pullover is not installed, opening %{public}s normally", bundleID.UTF8String);
            [self launchBundleIDNormally:bundleID where:where];
            return;
        }
        BOOL asked = QLRPullOverOpenBundleID(bundleID, ^(BOOL hosted) {
            if (hosted) {
                os_log(QLRHostLog(), "chose %{public}s (%{public}s, in the PullOver panel)",
                       bundleID.UTF8String, where.UTF8String);
                return;
            }
            // PullOver was off, busy or could not show it: the tap still opens
            // the app, full screen, rather than doing nothing.
            os_log(QLRHostLog(), "pullover declined %{public}s, opening it normally", bundleID.UTF8String);
            [self launchBundleIDNormally:bundleID where:where];
        });
        if (!asked) {
            [self launchBundleIDNormally:bundleID where:where];
        }
    });
}

/// The launch this tweak has always done: LaunchServices off the main thread,
/// and SpringBoard's own launcher only when that was refused. Runs on the launch
/// queue, so the caller need not be on it.
- (void)launchBundleIDNormally:(NSString *)bundleID where:(NSString *)where {
    dispatch_async(QLRLaunchQueue(), ^{
        if (QLROpenBundleID(bundleID)) {
            os_log(QLRHostLog(), "chose %{public}s (%{public}s, opened)", bundleID.UTF8String, where.UTF8String);
            return;
        }
        // SpringBoard's own launcher is main thread only, and only asked once
        // LaunchServices has refused the bundle id.
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL opened = QLROpenBundleIDFromSpringBoard(bundleID);
            os_log(QLRHostLog(), "chose %{public}s (%{public}s, %{public}s)", bundleID.UTF8String, where.UTF8String,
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
    [self stopDragLink];
    [self.menuView invalidate];
    // The menu view has to leave the container, or the next gesture would find
    // the last one still drawn under the new one: the window itself stays up.
    [self.menuView removeFromSuperview];
    self.menuView = nil;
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
    os_log(QLRHostLog(), "haptic impact fired");
}

/// The tick as a finger passes from one icon to the next. It goes through a
/// system sound rather than a feedback generator: a generator made in
/// SpringBoard comes back silent on some devices, while this one always plays.
- (void)selection {
    if (![QLRSettings shared].hapticsEnabled) {
        return;
    }
    if (self.selectionTime > 0.0 && CACurrentMediaTime() - self.selectionTime < 0.045) {
        return;
    }
    self.selectionTime = CACurrentMediaTime();
    AudioServicesPlaySystemSound(1519);
    os_log(QLRHostLog(), "haptic selection fired");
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
