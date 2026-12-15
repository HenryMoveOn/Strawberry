// SPDX-License-Identifier: MIT
#import "QLRPanelView.h"

#import <os/log.h>

#import "QLRDisplaySpace.h"

static os_log_t QLRPanelLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "radial.panel");
    });
    return log;
}

#pragma mark - metrics

// The card: a dark glass sheet in the middle of the screen, with a title, a
// one-line caption and a grid of icons that each carry their name.
static const CGFloat QLRPanelCardRadius = 28.0;
static const CGFloat QLRPanelSidePadding = 16.0;
static const CGFloat QLRPanelGridTop = 72.0;
static const CGFloat QLRPanelBottomPadding = 16.0;
// The icon itself; QLRDisplayIconForBundleID bakes QLRPanelIconPad of shadow
// around it on every side.
static const CGFloat QLRPanelIconSide = 50.0;
static const CGFloat QLRPanelIconPad = 12.0;
static const CGFloat QLRPanelNameHeight = 28.0;
static const CGFloat QLRPanelDetailHeight = 12.0;
static const CGFloat QLRPanelCellHeight = 100.0;
static const CGFloat QLRPanelColumnGap = 6.0;
static const CGFloat QLRPanelRowGap = 6.0;
static const CGFloat QLRPanelCellTargetWidth = 86.0;

#pragma mark - window

@interface QLRPanelWindow : UIWindow
@end

@implementation QLRPanelWindow
@end

#pragma mark - item

/// The small line under a name: what kind of entry this is, or which app a
/// shortcut belongs to. Apps themselves need none — their name says it.
static NSString *QLRPanelDetailForApp(QLRApp *app) {
    if (app.shortcutID.length > 0) {
        NSString *owner = QLRShortcutBundleIDForEntry(app.bundleID);
        QLRApp *ownerApp = owner.length > 0 ? QLRAppWithBundleID(owner) : nil;
        return ownerApp.name.length > 0 ? ownerApp.name : @"快捷方式";
    }
    if (QLRIsShortcutBundleID(app.bundleID)) {
        return @"快捷方式";
    }
    if (app.panelNumber > 0) {
        return @"面板";
    }
    if (app.actionID.length > 0) {
        return @"系统功能";
    }
    if (QLRIsURLBundleID(app.bundleID)) {
        return @"链接";
    }
    return nil;
}

@interface QLRPanelItemButton : UIControl
@property (nonatomic, copy) NSString *entry;
@property (nonatomic, assign) NSInteger index;
@property (nonatomic, readonly) CGFloat iconSide;
@property (nonatomic, strong) UIView *highlightView;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *detailLabel;
- (instancetype)initWithApp:(QLRApp *)app iconSide:(CGFloat)iconSide;
@end

@implementation QLRPanelItemButton

- (instancetype)initWithApp:(QLRApp *)app iconSide:(CGFloat)iconSide {
    self = [super initWithFrame:CGRectZero];
    if (self == nil) {
        return nil;
    }
    _iconSide = iconSide;
    _entry = [app.bundleID copy];
    self.backgroundColor = [UIColor clearColor];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    _highlightView = [[UIView alloc] initWithFrame:CGRectZero];
    _highlightView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.11];
    _highlightView.layer.cornerRadius = 20.0;
    _highlightView.layer.cornerCurve = kCACornerCurveContinuous;
    _highlightView.alpha = 0.0;
    _highlightView.userInteractionEnabled = NO;
    [self addSubview:_highlightView];

    _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.userInteractionEnabled = NO;
    _iconView.image = QLRDisplayIconForBundleID(app.bundleID, iconSide);
    [self addSubview:_iconView];

    NSString *name = app.name.length > 0 ? app.name : app.bundleID;
    _nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _nameLabel.text = name;
    _nameLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.94];
    _nameLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    _nameLabel.textAlignment = NSTextAlignmentCenter;
    _nameLabel.numberOfLines = 2;
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _nameLabel.userInteractionEnabled = NO;
    [self addSubview:_nameLabel];

    NSString *detail = QLRPanelDetailForApp(app);
    _detailLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _detailLabel.text = detail;
    _detailLabel.hidden = detail.length == 0;
    _detailLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.46];
    _detailLabel.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightRegular];
    _detailLabel.textAlignment = NSTextAlignmentCenter;
    _detailLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _detailLabel.userInteractionEnabled = NO;
    [self addSubview:_detailLabel];

    self.accessibilityLabel = detail.length > 0 ? [NSString stringWithFormat:@"%@，%@", name, detail] : name;
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    BOOL on = highlighted;
    [UIView animateWithDuration:on ? 0.12 : 0.22
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction |
                                UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.highlightView.alpha = on ? 1.0 : 0.0;
        self.transform = on ? CGAffineTransformMakeScale(0.94, 0.94) : CGAffineTransformIdentity;
    }
                     completion:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    self.highlightView.frame = CGRectInset(bounds, 1.0, 1.0);

    CGFloat imageSide = self.iconSide + QLRPanelIconPad;
    self.iconView.frame = CGRectMake(round((width - imageSide) * 0.5), 0.0, imageSide, imageSide);

    // The name starts a few points above the image's transparent shadow pad, so
    // the icon and its name read as one block rather than two rows.
    CGFloat textTop = imageSide - 4.0;
    self.nameLabel.frame = CGRectMake(0.0, textTop, width, QLRPanelNameHeight);
    self.detailLabel.frame = CGRectMake(0.0, textTop + QLRPanelNameHeight, width, QLRPanelDetailHeight);
}

@end

#pragma mark - panel

@interface QLRPanelView ()
@property (nonatomic, strong) QLRPanelWindow *window;
@property (nonatomic, strong) UIView *hostView;
@property (nonatomic, strong) UIView *container;
@property (nonatomic, strong) UIView *dimView;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, copy) NSArray<QLRPanelItemButton *> *buttons;
@property (nonatomic, assign) BOOL closed;
@end

@implementation QLRPanelView

+ (instancetype)presentInScene:(UIWindowScene *)scene
                         entry:(NSString *)entry
                         title:(NSString *)title
                          apps:(NSArray<QLRApp *> *)apps {
    if (scene == nil || apps.count == 0) {
        return nil;
    }
    QLRPanelView *panel = [[QLRPanelView alloc] init];
    if (![panel openInScene:scene entry:entry title:title apps:apps]) {
        return nil;
    }
    return panel;
}

- (CGSize)displaySize {
    return self.display.size;
}

- (BOOL)openInScene:(UIWindowScene *)scene
              entry:(NSString *)entry
              title:(NSString *)title
               apps:(NSArray<QLRApp *> *)apps {
    CGRect display = QLRDisplayBounds();
    if (CGRectIsEmpty(display)) {
        os_log(QLRPanelLog(), "panel %{public}s: no display bounds", entry.UTF8String);
        return NO;
    }
    _display = display;
    CGRect sceneBounds = scene.coordinateSpace.bounds;
    if (CGRectIsEmpty(sceneBounds)) {
        sceneBounds = display;
    }

    UIView *host = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, sceneBounds.size.width, sceneBounds.size.height)];
    host.backgroundColor = [UIColor clearColor];
    self.hostView = host;

    UIView *container = [[UIView alloc] initWithFrame:display];
    container.backgroundColor = [UIColor clearColor];
    [host addSubview:container];
    CGAffineTransform map = QLRDisplayToViewTransform(host, display);
    container.transform = CGAffineTransformMake(map.a, map.b, map.c, map.d, 0.0, 0.0);
    container.center = CGPointApplyAffineTransform(CGPointMake(CGRectGetMidX(display), CGRectGetMidY(display)), map);
    self.container = container;

    UIView *dim = [[UIView alloc] initWithFrame:container.bounds];
    dim.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.42];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backdropTapped)]];
    [container addSubview:dim];
    self.dimView = dim;

    BOOL landscape = display.size.width > display.size.height;
    CGFloat cardWidth = MIN(display.size.width - 40.0, landscape ? 560.0 : 400.0);
    CGFloat usable = cardWidth - QLRPanelSidePadding * 2.0;
    NSInteger columns = (NSInteger)floor((usable + QLRPanelColumnGap) / QLRPanelCellTargetWidth);
    columns = MAX(3, MIN(6, columns));
    CGFloat cellWidth = floor((usable - QLRPanelColumnGap * (columns - 1)) / (CGFloat)columns);
    NSInteger rows = (NSInteger)((apps.count + (NSUInteger)columns - 1) / (NSUInteger)columns);
    CGFloat gridHeight = rows * QLRPanelCellHeight + MAX(0, rows - 1) * QLRPanelRowGap;
    CGFloat cardMaxHeight = display.size.height - 96.0;
    CGFloat gridBoxHeight = MIN(gridHeight, cardMaxHeight - QLRPanelGridTop - QLRPanelBottomPadding);
    CGFloat cardHeight = QLRPanelGridTop + gridBoxHeight + QLRPanelBottomPadding;
    CGRect cardFrame = CGRectMake(round((display.size.width - cardWidth) * 0.5),
                                  round((display.size.height - cardHeight) * 0.5),
                                  cardWidth,
                                  cardHeight);

    // A shadow of its own, behind the sheet: the card clips its glass, so the
    // shadow cannot be the card's own layer.
    UIView *shadow = [[UIView alloc] initWithFrame:cardFrame];
    shadow.backgroundColor = [UIColor blackColor];
    shadow.layer.cornerRadius = QLRPanelCardRadius;
    shadow.layer.cornerCurve = kCACornerCurveContinuous;
    shadow.layer.shadowColor = [UIColor blackColor].CGColor;
    shadow.layer.shadowOpacity = 0.45;
    shadow.layer.shadowRadius = 28.0;
    shadow.layer.shadowOffset = CGSizeMake(0.0, 16.0);
    [container addSubview:shadow];

    UIView *card = [[UIView alloc] initWithFrame:cardFrame];
    card.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.92];
    card.layer.cornerRadius = QLRPanelCardRadius;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 0.5;
    card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
    card.clipsToBounds = YES;
    [container addSubview:card];
    self.card = card;

    UIVisualEffectView *glass =
        [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    glass.frame = card.bounds;
    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [card addSubview:glass];

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(QLRPanelSidePadding, 18.0,
                                                                   usable, 22.0)];
    titleLabel.text = title.length > 0 ? title : entry;
    titleLabel.textColor = [UIColor whiteColor];
    titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    titleLabel.textAlignment = NSTextAlignmentCenter;
    [card addSubview:titleLabel];

    UILabel *captionLabel = [[UILabel alloc] initWithFrame:CGRectMake(QLRPanelSidePadding, 43.0,
                                                                     usable, 15.0)];
    captionLabel.text = [NSString stringWithFormat:@"%lu 个条目 · 点空白处收起", (unsigned long)apps.count];
    captionLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.45];
    captionLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    captionLabel.textAlignment = NSTextAlignmentCenter;
    [card addSubview:captionLabel];

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(QLRPanelSidePadding, QLRPanelGridTop,
                                                                         usable, gridBoxHeight)];
    scroll.backgroundColor = [UIColor clearColor];
    scroll.showsVerticalScrollIndicator = YES;
    scroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    scroll.alwaysBounceVertical = gridHeight > gridBoxHeight;
    scroll.contentSize = CGSizeMake(usable, gridHeight);
    [card addSubview:scroll];
    self.scrollView = scroll;

    CGFloat gridLeft = MAX(0.0, (usable - (cellWidth * (CGFloat)columns +
                                            QLRPanelColumnGap * (CGFloat)(columns - 1))) * 0.5);
    NSMutableArray<QLRPanelItemButton *> *buttons = [NSMutableArray arrayWithCapacity:apps.count];
    for (NSUInteger i = 0; i < apps.count; i++) {
        QLRPanelItemButton *button = [[QLRPanelItemButton alloc] initWithApp:apps[i] iconSide:QLRPanelIconSide];
        button.index = (NSInteger)i;
        NSUInteger column = i % (NSUInteger)columns;
        NSUInteger row = i / (NSUInteger)columns;
        button.frame = CGRectMake(gridLeft + (CGFloat)column * (cellWidth + QLRPanelColumnGap),
                                  (CGFloat)row * (QLRPanelCellHeight + QLRPanelRowGap),
                                  cellWidth,
                                  QLRPanelCellHeight);
        [button addTarget:self action:@selector(itemChosen:) forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:button];
        [buttons addObject:button];
    }
    self.buttons = buttons;

    UIViewController *root = [[UIViewController alloc] init];
    root.view = host;
    QLRPanelWindow *window = [[QLRPanelWindow alloc] initWithWindowScene:scene];
    window.rootViewController = root;
    window.frame = CGRectMake(0.0, 0.0, sceneBounds.size.width, sceneBounds.size.height);
    window.backgroundColor = [UIColor clearColor];
    window.opaque = NO;
    window.windowLevel = UIWindowLevelStatusBar + 4.0;
    window.hidden = NO;
    self.window = window;

    // In: the sheet springs up from just under full size while the screen dims,
    // and the icons follow one after another, quickly enough that a large panel
    // is never waited on.
    self.dimView.alpha = 0.0;
    card.alpha = 0.0;
    card.transform = CGAffineTransformMakeScale(0.90, 0.90);
    [UIView animateWithDuration:0.20 animations:^{
        self.dimView.alpha = 1.0;
    }];
    [UIView animateWithDuration:0.34
                          delay:0.02
         usingSpringWithDamping:0.82
          initialSpringVelocity:0.30
                        options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        card.alpha = 1.0;
        card.transform = CGAffineTransformIdentity;
    }
                     completion:nil];
    for (NSUInteger i = 0; i < buttons.count; i++) {
        QLRPanelItemButton *button = buttons[i];
        button.alpha = 0.0;
        button.transform = CGAffineTransformMakeScale(0.86, 0.86);
        [UIView animateWithDuration:0.26
                              delay:MIN(0.26, 0.04 + (CGFloat)i * 0.014)
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            button.alpha = 1.0;
            button.transform = CGAffineTransformIdentity;
        }
                         completion:nil];
    }

    os_log(QLRPanelLog(), "panel %{public}s opened as a card: %lu items, %ld columns, %{public}.0fx%{public}.0f",
           entry.UTF8String, (unsigned long)apps.count, (long)columns, cardWidth, cardHeight);
    return YES;
}

#pragma mark - Picking

- (void)itemChosen:(QLRPanelItemButton *)button {
    if (self.closed) {
        return;
    }
    NSString *entry = [button.entry copy];
    NSInteger index = button.index;
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback prepare];
    [feedback impactOccurred];

    id<QLRPanelViewDelegate> delegate = self.delegate;
    [self dismissAnimated:YES];
    os_log(QLRPanelLog(), "panel card chose %{public}s (index %ld)", entry.UTF8String, (long)index);
    [delegate panelView:self didChooseEntry:entry index:index];
}

- (void)backdropTapped {
    if (self.closed) {
        return;
    }
    id<QLRPanelViewDelegate> delegate = self.delegate;
    [self dismissAnimated:YES];
    os_log(QLRPanelLog(), "panel card closed by a tap outside");
    [delegate panelViewDidRequestDismiss:self];
}

#pragma mark - Closing

- (void)dismissAnimated:(BOOL)animated {
    if (self.closed) {
        return;
    }
    self.closed = YES;
    if (!animated) {
        [self tearDown];
        return;
    }
    __weak QLRPanelView *weakSelf = self;
    [UIView animateWithDuration:0.16
                          delay:0.0
                        options:UIViewAnimationOptionCurveEaseIn
                     animations:^{
        QLRPanelView *strongSelf = weakSelf;
        strongSelf.dimView.alpha = 0.0;
        strongSelf.card.alpha = 0.0;
        strongSelf.card.transform = CGAffineTransformMakeScale(0.94, 0.94);
    }
                     completion:^(BOOL finished) {
        [weakSelf tearDown];
    }];
}

- (void)tearDown {
    self.window.hidden = YES;
    self.window.rootViewController = nil;
    self.window = nil;
    self.buttons = @[];
    self.scrollView = nil;
    self.card = nil;
    self.dimView = nil;
    self.container = nil;
    self.hostView = nil;
}

@end
