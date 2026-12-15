// SPDX-License-Identifier: MIT
#import "QLRHost.h"

#import <os/log.h>
#import <objc/message.h>
#import <AudioToolbox/AudioToolbox.h>

#import "QLRApps.h"
#import "QLRDisplaySpace.h"
#import "QLRFrameRate.h"
#import "QLRLayout.h"
#import "QLRMenuView.h"
#import "QLRPullOver.h"
#import "QLRSearchPanel.h"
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
// The band a drag has to start in is drawn exactly, but read with this much slack
// on every side. A thumb used one-handed comes in at an angle and lands a few
// points off the edge it aimed at, and the strip is a guide rather than a target:
// a zone that only answered a stylus-exact touch is a zone that never fires.
static const CGFloat QLRTriggerSlack = 14.0;
// How much of a drag has to point away from the edge, as a share of its length,
// for it to be this gesture and not the app's scrolling. The thumb of the hand
// holding the phone comes in along an arc, so it travels as far along the edge as
// it does across it: asking the inward part to be the longer axis answered no to
// a swipe that was plainly meant. A vertical scrub has almost no inward part and
// is still refused.
static const CGFloat QLRInwardShare = 0.4;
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

/// The menu's own window: it is drawn above whatever app is in front, and takes
/// no touch — so the finger that opened it keeps driving the gesture — until a
/// panel is opened, which is a view a finger has to tap.
@interface QLRMenuWindow : UIWindow
/// YES while a panel is up: the window becomes key and answers hit tests, so
/// taps reach the panel's icons instead of the app underneath.
@property (nonatomic, assign, getter=isTouchable) BOOL touchable;
@end

@implementation QLRMenuWindow

- (BOOL)canBecomeKeyWindow {
    return self.touchable;
}

/// No touch belongs to this window unless a panel is up, and it says so itself: a
/// `UIWindow` that finds no subview under a point answers with itself, which would
/// swallow every tap meant for the home screen icons under it. Answering nil hands
/// the touch to the window below.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.touchable) {
        return nil;
    }
    return [super hitTest:point withEvent:event];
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

@interface QLRHost () <QLRMenuViewDelegate, QLRSearchPanelDelegate, UIGestureRecognizerDelegate>

@property (nonatomic, strong) QLRMenuWindow *menuWindow;
/// The search pad the 「搜索台」 tile opens, while it is up.
@property (nonatomic, strong) QLRSearchPanel *searchPanel;
@property (nonatomic, strong) UIView *container;
// One per active edge, so "both" draws two strips and each keeps its place
// across a re-layout instead of being rebuilt every tick.
@property (nonatomic, strong) NSMutableArray<QLRZoneView *> *zoneViews;
@property (nonatomic, strong) QLRMenuView *menuView;
/// The panel's own ring while it is up, the entry it was opened from
/// (`panel:1` … `panel:3`), and the display it was laid out for.
@property (nonatomic, strong) QLRMenuView *panelView;
@property (nonatomic, copy) NSString *panelEntry;
@property (nonatomic, assign) CGSize panelBoundsSize;
/// The one tap that picks an icon of an open panel, or closes it.
@property (nonatomic, strong) UITapGestureRecognizer *panelTap;
@property (nonatomic, strong) UIView *launchToast;
@property (nonatomic, assign) NSUInteger launchToastGeneration;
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
// Which edge this drag is being pulled from: with both edges live it is the one
// the finger went down near, and it decides which way counts as inward.
@property (nonatomic, assign) BOOL dragFromLeft;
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

// The shape and turn the menu window was measured into, and the display and
// system turn that measurement was made for: refreshStrip lays the window out
// every tick, and measuring again each time would spend a window resize a second
// on an answer that only changes when the display or the rotation lock does.
@property (nonatomic, assign) BOOL windowShapeKnown;
@property (nonatomic, assign) CGSize windowShapeDisplay;
@property (nonatomic, assign) CGSize windowShapeScene;

- (void)settingsDidChange;
- (void)presentSearchPanel;
- (void)dismissSearchPanel;
- (void)presentPanelForEntry:(NSString *)entry;
- (void)dismissPanelAnimated:(BOOL)animated completion:(void (^)(void))completion;
- (void)handlePanelTap:(UITapGestureRecognizer *)tap;
- (void)showLaunchToastForBundleID:(NSString *)bundleID;
- (void)showToastWithIcon:(UIImage *)icon name:(NSString *)name status:(NSString *)status;
- (void)sizeWindowForDisplay:(CGRect)display inScene:(UIWindowScene *)scene;
- (void)placeContainerForDisplay:(CGRect)display inScene:(UIWindowScene *)scene;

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

static void QLRHostShortcutsRefreshRequested(CFNotificationCenterRef center,
                                             void *observer,
                                             CFNotificationName name,
                                             const void *object,
                                             CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        QLRRefreshShortcutCache();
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
    // The pane lists the apps' own shortcuts and cannot read them itself, so
    // SpringBoard collects them here, once at start, and again whenever the pane
    // asks for a fresh list.
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge const void *)self,
                                    QLRHostShortcutsRefreshRequested,
                                    (__bridge CFStringRef)QLRShortcutsRefreshNotificationString(),
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    QLRRefreshShortcutCache();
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

- (void)settingsDidChange {
    QLRSettings *settings = [QLRSettings shared];
    [settings reload];
    QLRWarmAppCache(settings.iconSize);
    os_log(QLRHostLog(),
           "settings: enabled %{public}d side %{public}s portrait %{public}.0fx%{public}.0f@%{public}.2f landscape %{public}.0fx%{public}.0f@%{public}.2f pull %{public}.0f sensitivity %{public}.2f icon %{public}.0f",
           settings.enabled,
           settings.side == QLRTriggerSideLeft ? "left"
                                                : (settings.side == QLRTriggerSideBoth ? "both" : "right"),
           settings.triggerWidth, settings.triggerHeight, settings.triggerPosition,
           settings.landscapeTriggerWidth, settings.landscapeTriggerHeight,
           settings.landscapeTriggerPosition, settings.pullOutDistance,
           settings.triggerSensitivity, settings.iconSize);
    [self dismissSearchPanel];
    [self dismissMenuAnimated:NO];
    // The panel's items are read from the settings the same way the ring's are, so
    // a change closes whatever panel was up rather than leaving the old one.
    [self dismissPanelAnimated:NO completion:nil];
    [self refreshStrip];
}

#pragma mark Search pad

/// The 「搜索台」 tile opens the pad instead of doing anything at once: its own
/// window with a field and a list of every installed app, so the menu can be
/// gone first.
- (void)presentSearchPanel {
    if (self.searchPanel != nil) {
        return;
    }
    UIWindowScene *scene = [self targetScene];
    if (scene == nil) {
        os_log(QLRHostLog(), "search pad: no scene");
        return;
    }
    if (self.active) {
        [self dismissMenuAnimated:NO];
    }
    QLRSearchPanel *panel = [QLRSearchPanel presentInScene:scene];
    if (panel == nil) {
        os_log(QLRHostLog(), "search pad: not presented");
        return;
    }
    panel.delegate = self;
    self.searchPanel = panel;
}

- (void)dismissSearchPanel {
    [self.searchPanel dismiss];
    self.searchPanel = nil;
}

- (void)searchPanel:(QLRSearchPanel *)panel didChooseBundleID:(NSString *)bundleID {
    self.searchPanel = nil;
    [self openBundleID:bundleID index:-1];
}

- (void)searchPanelDidRequestDismiss:(QLRSearchPanel *)panel {
    self.searchPanel = nil;
    os_log(QLRHostLog(), "search pad dismissed");
}

#pragma mark - Panels

/// The items of the panel `entry` names, in the order the pane stored them.
- (NSArray<QLRApp *> *)appsForPanelEntry:(NSString *)entry {
    NSInteger number = QLRPanelNumberForEntry(entry);
    if (number == 0) {
        return @[];
    }
    NSMutableArray<QLRApp *> *apps = [NSMutableArray array];
    for (NSString *stored in [[QLRSettings shared] panelItemBundleIDsAtIndex:number]) {
        if (apps.count >= QLRLayoutMaxItems) {
            break;
        }
        QLRApp *app = QLRAppForStoredEntry(stored);
        if (app != nil) {
            [apps addObject:app];
        }
    }
    return apps;
}

/// Opens the panel a `panel:1` … `panel:3` tile stands for, as a ring of its own
/// in the middle of the screen. The main menu is gone by then, and this one takes
/// a touch: a tile of a panel is tapped, not dragged at.
- (void)presentPanelForEntry:(NSString *)entry {
    [self dismissMenuAnimated:NO];
    [self dismissPanelAnimated:NO completion:nil];

    QLRSettings *settings = [QLRSettings shared];
    if (!settings.enabled || QLRPanelNumberForEntry(entry) == 0 ||
        self.container == nil || self.menuWindow == nil) {
        return;
    }

    QLRApp *panelApp = QLRAppForStoredEntry(entry);
    NSString *panelName = panelApp.name.length > 0 ? panelApp.name : entry;
    NSArray<QLRApp *> *apps = [self appsForPanelEntry:entry];
    if (apps.count == 0) {
        // A panel with nothing on it is the one case that needs saying out loud:
        // the finger picked a tile and nothing would happen.
        os_log(QLRHostLog(), "panel %{public}s: no items", entry.UTF8String);
        [self showToastWithIcon:QLRIconForBundleID(entry, 30.0) name:panelName status:@"还没有条目"];
        return;
    }

    CGRect bounds = QLRDisplayBounds();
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

    QLRMenuView *panel = [[QLRMenuView alloc] initWithApps:apps
                                                    layout:layout
                                            animationStyle:settings.animationStyle
                                                 centerApp:[self centerAppForSettings:settings]];
    panel.frame = bounds;
    // The edge-fly style leaves from the middle here: a panel is opened by a
    // release, so there is no finger position in its own space to fly from.
    panel.originPoint = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    panel.delegate = self;
    panel.interactive = YES;
    [panel setProgress:0.0];
    [self.container addSubview:panel];

    self.panelView = panel;
    self.panelEntry = [entry copy];
    self.panelBoundsSize = bounds.size;

    // From here the window is the panel's: it answers hit tests, and the container
    // under it takes the tap that picks an icon or closes the panel.
    [self.container setUserInteractionEnabled:YES];
    self.menuWindow.touchable = YES;
    self.menuWindow.hidden = NO;
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                         action:@selector(handlePanelTap:)];
    [self.container addGestureRecognizer:tap];
    self.panelTap = tap;

    [panel animateProgressTo:1.0 duration:QLRCloseDuration / MAX(0.1, settings.animationSpeed) * 1.6
                  completion:nil];
    os_log(QLRHostLog(), "panel %{public}s opened: %ld items, radius %{public}.0f",
           entry.UTF8String, (long)apps.count, layout.maxRadius);
}

/// One tap on an open panel: an icon opens what it stands for, the middle button
/// opens the centre's app, and anything else closes the panel.
- (void)handlePanelTap:(UITapGestureRecognizer *)tap {
    QLRMenuView *panel = self.panelView;
    if (panel == nil || tap.state != UIGestureRecognizerStateEnded) {
        return;
    }
    CGPoint point = [tap locationInView:panel];
    NSString *chosen = nil;
    NSInteger index = [panel indexForPoint:point];
    if (index >= 0 && index < (NSInteger)panel.apps.count) {
        chosen = panel.apps[(NSUInteger)index].bundleID;
    } else if ([panel isPointInCenter:point]) {
        chosen = [QLRSettings shared].centerBundleID;
    }

    if (chosen.length == 0) {
        os_log(QLRHostLog(), "panel %{public}s: tap at %{public}.0f,%{public}.0f outside -> closed",
               self.panelEntry.UTF8String, point.x, point.y);
        [self dismissPanelAnimated:YES completion:nil];
        return;
    }

    [self impact];
    NSString *bundleID = [chosen copy];
    os_log(QLRHostLog(), "panel %{public}s: chose %{public}s (index %ld)",
           self.panelEntry.UTF8String, bundleID.UTF8String, (long)index);
    // The panel goes before anything opens, as the main menu does.
    [self dismissPanelAnimated:NO completion:nil];
    [self openBundleID:bundleID index:index];
}

- (void)dismissPanelAnimated:(BOOL)animated completion:(void (^)(void))completion {
    QLRMenuView *panel = self.panelView;
    self.panelView = nil;
    self.panelEntry = nil;
    self.panelBoundsSize = CGSizeZero;
    if (self.panelTap != nil) {
        [self.container removeGestureRecognizer:self.panelTap];
        self.panelTap = nil;
    }
    // The window goes back to taking no touch, whatever happens to the view: a
    // menu window left answering hit tests would swallow the home screen's taps.
    [self.container setUserInteractionEnabled:NO];
    self.menuWindow.touchable = NO;

    if (panel == nil) {
        if (completion != nil) {
            completion();
        }
        return;
    }
    void (^finish)(void) = ^{
        [panel invalidate];
        [panel removeFromSuperview];
        if (completion != nil) {
            completion();
        }
    };
    if (!animated) {
        finish();
        return;
    }
    NSTimeInterval duration = QLRCloseDuration / MAX(0.1, [QLRSettings shared].animationSpeed);
    [panel animateProgressTo:0.0 duration:duration completion:^{
        dispatch_async(dispatch_get_main_queue(), finish);
    }];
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
        [self dismissPanelAnimated:NO completion:nil];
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
        [self dismissPanelAnimated:NO completion:nil];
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
    if (self.searchPanel != nil && !CGSizeEqualToSize(self.searchPanel.displaySize, QLRDisplayBounds().size)) {
        // Turned while the pad was out: it was laid out for the old display.
        [self dismissSearchPanel];
    }
    if (self.panelView != nil && !CGSizeEqualToSize(self.panelBoundsSize, QLRDisplayBounds().size)) {
        // Turned while a panel was out: it was laid out for the old display.
        [self dismissPanelAnimated:NO completion:nil];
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

/// The band a drag may start in, in the display's own coordinates: the one
/// place the gesture, the overlay and the pane's numbers have to agree on, so it
/// is computed once and used by all of them. Left and right are the edges the
/// user sees, so in landscape this is a band down one of the short edges.
- (CGRect)triggerZoneRectInBounds:(CGRect)bounds fromLeft:(BOOL)left {
    QLRSettings *settings = [QLRSettings shared];
    // Each orientation keeps its own zone, so a landscape zone tuned for a
    // wide screen is never applied to a tall one.
    BOOL landscape = QLRDisplayIsLandscape();
    CGFloat width = landscape ? settings.landscapeTriggerWidth : settings.triggerWidth;
    CGFloat height = landscape ? settings.landscapeTriggerHeight : settings.triggerHeight;
    CGFloat position = landscape ? settings.landscapeTriggerPosition : settings.triggerPosition;
    // The pane's sensitivity widens the band rather than being a separate number:
    // the drawn strip is then exactly what answers, so what the overlay shows and
    // what a drag has to hit can never drift apart.
    CGFloat depth = MAX(6.0, width * settings.triggerSensitivity);
    CGFloat extent = CGRectGetHeight(bounds);
    CGFloat band = MIN(MAX(44.0, height), MAX(extent, 44.0));
    CGFloat travel = MAX(0.0, extent - band);
    CGFloat top = CGRectGetMinY(bounds) + MIN(MAX(position, 0.0), 1.0) * travel;
    CGFloat x = left ? CGRectGetMinX(bounds) : CGRectGetMaxX(bounds) - depth;
    return CGRectMake(x, top, depth, band);
}

/// Every band the pane asks for: one, or two when the edge is set to both. The
/// gesture, the eligibility test and the drawn overlay all go through this, so
/// the two sides can never disagree about where the band is.
- (NSArray<NSValue *> *)triggerZoneRectsInBounds:(CGRect)bounds {
    QLRSettings *settings = [QLRSettings shared];
    NSMutableArray<NSValue *> *rects = [NSMutableArray arrayWithCapacity:2];
    if (settings.side != QLRTriggerSideRight) {
        [rects addObject:[NSValue valueWithCGRect:[self triggerZoneRectInBounds:bounds fromLeft:YES]]];
    }
    if (settings.side != QLRTriggerSideLeft) {
        [rects addObject:[NSValue valueWithCGRect:[self triggerZoneRectInBounds:bounds fromLeft:NO]]];
    }
    return rects;
}

/// Whether a touch down at this display point went down on the left edge. With
/// both edges active the screen's own middle decides; with one edge there is
/// only one answer, whatever the point says.
- (BOOL)startSideIsLeftAtPoint:(CGPoint)point {
    QLRSettings *settings = [QLRSettings shared];
    if (settings.side == QLRTriggerSideLeft) {
        return YES;
    }
    if (settings.side == QLRTriggerSideRight) {
        return NO;
    }
    return point.x < CGRectGetMidX(QLRDisplayBounds());
}

- (BOOL)edgeEligibleAtPoint:(CGPoint)point {
    QLRSettings *settings = [QLRSettings shared];
    if (self.scene == nil || !settings.enabled) {
        return NO;
    }
    if (QLRDisplayIsLandscape() && !settings.landscapeEnabled) {
        return NO;
    }
    // A touch that starts further in belongs to the app in front. The point is
    // a display point, so the band is too: the edge under the finger is the edge
    // the user sees, whichever way the device is turned.
    CGRect bounds = QLRDisplayBounds();
    CGFloat slack = QLRTriggerSlack * settings.triggerSensitivity;
    // The drawn band, plus the slack of a thumb: inward from the edge it is on,
    // and a little past each end. Clamped to the screen, so a band that runs the
    // whole edge cannot reach off it.
    for (NSValue *value in [self triggerZoneRectsInBounds:bounds]) {
        CGRect zone = value.CGRectValue;
        CGFloat depth = MIN(CGRectGetWidth(bounds), CGRectGetWidth(zone) + slack);
        BOOL left = CGRectGetMinX(zone) < CGRectGetMidX(bounds);
        CGFloat inner = left ? CGRectGetMinX(bounds) : CGRectGetMaxX(bounds) - depth;
        CGFloat top = MAX(CGRectGetMinY(bounds), CGRectGetMinY(zone) - slack);
        CGFloat bottom = MIN(CGRectGetMaxY(bounds), CGRectGetMaxY(zone) + slack);
        if (point.x >= inner && point.x <= inner + depth &&
            point.y >= top && point.y <= bottom) {
            return YES;
        }
    }
    return NO;
}

/// Shows the band while the pane's switch is on, and nothing otherwise. It sits
/// under the menu and takes no touch, so it can never change what a drag does.
- (void)updateZoneOverlayForScene:(UIWindowScene *)scene {
    QLRSettings *settings = [QLRSettings shared];
    NSArray<NSValue *> *bands = @[];
    if (scene != nil) {
        CGRect bounds = QLRDisplayBounds();
        BOOL landscape = bounds.size.width > bounds.size.height;
        // Each orientation has a switch of its own: the landscape band is tuned
        // over a while and usually wants the strip while the tall one does not.
        BOOL wanted = settings.enabled &&
                      (landscape ? (settings.landscapeEnabled && settings.showLandscapeTriggerZone)
                                 : settings.showTriggerZone);
        if (wanted) {
            bands = [self triggerZoneRectsInBounds:bounds];
        }
    }

    if (bands.count == 0) {
        for (QLRZoneView *zone in self.zoneViews) {
            [zone removeFromSuperview];
        }
        [self.zoneViews removeAllObjects];
        return;
    }
    UIView *container = [self layoutContainerForScene:scene];
    if (self.zoneViews == nil) {
        self.zoneViews = [NSMutableArray arrayWithCapacity:bands.count];
    }
    while (self.zoneViews.count < bands.count) {
        QLRZoneView *zone = [[QLRZoneView alloc] initWithFrame:CGRectZero];
        [container insertSubview:zone atIndex:0];
        [self.zoneViews addObject:zone];
    }
    while (self.zoneViews.count > bands.count) {
        [self.zoneViews.lastObject removeFromSuperview];
        [self.zoneViews removeLastObject];
    }
    // The band is already in the space the overlay is drawn in, so it goes down
    // as it is: in landscape that puts each one against a short edge.
    [bands enumerateObjectsUsingBlock:^(NSValue *value, NSUInteger index, BOOL *stop) {
        QLRZoneView *zone = self.zoneViews[index];
        if (zone.superview != container) {
            [container insertSubview:zone atIndex:0];
        }
        zone.transform = CGAffineTransformIdentity;
        zone.frame = value.CGRectValue;
        zone.layer.cornerRadius = MIN(12.0, CGRectGetWidth(zone.frame) * 0.5);
    }];
}

// A touch anywhere else must reach the app in front untouched, so the gesture
// only ever begins in the edge band.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (recognizer != self.gesture) {
        return YES;
    }
    // While the search pad is up the edge must reach it, not the menu.
    if (self.searchPanel != nil) {
        return NO;
    }
    CGPoint point = [recognizer locationInView:recognizer.view];
    UIPanGestureRecognizer *pan = [recognizer isKindOfClass:[UIPanGestureRecognizer class]]
                                      ? (UIPanGestureRecognizer *)recognizer
                                      : nil;
    CGPoint translation = pan != nil ? [pan translationInView:nil] : CGPointZero;
    CGPoint start = CGPointMake(point.x - translation.x, point.y - translation.y);
    CGPoint displayStart = [self displayPointFromViewPoint:start inView:recognizer.view];
    BOOL eligible = [self edgeEligibleAtPoint:displayStart];
    if (eligible) {
        os_log(QLRHostLog(), "edge drag at %{public}.0f,%{public}.0f", displayStart.x, displayStart.y);
    }
    return eligible;
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint point = [pan locationInView:pan.view];
    // One reading of the touch, in the space the menu is drawn in and the band
    // is defined in: the gesture's own view is fixed to SpringBoard's portrait
    // interface, so a landscape drag has to be carried across or it lands
    // nowhere near the finger.
    CGPoint displayPoint = [self displayPointFromViewPoint:point inView:pan.view];
    // A pan only begins after the finger has already travelled, so the touch
    // down point is the location minus the travel so far: counting from where
    // UIGestureRecognizer noticed the drag would lose the first ~10 points and
    // leave the menu a little short of unfurled.
    CGPoint translation = [pan translationInView:nil];
    CGPoint delta = CGPointMake(displayPoint.x - self.touchStart.x, displayPoint.y - self.touchStart.y);

    switch (pan.state) {
        case UIGestureRecognizerStateBegan: {
            CGPoint start = CGPointMake(point.x - translation.x, point.y - translation.y);
            self.touchStart = [self displayPointFromViewPoint:start inView:pan.view];
            delta = CGPointZero;
            self.menuOpening = NO;
            self.targetProgress = 0.0;
            self.renderedProgress = 0.0;
            self.latestPoint = self.touchStart;
            // With both bands live, the finger's own side picks the edge; the
            // rest of the drag counts inward from that one only.
            self.dragFromLeft = [self startSideIsLeftAtPoint:self.touchStart];
            self.gestureEligible = [self edgeEligibleAtPoint:self.touchStart];
            os_log(QLRHostLog(), "gesture began %{public}.0f,%{public}.0f eligible %{public}d",
                   self.touchStart.x, self.touchStart.y, self.gestureEligible);
            break;
        }
        case UIGestureRecognizerStateChanged:
            self.latestPoint = displayPoint;
            [self dragByDelta:delta];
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
                           self.dragFromLeft ? delta.x : -delta.x);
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

- (void)dragByDelta:(CGPoint)delta {
    if (!self.gestureEligible) {
        return;
    }
    QLRSettings *settings = [QLRSettings shared];
    CGFloat rawInward = self.dragFromLeft ? delta.x : -delta.x;
    // The pan begins a little after the finger went down, and that travel is not
    // part of its translation: it is added back, so the pull is counted from
    // where the finger really went down.
    CGFloat inward = rawInward + QLRPanTravelAllowance;
    // The pane's sensitivity shortens the pull the menu asks for, so the same
    // finger travel opens the menu sooner.
    CGFloat pull = MAX(12.0, settings.pullOutDistance / settings.triggerSensitivity);

    if (!self.menuOpening) {
        // Two gates: the drag has to point away from the edge rather than run
        // along it (or straight up out of the corner, which is the system's own
        // home gesture), and it has to be pulled out of the band by the distance
        // the pane asks for, so that a small wobble near the edge still belongs
        // to the app underneath.
        CGFloat length = sqrt(delta.x * delta.x + delta.y * delta.y);
        if (length < 1.0 || rawInward < QLRInwardShare * length) {
            return;
        }
        if (inward < pull) {
            return;
        }
        self.menuOpening = YES;
        os_log(QLRHostLog(), "opening: inward %{public}.0f of pull %{public}.0f, dy %{public}.0f",
               inward, pull, delta.y);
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
    // series of jumps. The pane's animation speed shortens the same window, so a
    // menu set to 200% gets there in half the time and a close matches it.
    CGFloat speed = MAX(0.1, [QLRSettings shared].animationSpeed);
    CGFloat factor = 1.0 - exp(-interval / (QLRRevealFollowTau / speed));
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
/// It is laid out for the display as it is held, and how SpringBoard reaches a
/// hand-wide display differs with the rotation lock: unlocked, the system turns
/// its own portrait windows; locked in front of a wide app, nothing is turned at
/// all. Which of the two is true here is measured in
/// `sizeWindowForDisplay:inScene:`, so the menu is not laid out for a screen it
/// is not on.
- (UIView *)layoutContainerForScene:(UIWindowScene *)scene {
    CGRect bounds = QLRDisplayBounds();
    CGRect sceneBounds = scene.coordinateSpace.bounds;
    if (self.menuWindow == nil || self.menuWindow.windowScene != scene) {
        // A menu of the old scene cannot be carried over to a new one.
        [self.menuView removeFromSuperview];
        self.menuView = nil;

        QLRRootViewController *root = [[QLRRootViewController alloc] init];
        UIView *host = [[UIView alloc] initWithFrame:sceneBounds];
        host.backgroundColor = [UIColor clearColor];
        host.userInteractionEnabled = NO;
        // The scene's size is the root view's, so the container is a subview of
        // its own: it is the display's size and is turned to sit in the scene.
        UIView *container = [[UIView alloc] initWithFrame:bounds];
        container.backgroundColor = [UIColor clearColor];
        // The finger belongs to the system gesture; the menu only shows what it does.
        container.userInteractionEnabled = NO;
        [host addSubview:container];
        root.view = host;

        QLRMenuWindow *window = [[QLRMenuWindow alloc] initWithWindowScene:scene];
        window.rootViewController = root;
        window.frame = sceneBounds;
        window.backgroundColor = [UIColor clearColor];
        window.opaque = NO;
        window.windowLevel = UIWindowLevelStatusBar + 3;
        window.hidden = NO;

        self.menuWindow = window;
        self.container = container;
        // The strips belonged to the window that just went; the next overlay pass
        // builds them again in this container.
        [self.zoneViews removeAllObjects];
        self.windowShapeKnown = NO;
        [self placeContainerForDisplay:bounds inScene:scene];
        return container;
    }
    [self placeContainerForDisplay:bounds inScene:scene];
    return self.container;
}

/// Gives the menu window the shape and the place that make it cover the whole
/// screen in every orientation.
///
/// The window is the scene's own rectangle — 430 x 932 whether the device is
/// held upright or wide — because that is how a window hangs in SpringBoard's
/// scene, and it is the one arrangement measured to cover the screen exactly
/// (map identity, nothing hanging outside). What changes in landscape is not
/// this window but the map it reports into display space: a quarter turn, which
/// `placeContainerForDisplay:` then undoes for the menu's contents.
///
/// Window geometry is not a place to be clever: a transformed window, or one
/// given the display's own 932 x 430 shape, was measured on this device as
/// landing 251 pt up and to the left, which is the bottom-left corner the menu
/// was found in. So: the scene's bounds, no transform of our own.
- (void)sizeWindowForDisplay:(CGRect)display inScene:(UIWindowScene *)scene {
    if (self.menuWindow == nil) {
        return;
    }
    CGRect sceneBounds = scene.coordinateSpace.bounds;
    if (CGRectIsEmpty(sceneBounds)) {
        sceneBounds = display;
    }
    if (self.windowShapeKnown
        && CGSizeEqualToSize(self.windowShapeDisplay, display.size)
        && CGSizeEqualToSize(self.windowShapeScene, sceneBounds.size)) {
        return;
    }

    self.menuWindow.transform = CGAffineTransformIdentity;
    self.menuWindow.bounds = CGRectMake(0, 0, sceneBounds.size.width, sceneBounds.size.height);
    self.menuWindow.center = CGPointMake(CGRectGetMidX(sceneBounds), CGRectGetMidY(sceneBounds));

    // The root view is the window's content: give it the window's own size, so a
    // root view still sized for an earlier scene does not clip the menu.
    UIView *host = self.container.superview;
    if (host != nil) {
        host.frame = CGRectMake(0, 0, sceneBounds.size.width, sceneBounds.size.height);
    }

    self.windowShapeKnown = YES;
    self.windowShapeDisplay = display.size;
    self.windowShapeScene = sceneBounds.size;
}

/// Sizes the container to the display and gives it the turn that carries the
/// display's space into the window's. The menu inside it, the zone strip and
/// every point the gesture hands over are in display space, so this is the one
/// place that knows how the two spaces relate.
- (void)placeContainerForDisplay:(CGRect)display inScene:(UIWindowScene *)scene {
    [self sizeWindowForDisplay:display inScene:scene];

    UIView *into = self.container.superview ?: self.menuWindow;
    CGAffineTransform transform = QLRDisplayToViewTransform(into, display);
    CGPoint middle = CGPointMake(display.size.width * 0.5, display.size.height * 0.5);
    // A view turns its bounds about its anchor point and then puts the result at
    // its position, with the transform's own translation added on top: content
    // lands at `position + transform(p - anchor)`. Handing the view the whole
    // map — translation included — therefore moved the menu one more window
    // height than the map asked for, which is what put the strip a whole screen
    // away from the band the finger starts in. So the view only ever gets the
    // turn, and the position carries the rest: `map(anchor)`, translation and
    // all.
    CGAffineTransform turn = CGAffineTransformMake(transform.a, transform.b,
                                                   transform.c, transform.d, 0, 0);
    CGPoint placed = CGPointApplyAffineTransform(middle, transform);
    self.container.transform = CGAffineTransformIdentity;
    self.container.bounds = CGRectMake(0, 0, display.size.width, display.size.height);
    self.container.transform = turn;
    self.container.center = placed;
}

- (void)beginMenuAtPoint:(CGPoint)point {
    [self dismissMenuAnimated:NO];
    // A new pull from the edge puts any open panel away first: the two are never
    // on screen together.
    [self dismissPanelAnimated:NO completion:nil];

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
    // The icons of the edge-fly style leave from where the finger went down, in
    // the band the gesture came in from. Both are display space, which is the
    // space the menu view is drawn in.
    menu.originPoint = point;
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
    // A panel is not opened like an app: the menu turns into the panel's own ring
    // in the middle of the screen, and that ring takes the next tap.
    if (QLRPanelNumberForEntry(chosen) > 0) {
        NSString *entry = [chosen copy];
        [self tearDownMenu];
        [self presentPanelForEntry:entry];
        return;
    }
    // The menu goes at once, and the launch is asked for off this thread, so
    // SpringBoard's own opening animation never shares a frame with the menu's
    // teardown. Waiting for the close animation first is what used to make
    // opening an app feel stuck.
    NSString *bundleID = [chosen copy];
    [self tearDownMenu];
    [self openBundleID:bundleID index:index];
}

#pragma mark - Opening

/// Shows a short, non-interactive app-name toast in the persistent menu window.
- (void)showLaunchToastForBundleID:(NSString *)bundleID {
    if (![QLRSettings shared].showLaunchToast || bundleID.length == 0) {
        return;
    }
    QLRApp *app = QLRAppForStoredEntry(bundleID);
    NSString *appName = app.name.length > 0 ? app.name : bundleID;
    // A system action is selected rather than opened, and a Wi-Fi or Bluetooth
    // tile reads oddly as "opening": the small line above the name says so, while
    // apps, the centre, URL tiles and shortcuts all open something.
    [self showToastWithIcon:QLRIconForBundleID(bundleID, 30.0)
                       name:appName
                     status:(QLRIsActionBundleID(bundleID) ? @"已选择" : @"正在打开")];
}

/// The toast itself: an icon, a small status line and a name. Kept separate from
/// the launch toast so a message that is not a launch — an empty panel — can say
/// so on the same card, whether or not the launch toast is switched on.
- (void)showToastWithIcon:(UIImage *)icon name:(NSString *)appName status:(NSString *)status {
    if (appName.length == 0 || self.container == nil || self.menuWindow == nil) {
        return;
    }
    UIFont *nameFont = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    CGFloat maxWidth = MAX(160.0, CGRectGetWidth(self.container.bounds) - 32.0);
    CGFloat textWidthLimit = MAX(80.0, maxWidth - 74.0);
    CGFloat textWidth = MIN(textWidthLimit, [appName sizeWithAttributes:@{ NSFontAttributeName: nameFont }].width);
    CGFloat toastWidth = MIN(maxWidth, MAX(MIN(184.0, maxWidth), 74.0 + MAX(80.0, textWidth)));
    CGFloat toastHeight = 60.0;
    CGRect bounds = self.container.bounds;

    self.launchToastGeneration++;
    NSUInteger generation = self.launchToastGeneration;
    [self.launchToast.layer removeAllAnimations];
    [self.launchToast removeFromSuperview];
    self.launchToast = nil;

    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark];
    UIVisualEffectView *toast = [[UIVisualEffectView alloc] initWithEffect:blur];
    toast.frame = CGRectMake(CGRectGetMinX(bounds) + (CGRectGetWidth(bounds) - toastWidth) * 0.5,
                             CGRectGetMinY(bounds) + 58.0,
                             toastWidth,
                             toastHeight);
    toast.alpha = 0.0;
    toast.transform = CGAffineTransformMakeTranslation(0.0, -12.0);
    toast.userInteractionEnabled = NO;
    toast.clipsToBounds = YES;
    toast.layer.cornerRadius = toastHeight * 0.5;
    toast.layer.borderWidth = 0.5;
    toast.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;

    UIImageView *iconView = [[UIImageView alloc] initWithImage:icon];
    iconView.frame = CGRectMake(14.0, (toastHeight - 30.0) * 0.5, 30.0, 30.0);
    iconView.contentMode = UIViewContentModeScaleAspectFill;
    iconView.clipsToBounds = YES;
    iconView.layer.cornerRadius = 7.0;
    [toast.contentView addSubview:iconView];

    CGFloat labelX = 56.0;
    CGFloat labelWidth = toastWidth - labelX - 14.0;
    UILabel *statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(labelX, 10.0, labelWidth, 16.0)];
    statusLabel.text = status;
    statusLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.72];
    statusLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
    statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [toast.contentView addSubview:statusLabel];

    UILabel *nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(labelX, 27.0, labelWidth, 22.0)];
    nameLabel.text = appName;
    nameLabel.textColor = [UIColor whiteColor];
    nameLabel.font = nameFont;
    nameLabel.adjustsFontSizeToFitWidth = YES;
    nameLabel.minimumScaleFactor = 0.82;
    nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [toast.contentView addSubview:nameLabel];

    [self.container addSubview:toast];
    self.launchToast = toast;
    self.menuWindow.hidden = NO;
    [UIView animateWithDuration:0.34
                          delay:0.0
         usingSpringWithDamping:0.84
          initialSpringVelocity:0.25
                        options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        toast.alpha = 1.0;
        toast.transform = CGAffineTransformIdentity;
    } completion:nil];

    __weak QLRHost *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        QLRHost *strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf.launchToast != toast ||
            strongSelf.launchToastGeneration != generation) {
            return;
        }
        [UIView animateWithDuration:0.24
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            toast.alpha = 0.0;
            toast.transform = CGAffineTransformMakeTranslation(0.0, -8.0);
        } completion:^(BOOL finished) {
            QLRHost *finalSelf = weakSelf;
            if (finalSelf.launchToast == toast && finalSelf.launchToastGeneration == generation) {
                [toast removeFromSuperview];
                finalSelf.launchToast = nil;
            }
        }];
    });
}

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
    // Every pick shows the same brief toast — a ring app, the centre's app, a
    // built-in action and a URL tile alike — so the feedback never depends on
    // which kind of tile the finger landed on. It is asked for before the
    // branches below return, since each of them opens something different.
    [self showLaunchToastForBundleID:bundleID];
    if (QLRIsSearchActionBundleID(bundleID)) {
        // The pad is UI, so it opens once the menu has gone and on the main
        // thread, where its window is made.
        dispatch_async(dispatch_get_main_queue(), ^{
            os_log(QLRHostLog(), "chose %{public}s (%{public}s, search pad)", bundleID.UTF8String, where.UTF8String);
            [self presentSearchPanel];
        });
        return;
    }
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
    if (QLRIsShortcutBundleID(bundleID) && QLRShortcutBundleIDForEntry(bundleID) != nil) {
        // An app's own shortcut is run by SpringBoard's own caller, which does
        // app UI work: main thread, once the menu has gone.
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL done = QLRActivateShortcutEntry(bundleID);
            os_log(QLRHostLog(), "chose %{public}s (%{public}s, shortcut %{public}s)",
                   bundleID.UTF8String, where.UTF8String, done ? "done" : "failed");
        });
        return;
    }
    if (QLRIsURLBundleID(bundleID) || QLRIsShortcutBundleID(bundleID)) {
        // Opening a URL is UI work and must run after the menu has gone away.
        // URL tiles and app shortcuts deliberately bypass PullOver: the system
        // chooses the app registered for the address.
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *url = QLRURLStringForEntry(bundleID);
            BOOL opened = QLROpenURLString(url);
            os_log(QLRHostLog(), "chose %{public}s (%{public}s, url %{public}s)",
                   bundleID.UTF8String, where.UTF8String, opened ? "requested" : "invalid");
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
    // The close is the same length as the reveal it undoes, so the pane's speed
    // applies to it as well.
    NSTimeInterval duration = QLRCloseDuration / MAX(0.1, [QLRSettings shared].animationSpeed);
    [menu animateProgressTo:0.0 duration:duration completion:^{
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
