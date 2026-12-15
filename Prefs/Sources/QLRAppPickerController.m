// SPDX-License-Identifier: MIT
//
// The two app pickers the pane links to: which apps the ring shows (several,
// in the order they are ticked) and which app sits in the centre (one). Both
// write the domain through QLRDomainSetValue, so the tweak hears about them the
// same way it hears about a switch on the front page.
//
// The page puts what is already chosen first, in the order the menu will use
// them, so the selection reads as the ring it is; the rest follows below, split
// into the system functions and the installed apps. Anything already chosen is
// not listed twice. A search field above the list narrows both halves while a
// name is typed, which is what makes a device with a few hundred apps usable
// without scrolling.
#import <Preferences/PSListController.h>

#import "QLRAppPicker.h"
#import "QLRApps.h"
#import "QLRChoices.h"
#import "QLRSettings.h"

@interface QLRAppPickerController () <UISearchBarDelegate>
/// The heading of the page: both pickers are the same page with a different key.
- (NSString *)pageTitle;
/// YES when several entries can be ticked, no for the one in the middle.
- (BOOL)allowsMultipleSelection;
/// The domain key this page writes.
- (NSString *)selectionKey;
/// The rows for the current selection and search text.
- (NSMutableArray *)buildRows;
/// The stored selection, read once when the page appears and kept up to date
/// here: asking the domain for every row would reread the preferences once per
/// cell.
@property (nonatomic, copy) NSArray<NSString *> *selectionCache;
/// The list this page ticks, from the settings just reloaded. The ring's page and
/// a panel's page differ only in which list this is.
- (NSArray<NSString *> *)storedSelectionFromSettings:(QLRSettings *)settings;
/// What is in the search field, trimmed; empty shows the whole list.
@property (nonatomic, copy) NSString *searchQuery;
@property (nonatomic, strong) UISearchBar *searchBar;

- (void)addURL;
- (void)appendURLNamed:(NSString *)name urlString:(NSString *)urlString;
- (void)showInvalidURLAlert;
@end

@implementation QLRAppPickerController

- (BOOL)allowsMultipleSelection {
    return NO;
}

- (NSString *)selectionKey {
    return @"items";
}

- (NSString *)pageTitle {
    return self.allowsMultipleSelection ? @"环上的应用" : @"圆盘正中";
}

#pragma mark - Life

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [self pageTitle];
    if (self.allowsMultipleSelection) {
        UIBarButtonItem *addURL = [[UIBarButtonItem alloc] initWithTitle:@"添加 URL"
                                                                    style:UIBarButtonItemStylePlain
                                                                   target:self
                                                                   action:@selector(addURL)];
        self.navigationItem.rightBarButtonItem = addURL;
    }
}

- (void)viewWillAppear:(BOOL)animated {
    // The selection is read before the rows are rebuilt, so every tick on the
    // page starts out matching the domain.
    [self loadSelection];
    [super viewWillAppear:animated];
    [self installSearchBar];
}

- (void)loadSelection {
    QLRSettings *settings = [QLRSettings shared];
    [settings reload];
    self.selectionCache = [self storedSelectionFromSettings:settings];
}

- (NSArray<NSString *> *)storedSelectionFromSettings:(QLRSettings *)settings {
    if (self.allowsMultipleSelection) {
        return settings.itemBundleIDs ?: @[];
    }
    NSString *bundleID = settings.centerBundleID;
    return bundleID.length > 0 ? @[bundleID] : @[];
}

- (NSArray<NSString *> *)currentSelection {
    if (self.selectionCache == nil) {
        [self loadSelection];
    }
    return self.selectionCache ?: @[];
}

/// A search field above the list. It is the table's header view rather than a
/// row, so the pages that rebuild their rows on every tick cannot lose it —
/// and the pages do rebuild them, which is exactly what keeps the list in step
/// with what is typed.
- (void)installSearchBar {
    UITableView *table = [self table];
    if (table == nil) {
        return;
    }
    if (self.searchBar == nil) {
        UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0.0, 0.0,
                                                                        CGRectGetWidth(table.bounds), 44.0)];
        bar.delegate = self;
        bar.searchBarStyle = UISearchBarStyleMinimal;
        bar.placeholder = self.allowsMultipleSelection ? @"搜索应用或系统功能" : @"搜索应用";
        bar.autocapitalizationType = UITextAutocapitalizationTypeNone;
        bar.autocorrectionType = UITextAutocorrectionTypeNo;
        bar.spellCheckingType = UITextSpellCheckingTypeNo;
        bar.returnKeyType = UIReturnKeyDone;
        self.searchBar = bar;
    }
    if (table.tableHeaderView != self.searchBar) {
        table.tableHeaderView = self.searchBar;
    }
    if (self.searchBar.text.length == 0 && self.searchQuery.length > 0) {
        self.searchBar.text = self.searchQuery;
    }
}

#pragma mark - Custom URLs

- (void)addURL {
    if (!self.allowsMultipleSelection) {
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"添加 URL"
                                                                   message:@"添加一个独立的触发项。选中后，在圆环上滑到它并松手即可打开。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"显示名称（可留空）";
        field.returnKeyType = UIReturnKeyNext;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"URL，例如 https://example.com";
        field.keyboardType = UIKeyboardTypeURL;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.spellCheckingType = UITextSpellCheckingTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak QLRAppPickerController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"添加" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        QLRAppPickerController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        NSString *name = alert.textFields.firstObject.text;
        NSString *url = QLRValidatedURLString(alert.textFields.lastObject.text);
        if (url.length == 0) {
            [strongSelf showInvalidURLAlert];
            return;
        }
        [strongSelf appendURLNamed:name urlString:url];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)appendURLNamed:(NSString *)name urlString:(NSString *)urlString {
    NSString *url = QLRValidatedURLString(urlString);
    if (url.length == 0) {
        [self showInvalidURLAlert];
        return;
    }
    QLRSettings *settings = [QLRSettings shared];
    [settings reload];
    NSString *trimmedName = [name stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *displayName = trimmedName.length > 0 ? trimmedName : url;
    NSString *identifier = NSUUID.UUID.UUIDString.lowercaseString;
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *urlItems = [settings.urlItems mutableCopy] ?: [NSMutableArray array];
    [urlItems addObject:@{ @"id": identifier, @"name": displayName, @"url": url }];
    // Store the record first, so the URL entry is resolvable as soon as the
    // selection notification reaches SpringBoard.
    QLRDomainSetValue(@"urlItems", urlItems);

    NSMutableArray<NSString *> *selection = [[self currentSelection] mutableCopy];
    NSString *entry = [QLRURLPrefix stringByAppendingString:identifier];
    while ((NSInteger)selection.count >= QLRMenuMaxItems) {
        [selection removeObjectAtIndex:0];
    }
    [selection addObject:entry];
    [self storeSelection:selection];
    self.selectionCache = [selection copy];
    _specifiers = [self buildRows];
    [self reloadSpecifiers];
}

- (void)showInvalidURLAlert {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"URL 无效"
                                                                   message:@"请输入完整的 URL 和协议，例如 https://example.com、mailto:name@example.com 或 tel:123456。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Search

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    NSString *trimmed = [searchText stringByTrimmingCharactersInSet:
                                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmed isEqualToString:self.searchQuery ?: @""]) {
        return;
    }
    self.searchQuery = trimmed.length > 0 ? trimmed : nil;
    // The rows are replaced before the table is asked to redraw: a reload with
    // no specifiers behind it leaves the framework's own section bookkeeping
    // one group wide, and the cell after that reaches past the end of an array.
    _specifiers = [self buildRows];
    [self reloadSpecifiers];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

#pragma mark - Rows

- (NSArray *)specifiers {
    if (_specifiers == nil) {
        _specifiers = [self buildRows];
    }
    return _specifiers;
}

/// Handed to the base's viewWillAppear, so the table is never asked to redraw a
/// page whose rows have been thrown away.
- (NSMutableArray *)buildSpecifiers {
    return [self buildRows];
}

/// YES on the ring's page and NO on a panel's own page: a panel holds apps,
/// actions, shortcuts and URLs, not another panel inside itself.
- (BOOL)listsPanels {
    return self.allowsMultipleSelection;
}

- (NSMutableArray *)buildRows {
    NSArray<NSString *> *selected = [self currentSelection];
    if (self.searchQuery.length > 0) {
        return [self searchRowsForQuery:self.searchQuery selected:selected];
    }

    NSMutableArray *rows = [NSMutableArray array];
    // The page explains itself once, on whichever group ends up first: the
    // chosen ones when there are any, otherwise the list of what can be chosen.
    __block NSString *note = self.allowsMultipleSelection
        ? @"勾选的先后就是图标在环上的次序，再点一次取消。右上角「添加 URL」会新增一个独立的 URL 条目并自动选中，可以连续添加多个。一个都不选时按名字显示全部应用。环上最多放 68 个，满了再勾会先让最早选的那个让位。上面的搜索框可以按名字找。"
        : @"选一个应用放在圆盘正中，点它就是打开它。不选时正中是那个四格圆点，点它只收起菜单。";

    NSArray<QLRApp *> *picked = [self entriesForStoredIDs:selected];
    if (picked.count > 0) {
        PSSpecifier *group = [self groupNamed:(self.allowsMultipleSelection
                                                  ? @"已选择（按环上的次序）"
                                                  : @"已选择")
                                        note:note];
        note = self.allowsMultipleSelection
            ? @"从上到下就是图标出现的次序。点一下取消，它会回到下面的列表里；想换次序，就取消后按新次序再勾。"
            : @"圆盘正中现在显示这一个。点一下取消，正中会变回那个四格圆点。";
        [rows addObject:group];
        for (QLRApp *app in picked) {
            [rows addObject:[self pickerRowForEntry:app]];
        }
    }

    NSArray<QLRApp *> *actions = [self unselectedEntriesFrom:QLRSystemActions() selection:selected];
    if (actions.count > 0) {
        [rows addObject:[self groupNamed:@"系统功能"
                                    note:(note != nil ? note : @"控制中心、通知中心、蓝牙与 Wi-Fi 开关也能放进来，点一下就是切换。")]];
        note = nil;
        for (QLRApp *action in actions) {
            [rows addObject:[self pickerRowForEntry:action]];
        }
    }

    if ([self listsPanels]) {
        NSArray<QLRApp *> *panels = [self unselectedEntriesFrom:QLRPanels() selection:selected];
        if (panels.count > 0) {
            [rows addObject:[self groupNamed:@"面板"
                                        note:(note != nil ? note : @"选中一个面板后，滑到它松手不会打开应用，而是在屏幕正中弹出这个面板自己的条目，点哪个就打开哪个。面板里的内容在设置首页各自的页面里配置。")]];
            note = nil;
            for (QLRApp *panel in panels) {
                [rows addObject:[self pickerRowForEntry:panel]];
            }
        }
    }

    if (self.allowsMultipleSelection) {
        NSArray<QLRApp *> *shortcuts = [self unselectedEntriesFrom:QLRShortcuts() selection:selected];
        if (shortcuts.count > 0) {
            [rows addObject:[self groupNamed:@"应用快捷方式"
                                        note:(note != nil ? note : @"直接打开某个应用里的一个功能，比如微信扫一扫。点一下选中或取消。")]];
            note = nil;
            for (QLRApp *shortcut in shortcuts) {
                [rows addObject:[self pickerRowForEntry:shortcut]];
            }
        }
    }

    if (self.allowsMultipleSelection) {
        NSArray<QLRApp *> *urls = [self unselectedEntriesFrom:QLRURLItems() selection:selected];
        if (urls.count > 0) {
            [rows addObject:[self groupNamed:@"自定义 URL"
                                        note:(note != nil ? note : @"点一下选中或取消。每个 URL 都是独立条目，右上角可以继续添加新的 URL。")]];
            note = nil;
            for (QLRApp *url in urls) {
                [rows addObject:[self pickerRowForEntry:url]];
            }
        }
    }

    NSArray<QLRApp *> *apps = [self unselectedEntriesFrom:QLRInstalledApps() selection:selected];
    if (apps.count > 0) {
        [rows addObject:[self groupNamed:@"已安装的应用" note:note]];
        note = nil;
        for (QLRApp *app in apps) {
            [rows addObject:[self pickerRowForEntry:app]];
        }
    }
    if (note != nil) {
        // Nothing left to choose from: either everything is already chosen, or
        // the app list could not be read at all.
        NSString *text = [self allEntries].count > 0 ? @"能选的都已经在环上了。"
                                                     : @"读不到已安装的应用，稍后再试。";
        [rows addObject:[self groupNamed:text note:nil]];
    }
    return rows;
}

/// The rows a search shows: one flat list of what matches, ticked as it stands.
/// Ordering them under headings would hide half the matches behind a scroll.
- (NSMutableArray *)searchRowsForQuery:(NSString *)query selected:(NSArray<NSString *> *)selected {
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableArray<QLRApp *> *matches = [NSMutableArray array];
    for (QLRApp *entry in [self allEntries]) {
        if ([self entry:entry matchesQuery:query]) {
            [matches addObject:entry];
        }
    }
    if (matches.count == 0) {
        [rows addObject:[self groupNamed:[NSString stringWithFormat:@"没有与「%@」匹配的项", query] note:nil]];
        return rows;
    }
    [rows addObject:[self groupNamed:[NSString stringWithFormat:@"与「%@」匹配的 %lu 项", query,
                                                                (unsigned long)matches.count]
                                note:@"点一项就是选中或取消，和在下面的列表里点它一样。清空搜索框回到完整列表。"]];
    for (QLRApp *entry in matches) {
        [rows addObject:[self pickerRowForEntry:entry]];
    }
    return rows;
}

- (NSArray<QLRApp *> *)allEntries {
    NSMutableArray<QLRApp *> *entries = [NSMutableArray array];
    [entries addObjectsFromArray:QLRSystemActions()];
    if ([self listsPanels]) {
        [entries addObjectsFromArray:QLRPanels()];
    }
    if (self.allowsMultipleSelection) {
        [entries addObjectsFromArray:QLRShortcuts()];
        [entries addObjectsFromArray:QLRURLItems()];
    }
    [entries addObjectsFromArray:QLRInstalledApps()];
    return entries;
}

- (NSArray<QLRApp *> *)entriesForStoredIDs:(NSArray<NSString *> *)stored {
    NSMutableArray<QLRApp *> *entries = [NSMutableArray array];
    for (NSString *identifier in stored) {
        QLRApp *app = QLRAppForStoredEntry(identifier);
        if (app != nil) {
            [entries addObject:app];
        }
    }
    return entries;
}

- (NSArray<QLRApp *> *)unselectedEntriesFrom:(NSArray<QLRApp *> *)entries
                                    selection:(NSArray<NSString *> *)selection {
    NSMutableArray<QLRApp *> *rest = [NSMutableArray array];
    for (QLRApp *entry in entries) {
        if (![selection containsObject:entry.bundleID] || entry.bundleID.length == 0) {
            [rest addObject:entry];
        }
    }
    return rest;
}

/// A name match, ignoring case and accents, on the app's name and on the bundle
/// id — a reader looking for "Safari" should find it, and so should one typing
/// the id they saw in a log.
- (BOOL)entry:(QLRApp *)entry matchesQuery:(NSString *)query {
    if (query.length == 0) {
        return YES;
    }
    NSMutableArray<NSString *> *fields = [NSMutableArray arrayWithObjects:entry.name ?: @"", entry.bundleID ?: @"", nil];
    if (entry.urlString.length > 0) {
        [fields addObject:entry.urlString];
    }
    for (NSString *field in fields) {
        NSRange found = [field rangeOfString:query
                                     options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch];
        if (found.location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

- (PSSpecifier *)groupNamed:(NSString *)name note:(NSString *)note {
    PSSpecifier *group = [PSSpecifier groupSpecifierWithName:name];
    if (note.length > 0) {
        [group setProperty:note forKey:@"footerText"];
    }
    return group;
}

/// One tick row: the stored value is the bundle id, or the action's id for one
/// of the system functions.
- (PSSpecifier *)pickerRowForEntry:(QLRApp *)app {
    PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:app.name
                                                      target:self
                                                         set:@selector(setApp:forSpecifier:)
                                                         get:@selector(appSelected:)
                                                      detail:nil
                                                        cell:PSSwitchCell
                                                        edit:nil];
    [row setProperty:app.bundleID forKey:@"qlrBundleID"];
    return row;
}

#pragma mark - Values

/// The page's switch rows are drawn by the pane itself, and their value is the
/// number of times this row's entry is in the selection: a tick is stored, the
/// rows are rebuilt, and the ticked app moves into the group at the top.
- (BOOL)valueForSwitchRow:(PSSpecifier *)specifier {
    NSString *bundleID = [specifier propertyForKey:@"qlrBundleID"];
    return [[self currentSelection] containsObject:bundleID];
}

- (void)setValue:(BOOL)value forSwitchRow:(PSSpecifier *)specifier {
    [self setApp:@(value) forSpecifier:specifier];
}

- (id)appSelected:(PSSpecifier *)specifier {
    NSString *bundleID = [specifier propertyForKey:@"qlrBundleID"];
    return @([[self currentSelection] containsObject:bundleID]);
}

- (void)setApp:(id)value forSpecifier:(PSSpecifier *)specifier {
    NSString *bundleID = [specifier propertyForKey:@"qlrBundleID"];
    if (bundleID.length == 0) {
        return;
    }
    NSMutableArray<NSString *> *selection = [[self currentSelection] mutableCopy];
    if ([value boolValue]) {
        if (!self.allowsMultipleSelection) {
            [selection removeAllObjects];
        }
        if (![selection containsObject:bundleID]) {
            // The disc lays out 68 items at most: once the list is full, the
            // oldest tick makes room for the new one rather than the tap doing
            // nothing.
            while (self.allowsMultipleSelection && (NSInteger)selection.count >= QLRMenuMaxItems) {
                [selection removeObjectAtIndex:0];
            }
            [selection addObject:bundleID];
        }
    } else {
        [selection removeObject:bundleID];
    }
    [self storeSelection:selection];
    // The page is redrawn from the stored selection, which is what moves a
    // freshly ticked app into the 已选择 group at the top.
    NSString *first = selection.firstObject;
    self.selectionCache = self.allowsMultipleSelection
                              ? [selection copy]
                              : (first.length > 0 ? @[first] : @[]);
    _specifiers = [self buildRows];
    [self reloadSpecifiers];
}

- (void)storeSelection:(NSArray<NSString *> *)selection {
    if (self.allowsMultipleSelection) {
        QLRDomainSetValue(self.selectionKey, selection);
        return;
    }
    NSString *first = selection.firstObject;
    QLRDomainSetValue(self.selectionKey, first.length > 0 ? first : nil);
}

@end

@implementation QLRItemsPickerController

- (BOOL)allowsMultipleSelection {
    return YES;
}

- (NSString *)selectionKey {
    return @"items";
}

@end

@implementation QLRCenterPickerController

- (BOOL)allowsMultipleSelection {
    return NO;
}

- (NSString *)selectionKey {
    return @"centerBundleID";
}

@end

#pragma mark - Panels

/// A panel's page: the ring's own list, stored under `panel1Items` … `panel3Items`
/// so each panel keeps its own items and order.
@interface QLRPanelPickerController : QLRItemsPickerController
/// 1, 2 or 3: the panel this page ticks.
- (NSInteger)panelNumber;
@end

@implementation QLRPanelPickerController

- (NSInteger)panelNumber {
    return 0;
}

- (BOOL)listsPanels {
    return NO;
}

- (NSString *)selectionKey {
    return [NSString stringWithFormat:@"panel%ldItems", (long)self.panelNumber];
}

- (NSString *)pageTitle {
    return [NSString stringWithFormat:@"面板 %ld", (long)self.panelNumber];
}

- (NSArray<NSString *> *)storedSelectionFromSettings:(QLRSettings *)settings {
    return [settings panelItemBundleIDsAtIndex:self.panelNumber];
}

@end

@implementation QLRPanel1PickerController

- (NSInteger)panelNumber {
    return 1;
}

@end

@implementation QLRPanel2PickerController

- (NSInteger)panelNumber {
    return 2;
}

@end

@implementation QLRPanel3PickerController

- (NSInteger)panelNumber {
    return 3;
}

@end
