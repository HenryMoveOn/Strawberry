// SPDX-License-Identifier: MIT
#import "QLRTableController.h"

NSString *const QLRRowDetailKey = @"qlrDetail";
NSString *const QLRRowActionKey = @"qlrAction";

/// The framework's controller is the data source and delegate of a table it
/// keeps privately, and the public header says so about neither. These are the
/// questions a page has to answer itself, or pass on for the rows it does not
/// draw.
@interface PSListController (QLRTableDelegate)
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView;
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section;
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath;
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath;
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

/// The page's ticks and labels come from its own rows, so a reload only has to
/// draw them again — the framework's reload looks for its own cell classes.
/// Nothing is reloaded before the view is there: asking for the table is what
/// builds it.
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
    if (height >= 0.0) {
        return height;
    }
    if (row < 0) {
        // A row the page no longer has. A reload still asks about the rows that
        // were on screen a moment ago, and the framework's answer reads the row
        // out of its own copy of the page, which is a page behind once the rows
        // have been rebuilt.
        return UITableViewAutomaticDimension;
    }
    return [super tableView:tableView heightForRowAtIndexPath:indexPath];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger row = [self rowAtIndexPath:indexPath];
    UITableViewCell *cell = row >= 0 ? [self cellForRow:row inTable:tableView] : nil;
    if (cell != nil) {
        return cell;
    }
    if (row < 0) {
        // Same as the height above: a row of a page that has been replaced.
        return [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    }
    return [super tableView:tableView cellForRowAtIndexPath:indexPath];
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
