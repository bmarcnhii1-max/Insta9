#import "IGUserListViewController.h"
#import "IGAPIClient.h"
#import "IGErrorText.h"
#import "IGImageLoader.h"
#import "IGProfileViewController.h"
#import "IGSession.h"
#import "IGTheme.h"

@interface IGUserListViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, copy) NSString *userId;
@property (nonatomic, assign) BOOL followingList;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSMutableArray *users;
@property (nonatomic, strong) NSMutableArray *loadedUsers;
@property (nonatomic) BOOL mutualOnly;
@property (nonatomic, strong) UIButton *moreButton;
@property (nonatomic, copy) NSString *nextMaxId;
@property (nonatomic, assign) BOOL loading;
@end

@implementation IGUserListViewController

- (instancetype)initWithUserId:(NSString *)userId followingList:(BOOL)followingList {
    self = [super init];
    if (self) {
        if ([self respondsToSelector:@selector(setHidesBottomBarWhenPushed:)]) self.hidesBottomBarWhenPushed = YES;
        _userId = [userId copy];
        _followingList = followingList;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.followingList ? @"Подписки" : @"Подписчики";
    self.navigationItem.titleView = [IGTheme titleViewWithText:self.title];
    self.view.backgroundColor = [IGTheme backgroundColor];
    self.users = [NSMutableArray array];
    self.loadedUsers = [NSMutableArray array];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [IGTheme backgroundColor];
    self.tableView.separatorColor = [IGTheme borderColor];
    [self.view addSubview:self.tableView];
    if (!self.followingList && [self.userId isEqualToString:[IGSession sharedSession].dsUserId]) {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Взаимные" style:UIBarButtonItemStylePlain target:self action:@selector(toggleMutual)];
        self.moreButton = [UIButton buttonWithType:UIButtonTypeCustom];
        self.moreButton.frame = CGRectMake(0, 0, self.view.bounds.size.width, 48);
        [self.moreButton setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
        [self.moreButton setTitle:@"Проверить ещё" forState:UIControlStateNormal];
        [self.moreButton addTarget:self action:@selector(loadMore) forControlEvents:UIControlEventTouchUpInside];
    }

    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(reloadFresh) forControlEvents:UIControlEventValueChanged];
    [self.tableView addSubview:self.refreshControl];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, MAX(10, self.view.bounds.size.width - 40), 60)];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.textColor = [IGTheme textSecondaryColor];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.font = [IGTheme bodyFont];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.statusLabel.text = @"Загружаю…";
    [self.view addSubview:self.statusLabel];

    [self reloadFresh];
}

- (void)reloadFresh {
    [self loadWithMaxId:@"" keepExisting:NO];
}

- (void)toggleMutual {
    self.mutualOnly = !self.mutualOnly;
    self.navigationItem.rightBarButtonItem.title = self.mutualOnly ? @"Все" : @"Взаимные";
    self.navigationItem.titleView = [IGTheme titleViewWithText:self.mutualOnly ? @"Взаимные" : @"Подписчики"];
    [self applyFilter];
}

- (void)loadMore {
    if (!self.loading && self.nextMaxId.length) [self loadWithMaxId:self.nextMaxId keepExisting:YES];
}

- (void)applyFilter {
    [self.users removeAllObjects];
    BOOL incomplete = NO;
    for (IGUser *user in self.loadedUsers) {
        if (!user.followingKnown) incomplete = YES;
        if (!self.mutualOnly || user.following) [self.users addObject:user];
    }
    self.tableView.tableFooterView = self.mutualOnly && self.nextMaxId.length ? self.moreButton : nil;
    self.statusLabel.hidden = self.users.count > 0;
    self.statusLabel.text = self.mutualOnly ? (incomplete ? @"Не все подписки удалось проверить" : @"Среди загруженных нет взаимных подписок") :
        (self.followingList ? @"Подписок пока нет" : @"Подписчиков пока нет");
    [self.tableView reloadData];
}

- (void)loadWithMaxId:(NSString *)maxId keepExisting:(BOOL)keepExisting {
    if (self.loading) { [self.refreshControl endRefreshing]; return; }
    self.loading = YES;
    __weak typeof(self) weakSelf = self;
    void (^handler)(NSArray *, NSString *, NSError *) = ^(NSArray *users, NSString *nextMaxId, NSError *error) {
        weakSelf.loading = NO;
        [weakSelf.refreshControl endRefreshing];
        if (error) {
            weakSelf.statusLabel.text = IGLocalizedErrorText(error);
            weakSelf.statusLabel.hidden = [weakSelf.users count] > 0;
            return;
        }
        if (!keepExisting) [weakSelf.loadedUsers removeAllObjects];
        NSMutableSet *seen = [NSMutableSet set];
        for (IGUser *existing in weakSelf.loadedUsers) [seen addObject:existing.pk ?: @""];
        for (IGUser *candidate in users ?: @[]) {
            if (!candidate.pk.length || [seen containsObject:candidate.pk]) continue;
            [seen addObject:candidate.pk];
            [weakSelf.loadedUsers addObject:candidate];
        }
        weakSelf.nextMaxId = [nextMaxId isEqualToString:maxId] ? @"" : nextMaxId;
        [weakSelf applyFilter];
    };
    if (self.followingList) {
        [[IGAPIClient sharedClient] fetchFollowingForUserId:self.userId maxId:maxId completion:handler];
    } else {
        [[IGAPIClient sharedClient] fetchFollowersForUserId:self.userId maxId:maxId completion:handler];
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.users count];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 60;
}

- (void)updateFollowButton:(UIButton *)button user:(IGUser *)user following:(BOOL)following {
    user.following = following;
    [button setTitle:(following ? @"Вы подписаны" : @"Подписаться") forState:UIControlStateNormal];
    [button setTitleColor:(following ? [IGTheme textPrimaryColor] : [UIColor whiteColor]) forState:UIControlStateNormal];
    button.backgroundColor = following ? [IGTheme surfaceColor] : [IGTheme accentColor];
    button.layer.borderColor = [IGTheme borderColor].CGColor;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseId = @"IGUserListCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseId];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = [IGTheme surfaceColor];
        cell.contentView.backgroundColor = [IGTheme surfaceColor];

        UIView *ring = [IGTheme avatarRingViewWithSize:44];
        ring.tag = 501;
        ring.frame = CGRectMake(12, 8, 44, 44);
        [cell.contentView addSubview:ring];

        UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(2, 2, 40, 40)];
        avatar.tag = 502;
        [IGTheme configureAvatarImageView:avatar];
        [ring addSubview:avatar];

        UILabel *nameLabel = [[UILabel alloc] init];
        nameLabel.tag = 503;
        nameLabel.font = [UIFont boldSystemFontOfSize:15];
        nameLabel.textColor = [IGTheme textPrimaryColor];
        nameLabel.backgroundColor = [UIColor clearColor];
        [cell.contentView addSubview:nameLabel];

        UILabel *detailLabel = [[UILabel alloc] init];
        detailLabel.tag = 504;
        detailLabel.font = [UIFont systemFontOfSize:13];
        detailLabel.textColor = [IGTheme textSecondaryColor];
        detailLabel.backgroundColor = [UIColor clearColor];
        [cell.contentView addSubview:detailLabel];

        UIButton *followButton = [UIButton buttonWithType:UIButtonTypeCustom];
        followButton.tag = 505;
        followButton.titleLabel.font = [UIFont boldSystemFontOfSize:13];
        followButton.layer.cornerRadius = 6;
        followButton.clipsToBounds = YES;
        followButton.layer.borderWidth = 1;
        followButton.layer.borderColor = [IGTheme borderColor].CGColor;
        [followButton addTarget:self action:@selector(followButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:followButton];
    }
    cell.backgroundColor = [IGTheme surfaceColor];
    cell.contentView.backgroundColor = [IGTheme surfaceColor];
    IGUser *user = self.users[indexPath.row];
    CGFloat width = tableView.bounds.size.width;
    BOOL isSelf = [user.pk isEqualToString:[IGSession sharedSession].dsUserId];

    UIView *ring = [cell.contentView viewWithTag:501];
    ring.userInteractionEnabled = YES;
    ring.accessibilityIdentifier = user.pk;
    if ([ring.gestureRecognizers count] == 0) {
        [ring addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(profileTapped:)]];
    }
    UIImageView *avatar = (UIImageView *)[cell.contentView viewWithTag:502];
    avatar.image = nil;
    avatar.accessibilityIdentifier = user.pk;
    if ([user.profilePicURL length] > 0) {
        __weak UIImageView *weakAvatar = avatar;
        NSString *ownerPk = user.pk;
        [[IGImageLoader sharedLoader] loadImageForURL:user.profilePicURL maxPixel:128 completion:^(UIImage *image) {
            if ([weakAvatar.accessibilityIdentifier isEqualToString:ownerPk]) weakAvatar.image = image;
        }];
    }

    UIButton *followButton = (UIButton *)[cell.contentView viewWithTag:505];
    followButton.frame = CGRectMake(width - 112, 15, 100, 30);
    followButton.accessibilityIdentifier = user.pk;
    followButton.hidden = isSelf;
    CGFloat labelsWidth = MAX(10, width - 64 - (isSelf ? 0 : 120));
    UILabel *nameLabel = (UILabel *)[cell.contentView viewWithTag:503];
    nameLabel.frame = CGRectMake(64, 10, labelsWidth, 20);
    nameLabel.text = user.username;
    nameLabel.textColor = [IGTheme textPrimaryColor];
    UILabel *detailLabel = (UILabel *)[cell.contentView viewWithTag:504];
    detailLabel.frame = CGRectMake(64, 32, labelsWidth, 18);
    detailLabel.text = user.fullName;
    detailLabel.textColor = [IGTheme textSecondaryColor];

    followButton.hidden = isSelf || !user.followingKnown;
    followButton.enabled = YES;
    [self updateFollowButton:followButton user:user following:user.following];
    return cell;
}

- (void)profileTapped:(UITapGestureRecognizer *)gesture {
    NSString *userId = gesture.view.accessibilityIdentifier;
    if ([userId length] == 0) return;
    IGProfileViewController *profile = [[IGProfileViewController alloc] initWithUserId:userId username:nil];
    [self.navigationController pushViewController:profile animated:YES];
}

- (void)followButtonTapped:(UIButton *)button {
    NSString *pk = button.accessibilityIdentifier;
    IGUser *target = nil;
    for (IGUser *candidate in self.users) {
        if ([candidate.pk isEqualToString:pk]) { target = candidate; break; }
    }
    if (!target || !button.enabled) return;
    BOOL newValue = !target.following;
    button.enabled = NO;
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] setFollowing:newValue userId:pk completion:^(NSError *error) {
        BOOL sameUser = [button.accessibilityIdentifier isEqualToString:pk];
        if (sameUser) button.enabled = YES;
        if (error) return;
        target.following = newValue;
        if (weakSelf.mutualOnly) [weakSelf applyFilter];
        else if (sameUser) [weakSelf updateFollowButton:button user:target following:newValue];
    }];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    IGUser *user = self.users[indexPath.row];
    IGProfileViewController *profile = [[IGProfileViewController alloc] initWithUserId:user.pk username:user.username];
    [self.navigationController pushViewController:profile animated:YES];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    CGFloat remaining = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.size.height;
    if ((scrollView.dragging || scrollView.decelerating) && remaining < 500 && [self.nextMaxId length] > 0 && !self.loading) {
        [self loadWithMaxId:self.nextMaxId keepExisting:YES];
    }
}

@end
