// SPDX-License-Identifier: MIT
#import "QLRChoiceController.h"

#import "QLRChoices.h"
#import "QLRTableController.h"

// One option: a title and, under it, the sentence that says what choosing it
// does. 58 points holds both lines of text.
static const CGFloat QLRChoiceRowHeight = 58.0;

static NSString *const QLRChoiceRowValue = @"qlrChoiceValue";
static NSString *const QLRChoiceRowNote = @"qlrChoiceNote";
static NSString *const QLRChoiceRowSelected = @"qlrChoiceSelected";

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

/// The option a row stands for, or nil for the group header the framework draws.
- (PSSpecifier *)optionAtRow:(NSInteger)row {
    PSSpecifier *specifier = [self specifierAtRow:row];
    return [specifier propertyForKey:QLRChoiceRowValue] != nil ? specifier : nil;
}

#pragma mark - Drawing

- (CGFloat)heightForRow:(NSInteger)row {
    return [self optionAtRow:row] != nil ? QLRChoiceRowHeight : -1.0;
}

- (UITableViewCell *)cellForRow:(NSInteger)row inTable:(UITableView *)tableView {
    PSSpecifier *specifier = [self optionAtRow:row];
    if (specifier == nil) {
        return nil;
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

#pragma mark - Choosing

- (BOOL)selectRow:(NSInteger)row inTable:(UITableView *)tableView {
    PSSpecifier *specifier = [self optionAtRow:row];
    if (specifier == nil) {
        return NO;
    }
    QLRDomainSetValue([self domainKey], [specifier propertyForKey:QLRChoiceRowValue]);
    // Back to the front page, whose row for this value now names what was just
    // chosen; the tick on this page is asked for again the next time it opens.
    [self.navigationController popViewControllerAnimated:YES];
    return YES;
}

@end

#define QLR_CHOICE_PAGE(ClassName, KeyName) \
    @implementation ClassName               \
    - (NSString *)domainKey {               \
        return KeyName;                     \
    }                                       \
    @end

QLR_CHOICE_PAGE(QLRSideChoiceController, @"side")
QLR_CHOICE_PAGE(QLRTriggerPositionChoiceController, @"triggerPosition")
QLR_CHOICE_PAGE(QLRLandscapeTriggerPositionChoiceController, @"landscapeTriggerPosition")
QLR_CHOICE_PAGE(QLRIconSizeChoiceController, @"iconSize")
QLR_CHOICE_PAGE(QLRRingGapChoiceController, @"ringGap")
QLR_CHOICE_PAGE(QLRAnimationChoiceController, @"animationStyle")
