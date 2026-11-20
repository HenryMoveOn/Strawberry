// SPDX-License-Identifier: MIT
//
// The circular menu itself: a dimmed backdrop, the centre button and the ring of
// app icons. There is no disc plate behind them: the icons and the centre button
// are the menu, and the only thing that darkens the screen is the backdrop, so a
// menu over a bright app does not sit on a grey slab.
//
// Everything visible is a function of `progress` (0 hidden, 1 fully
// unfurled), so a finger can drive the reveal and a release can animate it.
//
// The per-frame work is kept to a position, a rotation, a scale and an opacity
// per icon: an icon's rounded corners and its shadow are baked into its picture
// when the menu is built, so no frame ever re-renders a mask or a shadow path.
// The two hairline rings that fly out of the middle while the menu opens are one
// view each, moved by transform alone.
#import "QLRMenuView.h"

#import <os/log.h>

static os_log_t QLRMenuLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "radial.menu");
    });
    return log;
}

static CGFloat QLRClamp01(CGFloat value) {
    return MIN(MAX(value, 0.0), 1.0);
}

static CGFloat QLREaseOutCubic(CGFloat t) {
    CGFloat u = 1.0 - t;
    return 1.0 - u * u * u;
}

// A pop with a little overshoot: that is the bounce the rings settle with.
static CGFloat QLREaseOutBack(CGFloat t, CGFloat overshoot) {
    CGFloat c1 = 1.70158 * overshoot + 1.0;
    CGFloat c3 = c1 + 1.0;
    CGFloat u = t - 1.0;
    return 1.0 + c3 * u * u * u + c1 * u * u;
}

/// The step response of a spring that is a little under-damped: it dashes out,
/// overshoots by about a twentieth and settles, instead of arriving at a crawl
/// the way a cubic ease does. The overshoot is what makes the ring read as
/// springy rather than as a still picture being faded in, and it costs one
/// exponential and two trigonometry calls per item per frame.
static CGFloat QLRSpring(CGFloat t) {
    static const CGFloat damping = 6.1;   // ζω₀
    static const CGFloat frequency = 7.9; // ω_d
    static const CGFloat ratio = 0.772;   // ζω₀ / ω_d
    CGFloat envelope = exp(-damping * t);
    return 1.0 - envelope * (cos(frequency * t) + ratio * sin(frequency * t));
}

// The edge-fly reveal is a sequence, not a group: the first icon leaves the band
// at once and every icon after it follows one gap later, so the ring builds up
// icon by icon instead of arriving as a single lump. A long list is spread over a
// fixed span instead of the fixed gap, so sixty icons do not take four seconds.
// 1.3.1 runs the whole thing at one and a half times the speed of 1.3.0, so each
// of the three numbers below is the old one divided by 1.5.
static const NSTimeInterval QLRFlyDuration = 0.20;  // one icon's own flight
static const NSTimeInterval QLRFlyGap = 0.025;      // between two launches
static const NSTimeInterval QLRFlySpan = 0.37;      // the whole stagger, at most

typedef struct {
    CGFloat radiusFactor;  // where an icon starts, as a fraction of its ring radius
    CGFloat angleOffset;   // radians it travels around the centre
    CGFloat startScale;
    CGFloat spin;          // radians the icon itself turns through on the way in
} QLRAnimationParameters;

/// Where an icon waits before it flies in QLRAnimationStyleEdgeFly: a small fan
/// around the point the finger went down at, so the icons come out of the trigger
/// band itself rather than all from one identical spot. The golden angle keeps
/// every start point apart whatever the item count is.
static CGPoint QLREdgeStartPoint(QLRLayout layout, CGPoint origin, NSInteger index, NSInteger count) {
    CGFloat angle = 2.39996323 * (CGFloat)index;
    CGFloat ratio = count > 1 ? (CGFloat)index / (CGFloat)(count - 1) : 0.0;
    CGFloat reach = layout.iconSize * 0.95 * sqrt(ratio);
    return CGPointMake(origin.x + cos(angle) * reach, origin.y + sin(angle) * reach);
}

static QLRAnimationParameters QLRParametersForStyle(QLRAnimationStyle style) {
    switch (style) {
        case QLRAnimationStyleGather:
            return (QLRAnimationParameters){1.45, 0.0, 0.45, 0.10};
        case QLRAnimationStyleSpiral:
            return (QLRAnimationParameters){0.18, -2.4, 0.25, 0.95};
        case QLRAnimationStyleWave:
            return (QLRAnimationParameters){0.55, 0.0, 0.55, 0.35};
        case QLRAnimationStyleUnfold:
            return (QLRAnimationParameters){0.08, 0.0, 0.30, 0.0};
        case QLRAnimationStyleEdgeFly:
            // The ring radius is not what places these icons — each one is drawn
            // between its own start point and its slot — so only the pop and the
            // turn matter here.
            return (QLRAnimationParameters){1.0, 0.0, 0.30, 0.30};
        case QLRAnimationStyleOrbit:
        default:
            return (QLRAnimationParameters){0.35, -1.25, 0.35, 0.55};
    }
}

@interface QLRMenuView () {
    CADisplayLink *_displayLink;
    CFTimeInterval _animationStart;
    NSTimeInterval _animationDuration;
    CGFloat _animationFrom;
    CGFloat _animationTo;
    void (^_animationCompletion)(void);
    NSInteger _animationFrames;
    CFTimeInterval _animationLastTime;
    CFTimeInterval _animationIntervalTotal;
    CGFloat _itemScales[QLRLayoutMaxItems];
    /// YES while the menu is opening, NO while it closes: the ripples belong to
    /// the reveal, and a menu on its way out must not flash them back in.
    BOOL _pulsesOn;
    /// The edge-fly reveal runs on its own clock: one launch time and one flight
    /// length per icon, so the ring is built icon by icon instead of every icon
    /// following the shared `progress` together.
    CADisplayLink *_flightLink;
    CFTimeInterval _flightStart;
    BOOL _flightRunning;
    BOOL _flightDone;
    CFTimeInterval _firstLand;
    CGFloat _itemFlight[QLRLayoutMaxItems];
}
@property (nonatomic, strong) UIView *backdrop;
@property (nonatomic, strong) UIView *centerButton;
@property (nonatomic, strong) UIImageView *centerIconView;
/// The hairline around the centre button, a little outside it: the middle of the
/// menu is a target, and a ring is what makes a target out of a plain icon.
@property (nonatomic, strong) UIView *centerRing;
@property (nonatomic, strong) UIView *highlightRing;
/// Two hairline circles that fly outward from the middle while the menu opens
/// and are gone once it is open. They are what gives the reveal its snap; both
/// are transforms and opacities, so neither costs a redraw.
@property (nonatomic, copy) NSArray<UIView *> *pulseRings;
@property (nonatomic, strong) NSMutableArray<UIImageView *> *itemViews;
@property (nonatomic, copy) NSString *centerBundleID;
@property (nonatomic, assign) QLRAnimationStyle animationStyle;
@property (nonatomic, assign, readwrite) CGFloat progress;
@end

@implementation QLRMenuView

- (instancetype)initWithApps:(NSArray<QLRApp *> *)apps
                      layout:(QLRLayout)layout
              animationStyle:(QLRAnimationStyle)animationStyle
                   centerApp:(QLRApp *)centerApp {
    self = [super initWithFrame:CGRectZero];
    if (self == nil) {
        return nil;
    }

    _apps = [apps copy];
    _layout = layout;
    _animationStyle = animationStyle;
    _highlightedIndex = -1;
    _progress = 0.0;
    // Until the host says where the finger went down, the middle of the disc is
    // as good a place as any: no other style reads this.
    _originPoint = layout.center;

    self.backgroundColor = [UIColor clearColor];
    self.userInteractionEnabled = NO;

    _backdrop = [[UIView alloc] initWithFrame:CGRectZero];
    _backdrop.backgroundColor = [UIColor blackColor];
    _backdrop.alpha = 0.0;
    _backdrop.userInteractionEnabled = NO;
    [self addSubview:_backdrop];

    // The middle of the menu: a glass button with a border, so the centre app is
    // a target you can see rather than an icon that happens to be in the middle.
    _centerButton = [[UIView alloc] initWithFrame:CGRectZero];
    _centerButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    _centerButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.42].CGColor;
    _centerButton.layer.borderWidth = 1.0;
    _centerButton.layer.cornerCurve = kCACornerCurveContinuous;
    _centerButton.alpha = 0.0;
    _centerButton.userInteractionEnabled = NO;
    _centerButton.isAccessibilityElement = YES;
    _centerButton.accessibilityTraits = UIAccessibilityTraitButton;
    _centerButton.accessibilityLabel = centerApp.name.length > 0 ? centerApp.name : @"圆形菜单";
    [self addSubview:_centerButton];

    // The ring just outside the button. It turns the middle into a dial, and it
    // is the only thing on screen that says where the centre's reach ends.
    _centerRing = [[UIView alloc] initWithFrame:CGRectZero];
    _centerRing.backgroundColor = [UIColor clearColor];
    _centerRing.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.26].CGColor;
    _centerRing.layer.borderWidth = 1.0;
    _centerRing.layer.cornerCurve = kCACornerCurveContinuous;
    _centerRing.alpha = 0.0;
    _centerRing.userInteractionEnabled = NO;
    _centerRing.isAccessibilityElement = NO;
    [self addSubview:_centerRing];

    _centerIconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _centerIconView.contentMode = UIViewContentModeScaleAspectFit;
    _centerIconView.userInteractionEnabled = NO;
    _centerIconView.layer.masksToBounds = YES;
    if (centerApp.bundleID.length > 0) {
        _centerIconView.image = QLRIconForBundleID(centerApp.bundleID, layout.centerRadius * 2.0);
    }
    if (_centerIconView.image == nil) {
        _centerIconView.image = [[UIImage systemImageNamed:@"circle.grid.2x2.fill"] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        _centerIconView.tintColor = [UIColor colorWithWhite:1.0 alpha:0.9];
        _centerIconView.contentMode = UIViewContentModeCenter;
    }
    [_centerButton addSubview:_centerIconView];

    // One ring, moved to whichever icon the finger is on, drawn behind them.
    _highlightRing = [[UIView alloc] initWithFrame:CGRectZero];
    _highlightRing.userInteractionEnabled = NO;
    _highlightRing.backgroundColor = [UIColor clearColor];
    _highlightRing.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.92].CGColor;
    _highlightRing.alpha = 0.0;
    [self addSubview:_highlightRing];

    // The two circles of the reveal, made once and only ever transformed. They
    // are added before the icons, so a circle passes beneath them rather than
    // across their faces.
    NSMutableArray<UIView *> *pulses = [NSMutableArray array];
    for (NSInteger index = 0; index < 2; index++) {
        UIView *pulse = [[UIView alloc] initWithFrame:CGRectZero];
        pulse.userInteractionEnabled = NO;
        pulse.backgroundColor = [UIColor clearColor];
        pulse.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
        pulse.layer.borderWidth = 1.0 + (CGFloat)index;  // the inner circle is the finer one
        pulse.alpha = 0.0;
        [self addSubview:pulse];
        [pulses addObject:pulse];
    }
    _pulseRings = pulses;

    // A fixed picture per icon: rounded corners and shadow are already in it.
    _itemViews = [NSMutableArray array];
    for (NSInteger index = 0; index < (NSInteger)apps.count && index < QLRLayoutMaxItems; index++) {
        QLRApp *app = apps[index];
        _itemScales[index] = 1.0;
        UIImage *image = QLRDisplayIconForBundleID(app.bundleID, layout.iconSize);
        UIImageView *view = [[UIImageView alloc] initWithImage:image];
        if (image == nil) {
            view.bounds = CGRectMake(0, 0, layout.iconSize, layout.iconSize);
        }
        view.contentMode = UIViewContentModeCenter;
        view.userInteractionEnabled = NO;
        view.alpha = 0.0;
        view.isAccessibilityElement = YES;
        view.accessibilityTraits = UIAccessibilityTraitButton;
        view.accessibilityLabel = app.name;
        [_itemViews addObject:view];
        [self addSubview:view];
    }

    _centerBundleID = centerApp.bundleID;
    [self applyTransforms];
    return self;
}

- (void)invalidate {
    [_displayLink invalidate];
    _displayLink = nil;
    _animationCompletion = nil;
    [self stopFlightSequence];
}

- (void)dealloc {
    [_displayLink invalidate];
    [_flightLink invalidate];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    _backdrop.frame = self.bounds;

    CGFloat centerSide = _layout.centerRadius * 2.0;
    _centerButton.bounds = CGRectMake(0, 0, centerSide, centerSide);
    _centerButton.center = _layout.center;
    _centerButton.layer.cornerRadius = _layout.centerRadius;
    // The icon fills most of the button: the button is the target and the icon
    // is what names it, so the picture is nearly the size of the target.
    CGFloat iconInset = centerSide * 0.14;
    _centerIconView.frame = CGRectInset(_centerButton.bounds, iconInset, iconInset);
    _centerIconView.layer.cornerRadius = (_centerButton.bounds.size.width - iconInset * 2.0) * 0.235;

    // The halo just outside the button, in the button's own shape: its border
    // says where the middle is, the halo says how far the middle reaches.
    CGFloat halo = MAX(3.0, _layout.iconSize * 0.14);
    CGFloat haloRadius = _layout.centerRadius + halo;
    _centerRing.bounds = CGRectMake(0, 0, haloRadius * 2.0, haloRadius * 2.0);
    _centerRing.center = _layout.center;
    _centerRing.layer.cornerRadius = haloRadius;
    _centerRing.layer.borderWidth = MAX(0.75, _layout.iconSize * 0.035);

    CGFloat ringSide = _layout.iconSize * 1.26;
    _highlightRing.bounds = CGRectMake(0, 0, ringSide, ringSide);
    _highlightRing.layer.cornerRadius = ringSide * 0.235;
    _highlightRing.layer.borderWidth = MAX(2.0, _layout.iconSize * 0.055);

    // The ripples fly out of the button's edge, so the button's own size is what
    // they are laid out at and every frame after this is a scale.
    CGFloat pulseSide = MAX(_layout.centerRadius * 2.0, 12.0);
    for (UIView *pulse in _pulseRings) {
        pulse.bounds = CGRectMake(0, 0, pulseSide, pulseSide);
        pulse.center = _layout.center;
        pulse.layer.cornerRadius = pulseSide / 2.0;
    }

    [self applyTransforms];
}

#pragma mark Reveal

- (void)setProgress:(CGFloat)progress {
    CGFloat clamped = QLRClamp01(progress);
    if (fabs(clamped - _progress) < 0.0005) {
        // Nothing moved: a finger held still must not cost a frame of work.
        return;
    }
    BOOL growing = clamped > _progress;
    _pulsesOn = growing;
    _progress = clamped;
    if (_animationStyle == QLRAnimationStyleEdgeFly) {
        if (clamped <= 0.001) {
            // Gone: the next open starts its sequence from the top.
            [self stopFlightSequence];
            for (NSInteger index = 0; index < (NSInteger)_itemViews.count; index++) {
                _itemFlight[index] = 0.0;
            }
            _flightDone = NO;
        } else if (growing && !_flightRunning && !_flightDone) {
            // The moment the ring is asked for is the moment the first icon
            // leaves the band: the sequence is not tied to `progress` any more,
            // it only starts with it.
            [self startFlightSequence];
        }
    }
    [self applyTransforms];
}

#pragma mark Edge-fly sequence

/// One icon per gap, each flying for QLRFlyDuration. The launches are spread over
/// QLRFlySpan at most, so a long ring still lands inside about a second.
- (void)startFlightSequence {
    [self stopFlightSequence];
    _flightRunning = YES;
    _flightDone = NO;
    _firstLand = -1.0;
    _flightStart = CACurrentMediaTime();
    NSInteger count = (NSInteger)_itemViews.count;
    for (NSInteger index = 0; index < count; index++) {
        _itemFlight[index] = 0.0;
    }
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(stepFlight:)];
    link.preferredFrameRateRange = CAFrameRateRangeMake(60.0, 120.0, 120.0);
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    _flightLink = link;
}

- (void)stopFlightSequence {
    [_flightLink invalidate];
    _flightLink = nil;
    _flightRunning = NO;
}

/// The pane's animation speed, as a multiplier of the timing above. 1.0 is the
/// built-in timing, and everything the sequence times — one flight, the gap
/// between two launches, the stagger as a whole — is divided by it.
- (NSTimeInterval)flySpeed {
    return MAX(0.25, [QLRSettings shared].animationSpeed);
}

/// How long after the first launch the last one leaves: the gap between two
/// launches, shrunk so the whole stagger never runs longer than QLRFlySpan.
- (NSTimeInterval)flightGapForCount:(NSInteger)count {
    if (count < 2) {
        return 0.0;
    }
    return MIN(QLRFlyGap, QLRFlySpan / (NSTimeInterval)(count - 1)) / [self flySpeed];
}

- (void)stepFlight:(CADisplayLink *)link {
    if (_animationStyle != QLRAnimationStyleEdgeFly || _progress <= 0.001) {
        [self stopFlightSequence];
        return;
    }
    CFTimeInterval elapsed = CACurrentMediaTime() - _flightStart;
    NSInteger count = (NSInteger)_itemViews.count;
    NSTimeInterval gap = [self flightGapForCount:count];
    NSTimeInterval duration = QLRFlyDuration / [self flySpeed];
    BOOL allLanded = YES;
    for (NSInteger index = 0; index < count; index++) {
        CGFloat local = QLRClamp01((CGFloat)((elapsed - gap * (NSTimeInterval)index) / duration));
        _itemFlight[index] = local;
        if (local < 1.0) {
            allLanded = NO;
        }
    }
    if (_firstLand < 0.0 && count > 0 && _itemFlight[0] >= 1.0) {
        _firstLand = elapsed;
    }
    [self applyTransforms];
    if (allLanded) {
        _flightDone = YES;
        [self stopFlightSequence];
        // The two numbers are the proof it is a sequence and not a group: the
        // first icon is down at about QLRFlyDuration and the last one a gap
        // times the count later.
        os_log(QLRMenuLog(), "edge fly: %ld icons, first down at %{public}.0fms, all down at %{public}.0fms",
               (long)count, _firstLand * 1000.0, elapsed * 1000.0);
    }
}

- (void)animateProgressTo:(CGFloat)progress duration:(NSTimeInterval)duration completion:(void (^)(void))completion {
    [self invalidate];
    _animationFrom = _progress;
    _animationTo = QLRClamp01(progress);
    _animationDuration = MAX(duration, 0.01);
    _animationCompletion = [completion copy];
    _animationStart = CACurrentMediaTime();
    _animationFrames = 0;
    _animationLastTime = 0.0;
    _animationIntervalTotal = 0.0;

    if (_animationTo == _animationFrom) {
        [self finishAnimation];
        return;
    }
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(stepAnimation:)];
    // The close is drawn at the screen's own rate, up to 120 Hz, rather than at
    // whatever the default is.
    _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(60.0, 120.0, 120.0);
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)stepAnimation:(CADisplayLink *)link {
    // Frames this animation really got, and how far apart they were: a close
    // with no touch on the screen, so the number is the compositor's own.
    CFTimeInterval now = CACurrentMediaTime();
    if (_animationLastTime > 0.0) {
        _animationIntervalTotal += now - _animationLastTime;
        _animationFrames += 1;
    }
    _animationLastTime = now;

    CFTimeInterval elapsed = now - _animationStart;
    CGFloat t = QLRClamp01(elapsed / _animationDuration);
    CGFloat eased = QLREaseOutCubic(t);
    [self setProgress:_animationFrom + (_animationTo - _animationFrom) * eased];
    if (t >= 1.0) {
        [self finishAnimation];
    }
}

- (void)finishAnimation {
    CGFloat target = _animationTo;
    [_displayLink invalidate];
    _displayLink = nil;
    [self setProgress:target];
    if (_animationFrames > 0) {
        CGFloat average = (CGFloat)(_animationIntervalTotal / (double)_animationFrames) * 1000.0;
        os_log(QLRMenuLog(), "close %ld frames, %{public}.2fms apart (%{public}.0f/s) over %{public}.0fms",
               (long)_animationFrames, average, average > 0.0 ? 1000.0 / average : 0.0,
               _animationDuration * 1000.0);
    }
    _animationFrames = 0;
    _animationLastTime = 0.0;
    void (^completion)(void) = _animationCompletion;
    _animationCompletion = nil;
    if (completion != nil) {
        completion();
    }
}

#pragma mark Transforms

/// Everything that follows the reveal. Only centre, transform and alpha are
/// touched: no bounds, no corner radius, no shadow path, so nothing here asks
/// a layer to lay out or re-render its contents.
- (void)applyTransforms {
    CGFloat p = _progress;

    _backdrop.alpha = p * 0.34;

    CGFloat centerAppear = MAX(0.01, QLREaseOutBack(QLRClamp01(p / 0.32), 0.45));
    if (_centerHighlighted) {
        // A finger on the middle button: it grows a little, as a press would.
        centerAppear *= 1.12;
    }
    _centerButton.transform = CGAffineTransformMakeScale(centerAppear, centerAppear);
    _centerButton.alpha = QLRClamp01(p * 4.0);

    // The halo arrives a touch behind the button and presses with it, so the
    // middle reads as one target rather than as a picture and a line.
    CGFloat haloAppear = MAX(0.01, QLREaseOutCubic(QLRClamp01((p - 0.05) / 0.34)));
    if (_centerHighlighted) {
        haloAppear *= 1.06;
    }
    _centerRing.transform = CGAffineTransformMakeScale(haloAppear, haloAppear);
    _centerRing.alpha = QLRClamp01(p * 4.0) * (_centerHighlighted ? 1.0 : 0.85);

    [self updatePulseRings];

    QLRAnimationParameters parameters = QLRParametersForStyle(_animationStyle);
    NSInteger count = (NSInteger)_itemViews.count;
    CGFloat stagger = count > 1 ? 0.45 : 0.0;
    CGFloat iconSize = _layout.iconSize;

    for (NSInteger index = 0; index < count; index++) {
        UIImageView *view = _itemViews[(NSUInteger)index];
        CGFloat start = count > 1 ? stagger * (CGFloat)index / (CGFloat)(count - 1) : 0.0;
        CGFloat local = (count > 1) ? QLRClamp01((p - start) / MAX(0.0001, 1.0 - stagger)) : QLRClamp01(p);

        CGFloat eased = (_animationStyle == QLRAnimationStyleGather) ? QLREaseOutCubic(local)
                                                                    : QLREaseOutBack(local, 0.55);
        CGFloat radius = _layout.radii[index];
        CGFloat angle = _layout.angles[index];

        CGFloat distance = radius * (parameters.radiusFactor + (1.0 - parameters.radiusFactor) * eased);
        if (_animationStyle == QLRAnimationStyleWave) {
            distance += sin(angle * 3.0 + 1.0) * iconSize * 0.18 * (1.0 - local);
        }
        CGFloat traveled = angle + parameters.angleOffset * (1.0 - eased);
        CGPoint destination = CGPointMake(_layout.center.x + cos(traveled) * distance,
                                          _layout.center.y + sin(traveled) * distance);
        // What drives this icon's pop, turn and opacity: the shared reveal for
        // every style, and the icon's own launch in the edge-fly sequence.
        CGFloat growth = local;
        CGFloat turn = eased;
        if (_animationStyle == QLRAnimationStyleEdgeFly) {
            // Its own clock, and its own way from the band to its slot: this is
            // the icon that makes the ring appear one at a time rather than all
            // at once. Held back by the reveal as well, so a close pulls every
            // icon home together however far along its flight it was.
            CGFloat flight = MIN(_itemFlight[index], QLRClamp01(p * 1.25));
            CGPoint from = QLREdgeStartPoint(_layout, _originPoint, index, count);
            CGFloat flown = QLREaseOutBack(flight, 0.16);
            destination = CGPointMake(from.x + (destination.x - from.x) * flown,
                                      from.y + (destination.y - from.y) * flown);
            growth = flight;
            turn = QLREaseOutCubic(flight);
        }
        BOOL edgeFly = _animationStyle == QLRAnimationStyleEdgeFly;
        CGFloat scale = parameters.startScale + (1.0 - parameters.startScale) * MAX(0.0, edgeFly ? QLREaseOutCubic(growth) : eased);
        if (index == _highlightedIndex) {
            scale *= 1.16;
        }
        scale = MAX(scale, 0.01);
        _itemScales[index] = scale;

        view.center = destination;
        // The icon turns on its way in and comes to rest facing forward: a
        // rotation of a picture that is already rendered, so it costs nothing
        // to draw, and it is what makes the ring feel thrown out rather than
        // faded in. Where a style overshoots, the turn settles back with it.
        CGFloat rotation = parameters.spin * (1.0 - turn);
        view.transform = CGAffineTransformRotate(CGAffineTransformMakeScale(scale, scale), rotation);
        view.alpha = QLRClamp01(growth * 3.0);
    }

    [self positionHighlight];
}

/// The two circles of the reveal: they leave the middle button's edge, widen
/// past the first ring of icons and are gone before the menu is fully open, so
/// nothing of them is left to look like a plate under the icons.
- (void)updatePulseRings {
    CGFloat p = _progress;
    NSInteger pulseCount = (NSInteger)_pulseRings.count;
    for (NSInteger index = 0; index < pulseCount; index++) {
        UIView *pulse = _pulseRings[(NSUInteger)index];
        if (!_pulsesOn) {
            pulse.alpha = 0.0;
            continue;
        }
        // The second circle leaves a little later, so the pair reads as a wave.
        CGFloat delay = 0.09 * (CGFloat)index;
        CGFloat local = QLRClamp01((p - delay) / MAX(0.001, 0.55 - delay));
        CGFloat eased = QLREaseOutCubic(local);
        CGFloat scale = 0.85 + eased * 2.15;
        pulse.transform = CGAffineTransformMakeScale(scale, scale);
        if (_animationStyle == QLRAnimationStyleEdgeFly) {
            // The burst leaves with the icons, out of the band, rather than out
            // of the middle the icons are flying towards.
            pulse.center = _originPoint;
        }
        // Brightest as it leaves the button, gone by the outermost icons: a sine
        // hump, so it never pops in or out.
        pulse.alpha = sin(M_PI * local) * (index == 0 ? 0.52 : 0.34);
    }
}

- (void)positionHighlight {
    NSInteger index = _highlightedIndex;
    if (index < 0 || index >= (NSInteger)_itemViews.count) {
        _highlightRing.alpha = 0.0;
        return;
    }
    UIImageView *view = _itemViews[(NSUInteger)index];
    _highlightRing.center = view.center;
    CGFloat scale = _itemScales[index];
    _highlightRing.transform = CGAffineTransformMakeScale(MAX(scale, 0.01), MAX(scale, 0.01));
    _highlightRing.alpha = 1.0;
}

- (void)setHighlightedIndex:(NSInteger)highlightedIndex {
    if (highlightedIndex < 0 || highlightedIndex >= (NSInteger)_itemViews.count) {
        highlightedIndex = -1;
    }
    if (_highlightedIndex == highlightedIndex) {
        return;
    }
    _highlightedIndex = highlightedIndex;
    [self positionHighlight];
}

- (NSInteger)indexForPoint:(CGPoint)point {
    // The middle is a target in its own right and it wins: a touch inside the
    // button is never read as the icon beside it, however near that icon's
    // centre it lands.
    if ([self isPointInCenter:point]) {
        return -1;
    }
    NSInteger best = -1;
    CGFloat bestDistance = CGFLOAT_MAX;
    // A finger has to be near the icon it means, not only in its direction.
    CGFloat limit = _layout.iconSize * 1.55;
    for (NSInteger index = 0; index < (NSInteger)_itemViews.count; index++) {
        CGPoint itemPoint = QLRLayoutItemPoint(self.layout, index);
        CGFloat dx = itemPoint.x - point.x;
        CGFloat dy = itemPoint.y - point.y;
        CGFloat distance = sqrt(dx * dx + dy * dy);
        if (distance < bestDistance) {
            bestDistance = distance;
            best = index;
        }
    }
    return bestDistance <= limit ? best : -1;
}

/// Whether a point is on the button in the middle of the disc: releasing there
/// is what opens the centre's app.
- (BOOL)isPointInCenter:(CGPoint)point {
    CGFloat dx = point.x - _layout.center.x;
    CGFloat dy = point.y - _layout.center.y;
    // The button counts a little outside its own edge as well: the middle is
    // meant to be easy to hit, and the first ring of icons is laid out clear of
    // it, so that slack never steals an icon.
    return sqrt(dx * dx + dy * dy) <= _layout.centerRadius * 1.06;
}

- (void)setCenterHighlighted:(BOOL)centerHighlighted {
    if (_centerHighlighted == centerHighlighted) {
        return;
    }
    _centerHighlighted = centerHighlighted;
    [self applyTransforms];
}

#pragma mark Interaction

// The host never turns this on: the finger that opened the menu belongs to the
// system gesture, and the window takes no touches. It stays for a menu driven
// by taps instead.
- (void)setInteractive:(BOOL)interactive {
    _interactive = interactive;
    self.userInteractionEnabled = interactive;
}

@end
