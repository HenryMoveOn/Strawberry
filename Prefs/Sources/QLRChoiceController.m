// SPDX-License-Identifier: MIT
#import "QLRChoiceController.h"

#import "QLRChoices.h"

// One option: a title and, under it, the sentence that says what choosing it
// does. 58 points holds both lines of text at every Dynamic Type size the row
// itself does not grow past.
static const CGFloat QLRChoiceRowHeight = 58.0;

static NSString *const QLRChoiceRowValue = @"qlrChoiceValue";
static NSString *const QLRChoiceRowNote = @"qlrChoiceNote";
static NSString *const QLRChoiceRowSelected = @"qlrChoiceSelected";

/// The framework's controller is the data source and delegate of a table it
/// holds privately, and the public header says so about neither. These are the
/// three questions this page has to pass on for the rows it does not draw.
@interface PSListController (QLRTableDelegate)
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath;
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath;
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath;
@end

/// The page's rows are plain cells drawn by the controller. The framework's
/// reload path expects its own cell classes on screen, so this class answers
/// the two messages it sends them and leaves the drawing to the page.
@interface QLRChoiceCell : UITableViewCell
@end

@implementation QLRChoiceCell

- (void)reloadFromSpecifier:(PSSpecifier *)specifier {
}

- (void)reloadFromSpecifier:(PSSpecifier *)specifier animated:(BOOL)animated {
}

- (void)setSpecifier:(PSSpecifier *)specifier {
}

@end

@implementation QLRChoiceController

- (NSString *)domainKey {
    return @"";
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = QLRChoicePageTitle([self domainKey]);
}

- (NSArray *)specifiers {
    if (_specifiers != nil) {
        return _specifiers;
    }
    NSString *key = [self domainKey];
    NSMutableArray *rows = [NSMutableArray array];
    PSSpecifier *group = [PSSpecifier groupSpecifierWithName:QLRChoicePageTitle(key)];
    [group setProperty:QLRChoicePageNote(key) forKey:@"footerText"];
    [rows addObject:group];

    id current = QLRChoiceCurrentValue(key);
    for (NSDictionary *option in QLRChoiceOptions(key)) {
        PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:option[QLRChoiceTitleKey]
                                                          target:self
                                                             set:NULL
                                                             get:NULL
                                                          detail:nil
                                                            cell:PSStaticTextCell
                                                            edit:nil];
        [row setProperty:option[QLRChoiceValueKey] forKey:QLRChoiceRowValue];
        [row setProperty:option[QLRChoiceNoteKey] forKey:QLRChoiceRowNote];
        [row setProperty:@(QLRChoiceValueMatches(option[QLRChoiceValueKey], current))
                  forKey:QLRChoiceRowSelected];
        [rows addObject:row];
    }
    _specifiers = rows;
    return _specifiers;
}

/// The option a table row stands for, or nil for a row the framework draws (the
/// group header, which carries the page's footer).
- (PSSpecifier *)optionAtRow:(NSInteger)row {
    NSArray *rows = [self specifiers];
    if (row < 0 || row >= (NSInteger)rows.count) {
        return nil;
    }
    PSSpecifier *specifier = rows[(NSUInteger)row];
    return [specifier propertyForKey:QLRChoiceRowValue] != nil ? specifier : nil;
}

/// The table the framework keeps, found by shape: the public header names
/// neither the table nor a property holding it.
- (UITableView *)qlr_tableView {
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

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self optionAtRow:indexPath.row] != nil) {
        return QLRChoiceRowHeight;
    }
    return [super tableView:tableView heightForRowAtIndexPath:indexPath];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *specifier = [self optionAtRow:indexPath.row];
    if (specifier == nil) {
        return [super tableView:tableView cellForRowAtIndexPath:indexPath];
    }
    static NSString *const identifier = @"QLRChoiceCell";
    QLRChoiceCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[QLRChoiceCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
        cell.textLabel.textColor = [UIColor labelColor];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        // The table is grouped, so a plain cell's own background would be the
        // wrong side of the two the system uses there.
        cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    }
    cell.textLabel.text = specifier.name;
    cell.detailTextLabel.text = [specifier propertyForKey:QLRChoiceRowNote];
    BOOL selected = [[specifier propertyForKey:QLRChoiceRowSelected] boolValue];
    cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *specifier = [self optionAtRow:indexPath.row];
    if (specifier == nil) {
        [super tableView:tableView didSelectRowAtIndexPath:indexPath];
        return;
    }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self choose:specifier];
}

- (void)choose:(PSSpecifier *)specifier {
    QLRDomainSetValue([self domainKey], [specifier propertyForKey:QLRChoiceRowValue]);
    // Back to the front page, whose row for this value now names what was just
    // chosen; the tick on this page is asked for again the next time it opens.
    [self.navigationController popViewControllerAnimated:YES];
}

/// The page's ticks come from its own specifiers, so a reload only has to draw
/// them again — the framework's reload would look for its cell classes instead.
/// Nothing is reloaded before the view is there: asking for the table is what
/// builds it.
- (void)reloadSpecifiers {
    if (self.isViewLoaded) {
        [[self qlr_tableView] reloadData];
    }
}

@end

#define QLR_CHOICE_PAGE(ClassName, KeyName) \
    @implementation ClassName               \
    - (NSString *)domainKey {               \
        return KeyName;                     \
    }                                       \
    @end

QLR_CHOICE_PAGE(QLRSideChoiceController, @"side")
QLR_CHOICE_PAGE(QLRTriggerWidthChoiceController, @"triggerWidth")
QLR_CHOICE_PAGE(QLRTopInsetChoiceController, @"triggerTopInset")
QLR_CHOICE_PAGE(QLRBottomInsetChoiceController, @"triggerBottomInset")
QLR_CHOICE_PAGE(QLRIconSizeChoiceController, @"iconSize")
QLR_CHOICE_PAGE(QLRRingGapChoiceController, @"ringGap")
QLR_CHOICE_PAGE(QLRAnimationChoiceController, @"animationStyle")
