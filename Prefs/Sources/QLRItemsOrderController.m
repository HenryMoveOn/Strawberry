// SPDX-License-Identifier: MIT
//
// Reordering the ring: one row per chosen entry, the same order the menu lays
// them out, dragged by the handle on its right. Every move is written to the
// `items` key at once, so the menu is in step as soon as the finger lifts.
// Nothing is selected yet is a state of its own: the ring then lists every app
// by name, and there is no order to change until some are ticked.
#import "QLRItemsOrderController.h"

#import "QLRApps.h"
#import "QLRChoices.h"
#import "QLRSettings.h"

@interface QLRItemsOrderController ()
/// The stored entries, kept here so a drag can reorder and write them without
/// asking the domain on every callback.
@property (nonatomic, copy) NSArray<NSString *> *entries;
@end

@implementation QLRItemsOrderController

- (instancetype)init {
    // The front page pushes its pages with `[[page alloc] init]`, so this is
    // where the grouped table comes from.
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self != nil) {
        self.title = @"环上应用排序";
    }
    return self;
}

#pragma mark - Life

- (void)viewDidLoad {
    [super viewDidLoad];
    UIBarButtonItem *sort = [[UIBarButtonItem alloc] initWithTitle:@"按名字"
                                                             style:UIBarButtonItemStylePlain
                                                            target:self
                                                            action:@selector(sortByName)];
    self.navigationItem.rightBarButtonItem = sort;
    // The handles are the page: nothing here is tapped to select a row, so it
    // opens in editing mode and stays there.
    [self setEditing:YES animated:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadEntries];
}

- (void)reloadEntries {
    QLRSettings *settings = [QLRSettings shared];
    [settings reload];
    self.entries = settings.itemBundleIDs ?: @[];
    self.navigationItem.rightBarButtonItem.enabled = self.entries.count > 1;
    [self.tableView reloadData];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX((NSInteger)self.entries.count, 1);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (self.entries.count == 0) {
        return @"还没有选应用。先在「环上的应用」里挑；一个都没选时圆环按名字显示全部应用，没有顺序可调。";
    }
    return @"按住右边的把手拖动即可改顺序，松手立刻生效，圆环按这里的次序排下去。「按名字」把当前这些应用按名字重排。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *const identifier = @"QLRItemsOrderCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    if (self.entries.count == 0) {
        cell.textLabel.text = @"还没有选应用";
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
        cell.imageView.image = nil;
        cell.showsReorderControl = NO;
        return cell;
    }
    NSString *entry = self.entries[indexPath.row];
    QLRApp *app = QLRAppForStoredEntry(entry);
    cell.textLabel.textColor = [UIColor labelColor];
    cell.textLabel.text = app.name.length > 0 ? app.name : entry;
    cell.imageView.image = QLRDisplayIconForBundleID(entry, 29.0);
    cell.showsReorderControl = YES;
    return cell;
}

#pragma mark - Editing

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.row < (NSInteger)self.entries.count;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView
           editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    // Drag handles only: a row leaves this list by being unticked on the picker.
    return UITableViewCellEditingStyleNone;
}

- (NSIndexPath *)tableView:(UITableView *)tableView
    targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)sourceIndexPath
                         toProposedIndexPath:(NSIndexPath *)proposedDestinationIndexPath {
    NSUInteger count = self.entries.count;
    if (count == 0 || proposedDestinationIndexPath.row >= (NSInteger)count) {
        return [NSIndexPath indexPathForRow:(NSInteger)count - 1 inSection:0];
    }
    return proposedDestinationIndexPath;
}

- (void)tableView:(UITableView *)tableView
    moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath
           toIndexPath:(NSIndexPath *)destinationIndexPath {
    NSUInteger count = self.entries.count;
    if (sourceIndexPath.row >= (NSInteger)count || destinationIndexPath.row >= (NSInteger)count) {
        return;
    }
    NSMutableArray<NSString *> *next = [self.entries mutableCopy];
    NSString *moved = next[sourceIndexPath.row];
    [next removeObjectAtIndex:sourceIndexPath.row];
    [next insertObject:moved atIndex:destinationIndexPath.row];
    self.entries = next;
    QLRDomainSetValue(@"items", next);
}

#pragma mark - Sorting by name

- (void)sortByName {
    if (self.entries.count < 2) {
        return;
    }
    NSArray<NSString *> *sorted = [self.entries sortedArrayUsingComparator:
        ^NSComparisonResult(NSString *left, NSString *right) {
            NSString *leftName = QLRAppForStoredEntry(left).name ?: left;
            NSString *rightName = QLRAppForStoredEntry(right).name ?: right;
            return [leftName localizedStandardCompare:rightName];
        }];
    self.entries = sorted;
    QLRDomainSetValue(@"items", sorted);
    [self.tableView reloadData];
}

@end
