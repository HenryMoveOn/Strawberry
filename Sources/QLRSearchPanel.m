// SPDX-License-Identifier: MIT
#import "QLRSearchPanel.h"

#import <os/log.h>

#import "QLRApps.h"
#import "QLRDisplaySpace.h"

static os_log_t QLRSearchLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "radial.search");
    });
    return log;
}

#pragma mark - window

@interface QLRSearchWindow : UIWindow
@end

@implementation QLRSearchWindow
// The keyboard is only offered to a key window, and SpringBoard's own windows
// never become key: this one does while the pad is up.
- (BOOL)canBecomeKeyWindow {
    return YES;
}
@end

#pragma mark - row

@interface QLRSearchCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
- (void)applyApp:(QLRApp *)app;
@end

@implementation QLRSearchCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self != nil) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleDefault;
        UIView *picked = [[UIView alloc] init];
        picked.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
        self.selectedBackgroundView = picked;

        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        [self.contentView addSubview:_iconView];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.textColor = [UIColor whiteColor];
        _nameLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightRegular];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_nameLabel];
    }
    return self;
}

- (void)applyApp:(QLRApp *)app {
    self.nameLabel.text = app.name.length > 0 ? app.name : app.bundleID;
    self.iconView.image = QLRDisplayIconForBundleID(app.bundleID, 28.0);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    CGFloat side = 30.0;
    self.iconView.frame = CGRectMake(16.0, round((bounds.size.height - side) * 0.5), side, side);
    CGFloat left = CGRectGetMaxX(self.iconView.frame) + 12.0;
    self.nameLabel.frame = CGRectMake(left, 0.0, MAX(bounds.size.width - left - 16.0, 1.0), bounds.size.height);
}

@end

#pragma mark - panel

@interface QLRSearchPanel () <UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) QLRSearchWindow *window;
@property (nonatomic, strong) UIView *container;
@property (nonatomic, strong) UIView *dimView;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UISearchTextField *field;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, copy) NSArray<QLRApp *> *allApps;
@property (nonatomic, copy) NSArray<QLRApp *> *results;
@property (nonatomic, assign) CGRect display;
@property (nonatomic, assign) BOOL closed;
@end

@implementation QLRSearchPanel

+ (instancetype)presentInScene:(UIWindowScene *)scene {
    if (scene == nil) {
        return nil;
    }
    QLRSearchPanel *panel = [[QLRSearchPanel alloc] init];
    [panel openInScene:scene];
    return panel;
}

- (CGSize)displaySize {
    return self.display.size;
}

/// Same shape as the menu's own container: the window is the scene's portrait
/// rectangle and never carries a transform, while the card is laid out in the
/// display's own space inside a container turned by the map's inverse, so the
/// pad is upright and centred in either orientation.
- (void)openInScene:(UIWindowScene *)scene {
    CGRect display = QLRDisplayBounds();
    if (CGRectIsEmpty(display)) {
        os_log(QLRSearchLog(), "search pad: no display bounds");
        return;
    }
    self.display = display;
    CGRect sceneBounds = scene.coordinateSpace.bounds;
    if (CGRectIsEmpty(sceneBounds)) {
        sceneBounds = display;
    }

    UIView *host = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, sceneBounds.size.width, sceneBounds.size.height)];
    host.backgroundColor = [UIColor clearColor];

    UIView *container = [[UIView alloc] initWithFrame:display];
    container.backgroundColor = [UIColor clearColor];
    [host addSubview:container];
    CGAffineTransform map = QLRDisplayToViewTransform(host, display);
    container.transform = CGAffineTransformMake(map.a, map.b, map.c, map.d, 0.0, 0.0);
    container.center = CGPointApplyAffineTransform(CGPointMake(CGRectGetMidX(display), CGRectGetMidY(display)), map);
    self.container = container;

    UIView *dim = [[UIView alloc] initWithFrame:container.bounds];
    dim.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.34];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backdropTapped)]];
    [container addSubview:dim];
    self.dimView = dim;

    CGFloat wide = MIN(display.size.width - 32.0, 560.0);
    CGFloat tall = MIN(display.size.height - 80.0, 620.0);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(round((display.size.width - wide) * 0.5),
                                                            round((display.size.height - tall) * 0.5),
                                                            wide, tall)];
    card.backgroundColor = [UIColor colorWithWhite:0.11 alpha:0.98];
    card.layer.cornerRadius = 24.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    [container addSubview:card];
    self.card = card;

    UISearchTextField *field = [[UISearchTextField alloc] initWithFrame:CGRectMake(14.0, 14.0, wide - 28.0, 44.0)];
    field.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    field.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    field.layer.cornerRadius = 10.0;
    field.layer.cornerCurve = kCACornerCurveContinuous;
    field.textColor = [UIColor whiteColor];
    field.tintColor = [UIColor whiteColor];
    field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"搜索应用"
                                                                 attributes:@{NSForegroundColorAttributeName:
                                                                                  [UIColor colorWithWhite:1.0 alpha:0.40]}];
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.spellCheckingType = UITextSpellCheckingTypeNo;
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    field.returnKeyType = UIReturnKeyGo;
    field.delegate = self;
    [field addTarget:self action:@selector(textChanged) forControlEvents:UIControlEventEditingChanged];
    [card addSubview:field];
    self.field = field;

    CGFloat tableTop = CGRectGetMaxY(field.frame) + 8.0;
    UITableView *table = [[UITableView alloc] initWithFrame:CGRectMake(0.0, tableTop, wide, tall - tableTop - 8.0)
                                                      style:UITableViewStylePlain];
    table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    table.backgroundColor = [UIColor clearColor];
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
    table.rowHeight = 52.0;
    table.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    table.dataSource = self;
    table.delegate = self;
    [table registerClass:[QLRSearchCell class] forCellReuseIdentifier:@"app"];
    [card addSubview:table];
    self.table = table;

    UILabel *empty = [[UILabel alloc] initWithFrame:CGRectMake(0.0, tableTop + 24.0, wide, 24.0)];
    empty.text = @"没有找到应用";
    empty.textColor = [UIColor colorWithWhite:1.0 alpha:0.45];
    empty.font = [UIFont systemFontOfSize:15.0];
    empty.textAlignment = NSTextAlignmentCenter;
    empty.hidden = YES;
    [card addSubview:empty];
    self.emptyLabel = empty;

    UIViewController *root = [[UIViewController alloc] init];
    root.view = host;
    QLRSearchWindow *window = [[QLRSearchWindow alloc] initWithWindowScene:scene];
    window.rootViewController = root;
    window.frame = CGRectMake(0.0, 0.0, sceneBounds.size.width, sceneBounds.size.height);
    window.backgroundColor = [UIColor clearColor];
    window.opaque = NO;
    window.windowLevel = UIWindowLevelStatusBar + 5.0;
    window.hidden = NO;
    [window makeKeyAndVisible];
    self.window = window;

    card.alpha = 0.0;
    card.transform = CGAffineTransformMakeScale(0.96, 0.96);
    [UIView animateWithDuration:0.16 animations:^{
        card.alpha = 1.0;
        card.transform = CGAffineTransformIdentity;
    }];

    [field becomeFirstResponder];
    [self loadApps];
    os_log(QLRSearchLog(), "search pad opened %.0fx%.0f", wide, tall);
}

- (void)loadApps {
    if (self.allApps != nil) {
        [self applyFilter];
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // Never on the main thread: a cold lookup is a few hundred milliseconds.
        NSArray<QLRApp *> *apps = QLRInstalledApps();
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.closed) {
                return;
            }
            self.allApps = apps;
            [self applyFilter];
        });
    });
}

- (void)textChanged {
    [self applyFilter];
}

- (void)applyFilter {
    NSString *query = [self.field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray<QLRApp *> *all = self.allApps ?: @[];
    if (query.length == 0) {
        self.results = all;
    } else {
        NSMutableArray<QLRApp *> *matches = [NSMutableArray arrayWithCapacity:16];
        for (QLRApp *app in all) {
            if ([app.name localizedCaseInsensitiveContainsString:query] ||
                [app.bundleID localizedCaseInsensitiveContainsString:query]) {
                [matches addObject:app];
            }
        }
        self.results = matches;
    }
    self.emptyLabel.hidden = self.results.count > 0 || self.allApps == nil;
    [self.table reloadData];
}

- (void)close {
    if (self.closed) {
        return;
    }
    self.closed = YES;
    [self.field resignFirstResponder];
    self.window.hidden = YES;
    self.window.rootViewController = nil;
    self.window = nil;
    self.card = nil;
    self.table = nil;
    self.field = nil;
    self.dimView = nil;
    self.container = nil;
    self.emptyLabel = nil;
    self.results = @[];
    self.allApps = nil;
}

- (void)dismiss {
    [self close];
}

- (void)backdropTapped {
    id<QLRSearchPanelDelegate> delegate = self.delegate;
    [self close];
    os_log(QLRSearchLog(), "search pad closed by backdrop");
    [delegate searchPanelDidRequestDismiss:self];
}

#pragma mark - table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.results.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    QLRSearchCell *cell = [tableView dequeueReusableCellWithIdentifier:@"app" forIndexPath:indexPath];
    [cell applyApp:self.results[(NSUInteger)indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if ((NSUInteger)indexPath.row >= self.results.count) {
        return;
    }
    NSString *bundleID = [self.results[(NSUInteger)indexPath.row].bundleID copy];
    id<QLRSearchPanelDelegate> delegate = self.delegate;
    [self close];
    os_log(QLRSearchLog(), "search chose %{public}@", bundleID);
    [delegate searchPanel:self didChooseBundleID:bundleID];
}

#pragma mark - text field

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (self.results.count > 0) {
        [self tableView:self.table didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    }
    return YES;
}

@end