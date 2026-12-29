#import "IGNotificationsViewController.h"
#import "IGAPIClient.h"
#import "IGErrorText.h"
#import "IGImageLoader.h"
#import "IGMediaDetailViewController.h"
#import "IGProfileViewController.h"
#import "IGTheme.h"

@interface IGNotificationsViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSMutableArray *items;
@property (nonatomic, copy) NSString *nextMaxId;
@property (nonatomic, assign) BOOL loading;
@end

@implementation IGNotificationsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Активность";
    self.navigationItem.titleView = [IGTheme titleViewWithText:@"Активность"];
    self.view.backgroundColor = [IGTheme backgroundColor];
    self.items = [NSMutableArray array];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [IGTheme backgroundColor];
    self.tableView.separatorColor = [IGTheme borderColor];
    [self.view addSubview:self.tableView];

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
    self.statusLabel.text = @"Загружаю активность…";
    [self.view addSubview:self.statusLabel];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.tabBarItem.badgeValue = nil;
    if ([self.items count] == 0 && !self.loading) [self reloadFresh];
}

- (void)reloadFresh {
    [self loadWithMaxId:@"" keepExisting:NO];
}

- (void)loadWithMaxId:(NSString *)maxId keepExisting:(BOOL)keepExisting {
    if (self.loading) { [self.refreshControl endRefreshing]; return; }
    self.loading = YES;
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] fetchNotificationsWithMaxId:maxId
                                                  completion:^(NSArray *items, NSString *nextMaxId, NSError *error) {
        weakSelf.loading = NO;
        [weakSelf.refreshControl endRefreshing];
        if (error) {
            weakSelf.statusLabel.text = IGLocalizedErrorText(error);
            weakSelf.statusLabel.hidden = [weakSelf.items count] > 0;
            return;
        }
        if (!keepExisting) [weakSelf.items removeAllObjects];
        [weakSelf.items addObjectsFromArray:items ?: @[]];
        weakSelf.nextMaxId = [nextMaxId isEqualToString:weakSelf.nextMaxId] ? @"" : nextMaxId;
        weakSelf.statusLabel.hidden = [weakSelf.items count] > 0;
        if ([weakSelf.items count] == 0) weakSelf.statusLabel.text = @"Пока нет активности";
        [weakSelf.tableView reloadData];
    }];
}

static NSString *IGNotifTimeAgo(long long createdAt) {
    if (createdAt <= 0) return @"";
    NSTimeInterval seconds = [[NSDate date] timeIntervalSince1970] - (NSTimeInterval)createdAt;
    if (seconds < 60) return @"только что";
    if (seconds < 3600) return [NSString stringWithFormat:@"%ld мин", (long)(seconds / 60)];
    if (seconds < 86400) return [NSString stringWithFormat:@"%ld ч", (long)(seconds / 3600)];
    return [NSString stringWithFormat:@"%ld д", (long)(seconds / 86400)];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.items count];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 68;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseId = @"IGNotifCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseId];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = [IGTheme surfaceColor];
        cell.contentView.backgroundColor = [IGTheme surfaceColor];

        UIView *ring = [IGTheme avatarRingViewWithSize:44];
        ring.tag = 401;
        ring.frame = CGRectMake(12, 12, 44, 44);
        ring.userInteractionEnabled = YES;
        [ring addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(profileTapped:)]];
        [cell.contentView addSubview:ring];

        UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(2, 2, 40, 40)];
        avatar.tag = 402;
        [IGTheme configureAvatarImageView:avatar];
        [ring addSubview:avatar];

        UILabel *textLabel = [[UILabel alloc] init];
        textLabel.tag = 403;
        textLabel.font = [UIFont systemFontOfSize:14];
        textLabel.textColor = [IGTheme textPrimaryColor];
        textLabel.backgroundColor = [UIColor clearColor];
        textLabel.numberOfLines = 2;
        [cell.contentView addSubview:textLabel];

        UIImageView *thumb = [[UIImageView alloc] init];
        thumb.tag = 404;
        thumb.contentMode = UIViewContentModeScaleAspectFill;
        thumb.clipsToBounds = YES;
        thumb.layer.cornerRadius = 4;
        [cell.contentView addSubview:thumb];
    }
    cell.backgroundColor = [IGTheme surfaceColor];
    cell.contentView.backgroundColor = [IGTheme surfaceColor];
    IGNotificationItem *item = self.items[indexPath.row];
    CGFloat width = tableView.bounds.size.width;

    UIView *ring = [cell.contentView viewWithTag:401];
    ring.accessibilityIdentifier = item.userPk;
    UIImageView *avatar = (UIImageView *)[cell.contentView viewWithTag:402];
    avatar.image = nil;
    avatar.accessibilityIdentifier = item.userPk;
    NSString *avatarPk = item.userPk;
    if ([item.profilePicURL length] > 0) {
        __weak UIImageView *weakAvatar = avatar;
        [[IGImageLoader sharedLoader] loadImageForURL:item.profilePicURL maxPixel:128 completion:^(UIImage *image) {
            if ([weakAvatar.accessibilityIdentifier isEqualToString:avatarPk]) weakAvatar.image = image;
        }];
    }

    UILabel *textLabel = (UILabel *)[cell.contentView viewWithTag:403];
    BOOL hasThumb = [item.mediaImageURL length] > 0;
    CGFloat textWidth = MAX(10, width - 68 - (hasThumb ? 56 : 8));
    textLabel.frame = CGRectMake(64, 10, textWidth, 36);
    NSString *ago = IGNotifTimeAgo(item.timestamp);
    NSString *full = item.text.length ? item.text : @"Описание события недоступно";
    NSMutableAttributedString *attributed = [[NSMutableAttributedString alloc] init];
    if (item.username.length && ![full hasPrefix:item.username] && ![full hasPrefix:[@"@" stringByAppendingString:item.username]]) {
        [attributed appendAttributedString:[[NSAttributedString alloc] initWithString:item.username attributes:@{
            NSFontAttributeName: [UIFont boldSystemFontOfSize:14],
            NSForegroundColorAttributeName: [IGTheme textPrimaryColor],
        }]];
        [attributed appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:14],
            NSForegroundColorAttributeName: [IGTheme textPrimaryColor],
        }]];
    }
    [attributed appendAttributedString:[[NSAttributedString alloc] initWithString:full attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:14],
        NSForegroundColorAttributeName: [IGTheme textPrimaryColor],
    }]];
    if ([ago length] > 0) {
        [attributed appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" · %@", ago] attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:12],
            NSForegroundColorAttributeName: [IGTheme textMutedColor],
        }]];
    }
    textLabel.attributedText = attributed;

    UIImageView *thumb = (UIImageView *)[cell.contentView viewWithTag:404];
    thumb.hidden = !hasThumb;
    thumb.frame = CGRectMake(width - 56, 12, 44, 44);
    thumb.image = nil;
    if (hasThumb) {
        __weak UIImageView *weakThumb = thumb;
        NSString *thumbURL = item.mediaImageURL;
        [[IGImageLoader sharedLoader] loadImageForURL:thumbURL maxPixel:256 completion:^(UIImage *image) {
            if ([weakThumb.accessibilityIdentifier isEqualToString:thumbURL]) weakThumb.image = image;
        }];
        thumb.accessibilityIdentifier = thumbURL;
    }
    return cell;
}

- (void)profileTapped:(UITapGestureRecognizer *)gesture {
    NSString *userId = gesture.view.accessibilityIdentifier;
    if ([userId length] == 0) return;
    IGProfileViewController *profile = [[IGProfileViewController alloc] initWithUserId:userId username:nil];
    [self.navigationController pushViewController:profile animated:YES];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    IGNotificationItem *item = self.items[indexPath.row];
    if ([item.mediaId length] > 0 && ([item.mediaImageURL length] > 0 || [item.username length] > 0)) {
        IGMedia *media = [[IGMedia alloc] init];
        media.mediaId = item.mediaId;
        media.pk = [[item.mediaId componentsSeparatedByString:@"_"] firstObject] ?: item.mediaId;
        media.imageURL = item.mediaImageURL;
        media.username = item.username;
        media.userPk = item.userPk;
        IGMediaDetailViewController *detail = [[IGMediaDetailViewController alloc] initWithMedia:media];
        [self.navigationController pushViewController:detail animated:YES];
        return;
    }
    if ([item.userPk length] > 0) {
        IGProfileViewController *profile = [[IGProfileViewController alloc] initWithUserId:item.userPk username:nil];
        [self.navigationController pushViewController:profile animated:YES];
    }
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    CGFloat remaining = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.size.height;
    if (remaining < 500 && [self.nextMaxId length] > 0 && !self.loading) {
        [self loadWithMaxId:self.nextMaxId keepExisting:YES];
    }
}

@end
