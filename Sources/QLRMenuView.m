// SPDX-License-Identifier: MIT
//
// The circular menu itself: a backdrop, a round material disc tangent to the
// activated screen edge, the centre button and the ring of app icons.
//
// Everything visible is a function of `progress` (0 hidden, 1 fully
// unfurled), so a finger can drive the reveal and a release can animate it.
//
// The per-frame work is kept to a position, a scale and an opacity per icon:
// an icon's rounded corners and its shadow are baked into its picture when the
// menu is built, so no frame ever re-renders a mask or a shadow path, and the
// disc keeps one size and is only scaled, which spares the blur behind it from
// being resized on every frame. That is what used to make the reveal stutter
// inside SpringBoard.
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

typedef struct {
    CGFloat radiusFactor;  // where an icon starts, as a fraction of its ring radius
    CGFloat angleOffset;   // radians it travels around the centre
    CGFloat startScale;
} QLRAnimationParameters;

static QLRAnimationParameters QLRParametersForStyle(QLRAnimationStyle style) {
    switch (style) {
        case QLRAnimationStyleGather:
            return (QLRAnimationParameters){1.45, 0.0, 0.45};
        case QLRAnimationStyleSpiral:
            return (QLRAnimationParameters){0.18, -2.4, 0.25};
        case QLRAnimationStyleWave:
            return (QLRAnimationParameters){0.55, 0.0, 0.55};
        case QLRAnimationStyleUnfold:
            return (QLRAnimationParameters){0.08, 0.0, 0.30};
        case QLRAnimationStyleOrbit:
        default:
            return (QLRAnimationParameters){0.35, -1.25, 0.35};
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
}
@property (nonatomic, strong) UIView *backdrop;
@property (nonatomic, strong) UIView *disc;
@property (nonatomic, strong) UIVisualEffectView *blur;
@property (nonatomic, strong) UIView *centerButton;
@property (nonatomic, strong) UIImageView *centerIconView;
@property (nonatomic, strong) UIView *highlightRing;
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

    self.backgroundColor = [UIColor clearColor];
    self.userInteractionEnabled = NO;

    _backdrop = [[UIView alloc] initWithFrame:CGRectZero];
    _backdrop.backgroundColor = [UIColor blackColor];
    _backdrop.alpha = 0.0;
    _backdrop.userInteractionEnabled = NO;
    [self addSubview:_backdrop];

    // One size for the whole life of the menu: the reveal only scales it, so
    // the material behind it is rendered once instead of on every frame.
    _disc = [[UIView alloc] initWithFrame:CGRectZero];
    _disc.userInteractionEnabled = NO;
    _disc.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.28];
    _disc.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    _disc.layer.borderWidth = 0.5;
    _disc.layer.masksToBounds = YES;
    [self addSubview:_disc];

    _blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    _blur.userInteractionEnabled = NO;
    [_disc addSubview:_blur];

    _centerButton = [[UIView alloc] initWithFrame:CGRectZero];
    _centerButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
    _centerButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    _centerButton.layer.borderWidth = 1.0;
    _centerButton.alpha = 0.0;
    _centerButton.userInteractionEnabled = NO;
    _centerButton.isAccessibilityElement = YES;
    _centerButton.accessibilityTraits = UIAccessibilityTraitButton;
    _centerButton.accessibilityLabel = centerApp.name.length > 0 ? centerApp.name : @"圆形菜单";
    [self addSubview:_centerButton];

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
}

- (void)dealloc {
    [_displayLink invalidate];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    _backdrop.frame = self.bounds;

    CGFloat discSide = _layout.maxRadius * 2.0;
    _disc.bounds = CGRectMake(0, 0, discSide, discSide);
    _disc.center = _layout.center;
    _disc.layer.cornerRadius = _layout.maxRadius;
    _blur.frame = _disc.bounds;

    CGFloat centerSide = _layout.centerRadius * 2.0;
    _centerButton.bounds = CGRectMake(0, 0, centerSide, centerSide);
    _centerButton.center = _layout.center;
    _centerButton.layer.cornerRadius = _layout.centerRadius;
    CGFloat iconInset = centerSide * 0.16;
    _centerIconView.frame = CGRectInset(_centerButton.bounds, iconInset, iconInset);
    _centerIconView.layer.cornerRadius = (_centerButton.bounds.size.width - iconInset * 2.0) * 0.235;

    CGFloat ringSide = _layout.iconSize * 1.26;
    _highlightRing.bounds = CGRectMake(0, 0, ringSide, ringSide);
    _highlightRing.layer.cornerRadius = ringSide * 0.235;
    _highlightRing.layer.borderWidth = MAX(2.0, _layout.iconSize * 0.055);

    [self applyTransforms];
}

#pragma mark Reveal

- (void)setProgress:(CGFloat)progress {
    CGFloat clamped = QLRClamp01(progress);
    if (fabs(clamped - _progress) < 0.0005) {
        // Nothing moved: a finger held still must not cost a frame of work.
        return;
    }
    _progress = clamped;
    [self applyTransforms];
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

    // The disc's scale settles in the first third of the reveal: a blur view
    // that is being resized has the backdrop behind it blurred again on every
    // frame, so by the time the icons fly in it is at one size and the material
    // is left alone.
    CGFloat discScale = 0.94 + 0.06 * QLREaseOutCubic(MIN(1.0, p / 0.3));
    _disc.transform = CGAffineTransformMakeScale(discScale, discScale);
    _disc.alpha = QLRClamp01(p * 1.7) * 0.94;

    CGFloat centerAppear = MAX(0.01, QLREaseOutBack(QLRClamp01(p / 0.32), 0.45));
    if (_centerHighlighted) {
        // A finger on the middle button: it grows a little, as a press would.
        centerAppear *= 1.12;
    }
    _centerButton.transform = CGAffineTransformMakeScale(centerAppear, centerAppear);
    _centerButton.alpha = QLRClamp01(p * 4.0);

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

        CGFloat scale = parameters.startScale + (1.0 - parameters.startScale) * MAX(0.0, eased);
        if (index == _highlightedIndex) {
            scale *= 1.16;
        }
        scale = MAX(scale, 0.01);
        _itemScales[index] = scale;

        view.center = CGPointMake(_layout.center.x + cos(traveled) * distance,
                                  _layout.center.y + sin(traveled) * distance);
        view.transform = CGAffineTransformMakeScale(scale, scale);
        view.alpha = QLRClamp01(local * 3.0);
    }

    [self positionHighlight];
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
    return sqrt(dx * dx + dy * dy) <= _layout.centerRadius * 1.1;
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
