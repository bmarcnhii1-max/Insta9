#import "IGCloseFriendsViewController.h"
#import "IGCloseFriendsAPI.h"
#import "IGSession.h"

@interface IGCloseFriendsViewController () <UISearchBarDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) UISearchBar *search;
@property (nonatomic, strong) NSMutableArray *users;
@property (nonatomic, strong) NSMutableDictionary *flags;
@property (nonatomic, copy) NSString *owner;
@property (nonatomic, copy) NSString *query;
@property (nonatomic, copy) NSString *token;
@property (nonatomic, copy) NSString *cursor;
@property (nonatomic, strong) IGUser *pending;
@property (nonatomic, strong) UIAlertView *confirmation;
@property (nonatomic) NSUInteger generation;
@property (nonatomic) BOOL loading;
@property (nonatomic) BOOL saving;
@end

@implementation IGCloseFriendsViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Близкие друзья";
    self.owner = [IGSession sharedSession].dsUserId;
    self.users = [NSMutableArray array];
    self.flags = [NSMutableDictionary dictionary];
    self.search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 44)];
    self.search.placeholder = @"Поиск пользователей";
    self.search.delegate = self;
    self.tableView.tableHeaderView = self.search;
    self.tableView.rowHeight = 54;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshList)];
    [self refreshList];
}

- (void)dealloc {
    _confirmation.delegate = nil;
    _search.delegate = nil;
}

- (void)updateFooter {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(0, 0, self.tableView.bounds.size.width, 52);
    NSString *text = self.query.length ? @"Ничего не найдено" : @"Список пуст";
    if (self.users.count) text = @"";
    if (self.cursor.length) text = @"Загрузить ещё";
    if (self.loading) text = @"Загрузка…";
    if (self.saving) text = @"Сохранение…";
    button.enabled = self.cursor.length && !self.loading && !self.saving;
    [button setTitle:text forState:UIControlStateNormal];
    [button setTitleColor:button.enabled ? [UIColor blueColor] : [UIColor grayColor] forState:UIControlStateNormal];
    [button addTarget:self action:@selector(loadPage) forControlEvents:UIControlEventTouchUpInside];
    self.tableView.tableFooterView = button;
    self.navigationItem.rightBarButtonItem.enabled = !self.loading && !self.saving;
    self.search.userInteractionEnabled = !self.saving;
    [self.tableView reloadData];
}

- (void)showError:(NSError *)error {
    if (!self.view.window) return;
    [[[UIAlertView alloc] initWithTitle:@"Близкие друзья" message:error.localizedDescription
                              delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
}

- (void)refreshList {
    if (self.saving) return;
    self.generation++;
    self.loading = NO;
    self.cursor = nil;
    self.token = [[[NSUUID UUID] UUIDString] lowercaseString];
    [self.users removeAllObjects];
    [self.flags removeAllObjects];
    [self loadPage];
}

- (void)loadPage {
    if (self.loading || self.saving || ![self.owner isEqual:[IGSession sharedSession].dsUserId]) return;
    self.loading = YES;
    [self updateFooter];
    NSUInteger generation = self.generation;
    NSString *cursor = self.cursor;
    IGAPIClient *client = [IGAPIClient sharedClient];
    void (^finish)(NSArray *, NSDictionary *, NSString *, NSError *) =
    ^(NSArray *users, NSDictionary *flags, NSString *next, NSError *error) {
        if (generation != self.generation) return;
        self.loading = NO;
        if (!error) {
            self.cursor = [next isEqualToString:cursor] ? nil : next;
            for (IGUser *user in users) {
                if (self.flags[user.pk]) continue;
                [self.users addObject:user];
                self.flags[user.pk] = flags ? (flags[user.pk] ?: [NSNull null]) : @YES;
            }
        }
        [self updateFooter];
        if (error) {
            if (!self.users.count && !self.cursor.length) self.tableView.tableFooterView = nil;
            [self showError:error];
        }
    };
    if (!self.query.length) {
        [client fetchCloseFriendsWithToken:self.token maxId:cursor completion:^(NSArray *users, NSString *next, NSError *error) {
            finish(users, nil, next, error);
        }];
        return;
    }
    [client searchUsersForQuery:self.query completion:^(NSArray *results, NSError *error) {
        if (generation != self.generation) return;
        if (error) { finish(nil, nil, nil, error); return; }
        NSMutableArray *users = [NSMutableArray array];
        NSMutableArray *ids = [NSMutableArray array];
        for (IGUser *user in results) {
            if (!user.pk.length || !user.username.length || [user.pk isEqual:self.owner]) continue;
            [users addObject:user];
            [ids addObject:user.pk];
        }
        [client closeFriendFlagsForIds:ids completion:^(NSDictionary *flags, NSError *lookupError) {
            finish(users, flags, nil, lookupError);
        }];
    }];
}

- (void)searchBarTextDidBeginEditing:(UISearchBar *)searchBar {
    searchBar.showsCancelButton = YES;
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
    self.query = [searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    searchBar.showsCancelButton = NO;
    [self refreshList];
}

- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar {
    searchBar.text = @"";
    [self searchBarSearchButtonClicked:searchBar];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text {
    if (!text.length && self.query.length) {
        self.query = nil;
        [self refreshList];
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.users.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CloseFriend"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"CloseFriend"];
    IGUser *user = self.users[path.row];
    id flag = self.flags[user.pk];
    cell.textLabel.text = user.username;
    cell.detailTextLabel.text = user.fullName;
    UILabel *action = [[UILabel alloc] initWithFrame:CGRectZero];
    action.font = [UIFont boldSystemFontOfSize:14];
    BOOL known = [flag isKindOfClass:[NSNumber class]];
    action.text = known ? ([flag boolValue] ? @"Удалить" : @"Добавить") : @"Нет данных";
    action.textColor = !known ? [UIColor grayColor] : ([flag boolValue] ? [UIColor redColor] : [UIColor blueColor]);
    [action sizeToFit];
    cell.accessoryView = action;
    cell.selectionStyle = known ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if (self.loading || self.saving || self.pending) return;
    if (self.search.isFirstResponder) {
        [self searchBarSearchButtonClicked:self.search];
        return;
    }
    IGUser *user = self.users[path.row];
    id flag = self.flags[user.pk];
    if (![flag isKindOfClass:[NSNumber class]]) return;
    [self.search resignFirstResponder];
    self.pending = user;
    NSString *format = [flag boolValue] ? @"Удалить @%@ из близких друзей?" : @"Добавить @%@ в близкие друзья?";
    self.confirmation = [[UIAlertView alloc] initWithTitle:self.title message:[NSString stringWithFormat:format, user.username]
        delegate:self cancelButtonTitle:@"Отмена" otherButtonTitles:([flag boolValue] ? @"Удалить" : @"Добавить"), nil];
    [self.confirmation show];
}

- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)index {
    IGUser *user = self.pending;
    self.pending = nil;
    self.confirmation = nil;
    if (index == alert.cancelButtonIndex || index != alert.firstOtherButtonIndex ||
        !user || ![self.owner isEqual:[IGSession sharedSession].dsUserId]) return;
    BOOL add = ![self.flags[user.pk] boolValue];
    self.saving = YES;
    [self updateFooter];
    [[IGAPIClient sharedClient] setCloseFriend:add userId:user.pk completion:^(NSError *error) {
        self.saving = NO;
        if (!error && !self.query.length) {
            [self refreshList];
            return;
        }
        if (!error) self.flags[user.pk] = @(add);
        [self updateFooter];
        if (error) [self showError:error];
    }];
}
@end
