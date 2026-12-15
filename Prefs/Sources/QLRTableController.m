// SPDX-License-Identifier: MIT
#import "QLRTableController.h"

#import "QLRChoices.h"

NSString *const QLRRowDetailKey = @"qlrDetail";
NSString *const QLRRowActionKey = @"qlrAction";

// The measurements of a grouped table, so the rows, titles and notes drawn here
// look like the ones Settings draws: a 44-point row, text 20 points from the
// edge, a 13-point group title in the secondary colour, and a note of the same
// size with room above and below it.
static const CGFloat QLRRowHeight = 44.0;
static const CGFloat QLRTextInset = 20.0;
static const CGFloat QLRHeaderHeight = 38.0;
static const CGFloat QLRUntitledHeaderHeight = 14.0;
static const CGFloat QLRSectionTextTop = 6.0;
static const CGFloat QLRSectionTextBottom = 10.0;

static UIFont *QLRSectionFont(void) {
    return [UIFont systemFontOfSize:13.0];
}

/// The cell a page draws. The framework's reload still sends cells its own
/// messages — the specifier a cell should show, the value it should carry — and
/// these cells have already been drawn by their page, so they answer and leave
/// the content alone. Its model of the page is not consulted at all.
@interface QLRRowCell : UITableViewCell
@end

@implementation QLRRowCell

- (void)setSpecifier:(PSSpecifier *)specifier {
}

- (PSSpecifier *)specifier {
    return nil;
}

- (void)reloadFromSpecifier:(PSSpecifier *)specifier {
}

- (void)reloadFromSpecifier:(PSSpecifier *)specifier animated:(BOOL)animated {
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
}

- (void)setValue:(id)value {
}

@end

/// A switch row. The switch is the cell's accessory view, and a flip is handed
/// to the page the row belongs to, which is what stores it.
@interface QLRSwitchRowCell : QLRRowCell
@property (nonatomic, strong) UISwitch *toggle;
@property (nonatomic, copy) void (^flipped)(BOOL on);
@end

@implementation QLRSwitchRowCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self == nil) {
        return nil;
    }
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
    [_toggle addTarget:self action:@selector(toggleFlipped:)
      forControlEvents:UIControlEventValueChanged];
    self.accessoryView = _toggle;
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.accessoryView = self.toggle;
    self.flipped = nil;
}

- (void)toggleFlipped:(UISwitch *)sender {
    void (^flipped)(BOOL) = self.flipped;
    if (flipped != nil) {
        flipped(sender.isOn);
    }
}

@end

/// A group's title, or the note under the group. The text is a label inset like
/// a row's, measured here so the height the table is given is the height the
/// text needs.
@interface QLRSectionView : UIView
@property (nonatomic, strong) UILabel *label;
/// YES puts the text at the bottom of the view (a title), NO at the top (a note).
@property (nonatomic, assign) BOOL textAtBottom;
@end

@implementation QLRSectionView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) {
        return nil;
    }
    self.backgroundColor = [UIColor clearColor];
    _label = [[UILabel alloc] initWithFrame:CGRectZero];
    _label.numberOfLines = 0;
    _label.font = QLRSectionFont();
    _label.textColor = [UIColor secondaryLabelColor];
    [self addSubview:_label];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = MAX(0.0, CGRectGetWidth(self.bounds) - QLRTextInset * 2.0);
    CGSize fit = [self.label sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    CGFloat top = self.textAtBottom
                      ? CGRectGetHeight(self.bounds) - QLRSectionTextBottom - fit.height
                      : QLRSectionTextTop;
    self.label.frame = CGRectMake(QLRTextInset, top, width, fit.height);
}

@end

@interface QLRTableController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation QLRTableController

#pragma mark - The rows

- (NSArray *)specifiers {
    return _specifiers ?: @[];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Every page reads the domain again when it is shown: a value changed on
    // another page shows up in the label that names it.
    _specifiers = [self buildSpecifiers];
    [self reloadSpecifiers];
}

/// The page's rows are a flat list, and it answers every question about them
/// itself (`sectionStarts` turns a group row into the section that follows it).
/// The framework's own setter expects rows grouped into sections and leaves its
/// bookkeeping empty for a flat list, which then takes Settings down the moment
/// another page is pushed, so the rows are handed over directly and only the
/// table is asked to draw them again.
- (void)reloadSpecifiers {
    if (self.isViewLoaded) {
        [[self table] reloadData];
    }
}

- (PSSpecifier *)specifierAtRow:(NSInteger)row {
    NSArray *rows = [self specifiers];
    if (row < 0 || row >= (NSInteger)rows.count) {
        return nil;
    }
    return rows[(NSUInteger)row];
}

#pragma mark - The table

- (UITableView *)table {
    UIView *view = self.view;
    if ([view isKindOfClass:[UITableView class]]) {
        return (UITableView *)view;
    }
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UITableView class]]) {
            return (UITableView *)subview;
        }
    }
    return nil;
}

/// The index the row at `indexPath` has in the page's own specifiers, or -1.
/// A group specifier opens the section after it and is drawn as that section's
/// header, so it is never a row: the framework counts sections that way, and a
/// page that counted its rows itself would draw past the end of its own list.
- (NSArray<NSNumber *> *)sectionStarts {
    NSArray *rows = [self specifiers];
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    if (rows.count > 0 && ((PSSpecifier *)rows[0]).cellType != PSGroupCell) {
        [starts addObject:@0];
    }
    for (NSUInteger index = 0; index < rows.count; index++) {
        if (((PSSpecifier *)rows[index]).cellType == PSGroupCell) {
            [starts addObject:@(index + 1)];
        }
    }
    return starts;
}

- (NSInteger)rowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray<NSNumber *> *starts = [self sectionStarts];
    if (indexPath.section < 0 || indexPath.section >= (NSInteger)starts.count ||
        indexPath.row < 0) {
        return -1;
    }
    NSInteger row = starts[(NSUInteger)indexPath.section].integerValue + indexPath.row;
    // Past the end of the page, or onto the group row that opens the next
    // section: a reload asks about the rows it drew last, which a rebuilt page
    // may no longer have.
    NSArray *specifiers = [self specifiers];
    if (row >= (NSInteger)specifiers.count ||
        ((PSSpecifier *)specifiers[(NSUInteger)row]).cellType == PSGroupCell) {
        return -1;
    }
    return row;
}

/// The group specifier that titles a section, or nil.
- (PSSpecifier *)groupSpecifierForSection:(NSInteger)section {
    NSArray<NSNumber *> *starts = [self sectionStarts];
    if (section < 0 || section >= (NSInteger)starts.count) {
        return nil;
    }
    NSInteger start = starts[(NSUInteger)section].integerValue;
    if (start <= 0) {
        return nil;
    }
    PSSpecifier *group = [self specifierAtRow:start - 1];
    return group.cellType == PSGroupCell ? group : nil;
}

/// The page decides how many sections the table has. Left to the framework it
/// answers from its own copy of the page, and once a page rebuilds its rows —
/// a search narrows the list, a tick moves one item into the group at the top —
/// that copy is a page out of date, and the section it still counts has no rows
/// in the page's own list.
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)[self sectionStarts].count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    NSArray<NSNumber *> *starts = [self sectionStarts];
    if (section < 0 || section >= (NSInteger)starts.count) {
        return 0;
    }
    NSInteger start = starts[(NSUInteger)section].integerValue;
    // The next section begins with its group specifier, which is not a row of
    // this one.
    NSInteger end = (section + 1 < (NSInteger)starts.count)
                        ? starts[(NSUInteger)section + 1].integerValue - 1
                        : (NSInteger)[self specifiers].count;
    return MAX(0, end - start);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger row = [self rowAtIndexPath:indexPath];
    CGFloat height = row >= 0 ? [self heightForRow:row] : -1.0;
    // A row the page no longer has is still asked about by a reload of the rows
    // it drew a moment ago; the plain height answers it.
    return height >= 0.0 ? height : QLRRowHeight;
}

- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForRowAtIndexPath:(NSIndexPath *)indexPath {
    // The same height for every row: an estimate only places the scroll bar, and
    // the framework's own answer reads its copy of the page, which a rebuild has
    // left behind.
    return [self tableView:tableView heightForRowAtIndexPath:indexPath];
}

#pragma mark - Group titles and notes

- (NSString *)titleForSection:(NSInteger)section {
    return [[self groupSpecifierForSection:section].name uppercaseString];
}

- (NSString *)noteForSection:(NSInteger)section {
    id text = [[self groupSpecifierForSection:section] propertyForKey:@"footerText"];
    return [text isKindOfClass:[NSString class]] ? text : nil;
}

- (CGFloat)textHeight:(NSString *)text inTable:(UITableView *)tableView {
    if (text.length == 0) {
        return 0.0;
    }
    CGFloat width = MAX(0.0, CGRectGetWidth(tableView.bounds) - QLRTextInset * 2.0);
    CGRect box = [text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                    options:NSStringDrawingUsesLineFragmentOrigin
                                 attributes:@{NSFontAttributeName: QLRSectionFont()}
                                    context:nil];
    return ceil(CGRectGetHeight(box));
}

/// The title and the note are drawn from this page's own rows, never asked of
/// the framework: its answers come from the copy of the page it built when the
/// rows were first shown, so once a page rebuilds them a title lands on the
/// wrong section and a group row is drawn as a row.
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return nil;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSString *title = [self titleForSection:section];
    if (title.length == 0) {
        return nil;
    }
    QLRSectionView *view = [[QLRSectionView alloc] initWithFrame:CGRectZero];
    view.textAtBottom = YES;
    view.label.text = title;
    return view;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return [self titleForSection:section].length > 0 ? QLRHeaderHeight : QLRUntitledHeaderHeight;
}

- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForHeaderInSection:(NSInteger)section {
    return [self tableView:tableView heightForHeaderInSection:section];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return nil;
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    NSString *note = [self noteForSection:section];
    if (note.length == 0) {
        return nil;
    }
    QLRSectionView *view = [[QLRSectionView alloc] initWithFrame:CGRectZero];
    view.textAtBottom = NO;
    view.label.text = note;
    return view;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    NSString *note = [self noteForSection:section];
    if (note.length == 0) {
        return 0.0;
    }
    return QLRSectionTextTop + [self textHeight:note inTable:tableView] + QLRSectionTextBottom;
}

- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForFooterInSection:(NSInteger)section {
    return [self tableView:tableView heightForFooterInSection:section];
}

/// The framework answers a header's alignment out of the section bookkeeping it
/// only fills when it loads a plist, and a page that builds its rows never does:
/// it indexes an empty array there and the pane crashes the moment it is shown.
/// Nothing on these pages asks for it — a title and a note are drawn by
/// `QLRSectionView` — so the alignment the framework would draw its own header
/// with never matters.
- (NSInteger)tableView:(UITableView *)tableView titleAlignmentForHeaderInSection:(NSInteger)section {
    return 0;
}

- (NSInteger)tableView:(UITableView *)tableView titleAlignmentForFooterInSection:(NSInteger)section {
    return 0;
}

#pragma mark - Cells

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger row = [self rowAtIndexPath:indexPath];
    if (row < 0) {
        // A row of a page that has been replaced: the cell is on screen already
        // and is about to go, so an empty one will do.
        return [[QLRRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    }
    UITableViewCell *cell = [self cellForRow:row inTable:tableView];
    return cell != nil ? cell : [self plainCellForRow:row inTable:tableView];
}

/// The cell for a row the page does not draw itself, by the kind of row it is.
- (UITableViewCell *)plainCellForRow:(NSInteger)row inTable:(UITableView *)tableView {
    PSSpecifier *specifier = [self specifierAtRow:row];
    switch (specifier.cellType) {
        case PSSwitchCell:
            return [self switchCellForRow:row specifier:specifier inTable:tableView];
        case PSButtonCell: {
            static NSString *const identifier = @"QLRButtonRowCell";
            QLRRowCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
            if (cell == nil) {
                cell = [[QLRRowCell alloc] initWithStyle:UITableViewCellStyleDefault
                                         reuseIdentifier:identifier];
            }
            cell.textLabel.text = specifier.name;
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.textColor = self.view.tintColor;
            cell.accessoryType = UITableViewCellAccessoryNone;
            return cell;
        }
        case PSLinkCell:
        case PSLinkListCell: {
            static NSString *const identifier = @"QLRLinkRowCell";
            QLRRowCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
            if (cell == nil) {
                cell = [[QLRRowCell alloc] initWithStyle:UITableViewCellStyleDefault
                                         reuseIdentifier:identifier];
            }
            cell.textLabel.text = specifier.name;
            cell.textLabel.textAlignment = NSTextAlignmentNatural;
            cell.textLabel.textColor = [UIColor labelColor];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        default: {
            static NSString *const identifier = @"QLRPlainRowCell";
            QLRRowCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
            if (cell == nil) {
                cell = [[QLRRowCell alloc] initWithStyle:UITableViewCellStyleDefault
                                         reuseIdentifier:identifier];
            }
            cell.textLabel.text = specifier.name;
            cell.textLabel.textAlignment = NSTextAlignmentNatural;
            cell.textLabel.textColor = [UIColor labelColor];
            cell.accessoryType = UITableViewCellAccessoryNone;
            return cell;
        }
    }
}

- (UITableViewCell *)switchCellForRow:(NSInteger)row
                            specifier:(PSSpecifier *)specifier
                              inTable:(UITableView *)tableView {
    static NSString *const identifier = @"QLRSwitchRowCell";
    QLRSwitchRowCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[QLRSwitchRowCell alloc] initWithStyle:UITableViewCellStyleDefault
                                       reuseIdentifier:identifier];
    }
    cell.textLabel.text = specifier.name;
    cell.toggle.on = [self valueForSwitchRow:specifier];
    __weak QLRTableController *weakSelf = self;
    cell.flipped = ^(BOOL on) {
        [weakSelf setValue:on forSwitchRow:specifier];
    };
    return cell;
}

- (BOOL)valueForSwitchRow:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"qlrKey"];
    id stored = key.length > 0 ? QLRDomainValue(key) : nil;
    if (stored != nil) {
        return [stored boolValue];
    }
    id fallback = [specifier propertyForKey:@"qlrFallback"];
    return fallback != nil ? [fallback boolValue] : YES;
}

- (void)setValue:(BOOL)value forSwitchRow:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"qlrKey"];
    if (key.length > 0) {
        QLRDomainSetValue(key, @(value));
    }
}

#pragma mark - Taps

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self rowAtIndexPath:indexPath] >= 0 ? indexPath : nil;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return NO;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger row = [self rowAtIndexPath:indexPath];
    PSSpecifier *specifier = row >= 0 ? [self specifierAtRow:row] : nil;
    if (specifier == nil) {
        return;
    }
    Class page = [specifier propertyForKey:QLRRowDetailKey];
    if (page != Nil) {
        PSViewController *controller = [[page alloc] init];
        UINavigationController *navigation = self.navigationController;
        if (navigation != nil) {
            [navigation pushViewController:controller animated:YES];
        }
        return;
    }
    NSString *action = [specifier propertyForKey:QLRRowActionKey];
    id target = specifier.target ?: self;
    SEL selector = action.length > 0 ? NSSelectorFromString(action) : NULL;
    if (selector != NULL && [target respondsToSelector:selector]) {
        // The action is named by the row, so it is sent through the method's
        // own pointer: nothing here knows how it is declared.
        void (*send)(id, SEL, id) = (void (*)(id, SEL, id))[target methodForSelector:selector];
        if (send != NULL) {
            send(target, selector, specifier);
            return;
        }
    }
    [self selectRow:row inTable:tableView];
}

#pragma mark - What a page adds

- (UITableViewCell *)cellForRow:(NSInteger)row inTable:(UITableView *)tableView {
    return nil;
}

- (CGFloat)heightForRow:(NSInteger)row {
    return -1.0;
}

- (BOOL)selectRow:(NSInteger)row inTable:(UITableView *)tableView {
    return NO;
}

- (NSMutableArray *)buildSpecifiers {
    return nil;
}

@end
