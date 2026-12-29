#import "IGSearchViewController.h"
#import "IGAPIClient.h"
#import "IGErrorText.h"
#import "IGImageLoader.h"
#import "IGModels.h"
#import "IGProfileViewController.h"
#import "IGHashtagViewController.h"
#import "IGTheme.h"
#import "IGSession.h"

@interface IGSearchViewController () <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate>
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSArray *results;
@property (nonatomic) NSUInteger searchGeneration;
@property (nonatomic, strong) UISegmentedControl *modeSegment;
@end

@implementation IGSearchViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Поиск";
    self.view.backgroundColor = [IGTheme backgroundColor];
    self.results = @[];

    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    self.searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.searchBar.placeholder = @"Логин или имя";
    self.searchBar.delegate = self;
    self.searchBar.tintColor = [IGTheme textSecondaryColor];
    if ([self.searchBar respondsToSelector:@selector(setBarTintColor:)]) self.searchBar.barTintColor = [IGTheme backgroundColor];
    for (UIView *subview in self.searchBar.subviews) {
        if ([subview isKindOfClass:[UITextField class]]) {
            UITextField *field = (UITextField *)subview;
            field.backgroundColor = [IGTheme surfaceColor];
            field.textColor = [IGTheme textPrimaryColor];
            [IGTheme configureTextField:field];
        }
    }
    [IGTheme applyThemeToViewHierarchy:self.searchBar]; // nested search field (direct subviews loop misses it on iOS 9)
    [self.view addSubview:self.searchBar];

    self.modeSegment = [[UISegmentedControl alloc] initWithItems:@[@"Люди", @"Хэштеги"]];
    self.modeSegment.frame = CGRectMake(12, 50, MAX(10, self.view.bounds.size.width - 24), 32);
    self.modeSegment.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.modeSegment.tintColor = [IGTheme accentColor];
    self.modeSegment.selectedSegmentIndex = 0;
    [self.modeSegment addTarget:self action:@selector(modeChanged) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:self.modeSegment];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, 88, self.view.bounds.size.width, self.view.bounds.size.height - 88)
                                                  style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [IGTheme backgroundColor];
    self.tableView.separatorColor = [IGTheme borderColor];
    [self.view addSubview:self.tableView];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, MAX(10, self.view.bounds.size.width - 40), 60)];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.textColor = [IGTheme textSecondaryColor];
    self.statusLabel.font = [IGTheme bodyFont];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.statusLabel.text = @"Введи логин и нажми «Найти»";
    [self.view addSubview:self.statusLabel];
    [self showRecent];
}

- (NSString *)recentKey {
    NSString *uid = [IGSession sharedSession].dsUserId;
    return uid.length ? [@"IGRecentProfiles." stringByAppendingString:uid] : nil;
}

- (void)clearRecent {
    if (self.recentKey) [[NSUserDefaults standardUserDefaults] removeObjectForKey:self.recentKey];
    [self resetResults];
}

- (void)showRecent {
    if (!self.recentKey || self.modeSegment.selectedSegmentIndex != 0) return;
    NSString *query = [self.searchBar.text.lowercaseString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([query hasPrefix:@"@"]) query = [query substringFromIndex:1];
    NSMutableArray *matches = [NSMutableArray array];
    for (NSDictionary *row in [[NSUserDefaults standardUserDefaults] arrayForKey:self.recentKey]) {
        IGUser *user = [IGUser userFromJSON:row];
        if (!query.length || [user.username.lowercaseString rangeOfString:query].location != NSNotFound ||
            [user.fullName.lowercaseString rangeOfString:query].location != NSNotFound) [matches addObject:user];
    }
    if (!matches.count) return;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Очистить" style:UIBarButtonItemStylePlain target:self action:@selector(clearRecent)];
    self.results = matches;
    self.statusLabel.hidden = YES;
    [self.tableView reloadData];
}

- (void)remember:(IGUser *)user {
    NSString *key = self.recentKey;
    if (!key || !user.username.length) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableArray *rows = [NSMutableArray arrayWithObject:@{@"pk":user.pk ?: @"", @"username":user.username, @"full_name":user.fullName ?: @""}];
    for (NSDictionary *row in [defaults arrayForKey:key]) {
        if (rows.count >= 20) break;
        if (![row[@"username"] isEqual:user.username] && (!user.pk.length || ![row[@"pk"] isEqual:user.pk])) [rows addObject:row];
    }
    [defaults setObject:rows forKey:key];
}

- (void)resetResults {
    self.navigationItem.rightBarButtonItem = nil;
    self.searchGeneration++;
    BOOL hashtags = self.modeSegment.selectedSegmentIndex == 1;
    self.results = @[];
    [self.tableView reloadData];
    self.statusLabel.hidden = NO;
    self.statusLabel.text = hashtags ? @"Введи хэштег и нажми Найти" : @"Введи логин и нажми Найти";
}

- (void)modeChanged {
    self.searchBar.placeholder = self.modeSegment.selectedSegmentIndex == 1 ? @"Хэштег без #" : @"Логин или имя";
    [self resetResults];
    [self showRecent];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [self resetResults];
    [self showRecent];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [self resetResults];
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *query = [searchBar.text stringByTrimmingCharactersInSet:spaces];
    BOOL hashtags = self.modeSegment.selectedSegmentIndex == 1;
    BOOL exact = !hashtags && [query hasPrefix:@"@"];
    if (exact) query = [[query substringFromIndex:1] stringByTrimmingCharactersInSet:spaces];
    if (!query.length) return;
    [searchBar resignFirstResponder];
    if (hashtags) {
        IGHashtagViewController *tagVC = [[IGHashtagViewController alloc] initWithTag:query];
        [self.navigationController pushViewController:tagVC animated:YES];
        return;
    }
    self.statusLabel.text = @"Ищу…";
    NSUInteger generation = self.searchGeneration;
    void (^finish)(NSArray *, NSError *) = ^(NSArray *users, NSError *error) {
        if (generation != self.searchGeneration) return;
        if (error) {
            self.statusLabel.text = IGLocalizedErrorText(error);
            return;
        }
        NSMutableArray *results = [NSMutableArray array];
        for (IGUser *user in users) {
            if (!user.username.length) continue;
            if (exact && ![user.username.lowercaseString isEqualToString:query.lowercaseString]) continue;
            [results addObject:user];
        }
        self.results = results;
        self.statusLabel.hidden = results.count > 0;
        if (!results.count) self.statusLabel.text = @"Никого не нашлось";
        [self.tableView reloadData];
    };
    IGAPIClient *client = [IGAPIClient sharedClient];
    if (exact) {
        [client fetchUserByUsername:query completion:^(IGUser *user, NSError *error) {
            finish(user ? @[user] : @[], error);
        }];
    } else {
        [client searchUsersForQuery:query completion:finish];
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.results count];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 56;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseId = @"IGSearchCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseId];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.backgroundColor = [IGTheme surfaceColor];

        UIView *ring = [IGTheme avatarRingViewWithSize:48];
        ring.tag = 201;
        ring.frame = CGRectMake(12, 4, 48, 48);
        [cell.contentView addSubview:ring];

        UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(2, 2, 44, 44)];
        avatar.tag = 202;
        [IGTheme configureAvatarImageView:avatar];
        [ring addSubview:avatar];

        UILabel *nameLabel = [[UILabel alloc] init];
        nameLabel.tag = 203;
        nameLabel.font = [UIFont boldSystemFontOfSize:15];
        nameLabel.textColor = [IGTheme textPrimaryColor];
        nameLabel.backgroundColor = [UIColor clearColor];
        [cell.contentView addSubview:nameLabel];

        UILabel *detailLabel = [[UILabel alloc] init];
        detailLabel.tag = 204;
        detailLabel.font = [IGTheme secondaryFont];
        detailLabel.textColor = [IGTheme textSecondaryColor];
        detailLabel.backgroundColor = [UIColor clearColor];
        [cell.contentView addSubview:detailLabel];
    }
    IGUser *user = self.results[indexPath.row];
    CGFloat width = tableView.bounds.size.width;
    UIImageView *avatar = (UIImageView *)[cell.contentView viewWithTag:202];
    UILabel *nameLabel = (UILabel *)[cell.contentView viewWithTag:203];
    UILabel *detailLabel = (UILabel *)[cell.contentView viewWithTag:204];
    nameLabel.frame = CGRectMake(72, 10, width - 96, 20);
    detailLabel.frame = CGRectMake(72, 32, width - 96, 16);
    nameLabel.text = user.username;
    nameLabel.textColor = [IGTheme textPrimaryColor];
    detailLabel.text = user.fullName;
    detailLabel.textColor = [IGTheme textSecondaryColor];
    avatar.image = nil;
    avatar.accessibilityIdentifier = user.username;
    if ([user.profilePicURL length] > 0) {
        __weak UIImageView *weakAvatar = avatar;
        [[IGImageLoader sharedLoader] loadImageForURL:user.profilePicURL maxPixel:160 completion:^(UIImage *image) {
            if ([weakAvatar.accessibilityIdentifier isEqualToString:user.username]) weakAvatar.image = image;
        }];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if ((NSUInteger)indexPath.row >= self.results.count) return;
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.searchBar resignFirstResponder];
    IGUser *user = self.results[indexPath.row];
    // Passing nil lets the profile resolve a username-only result.
    [self remember:user];
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
    NSString *userId = user.pk;
    if (!userId.length || [userId hasPrefix:@"0"] ||
        [userId rangeOfCharacterFromSet:invalid].location != NSNotFound) userId = nil;
    IGProfileViewController *profile = [[IGProfileViewController alloc] initWithUserId:userId username:user.username];
    [self.navigationController pushViewController:profile animated:YES];
}

@end
