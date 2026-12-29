#import "IGReelsViewController.h"
#import "IGAPIClient.h"
#import "IGErrorText.h"
#import "IGImageLoader.h"
#import "IGModels.h"
#import "IGTheme.h"
#import "IGMediaDetailViewController.h"
#import "IGStoryViewerViewController.h"
#import "IGSession.h"

@interface IGReelsViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) NSMutableArray *medias;
@property (nonatomic, copy) NSString *nextMaxId;
@property (nonatomic, strong) NSMutableSet *usedCursors;
@property (nonatomic, strong) UIButton *more;
@property (nonatomic) BOOL manualOnly;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, strong) IGMedia *pendingSelection;
@property (nonatomic) BOOL autoOpen;
@property (nonatomic) BOOL visible;
@property (nonatomic, strong) UILabel *statusLabel;
@end

@implementation IGReelsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Reels";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:[IGAPIClient sharedClient].connectedReels ? @"Подписки" : @"Для вас" style:UIBarButtonItemStylePlain target:self action:@selector(toggleSource)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Во весь экран" style:UIBarButtonItemStylePlain target:self action:@selector(startFullscreen)];
    self.medias = [NSMutableArray array];
    self.nextMaxId = @"";
    self.usedCursors = [NSMutableSet set];
    self.more = [UIButton buttonWithType:UIButtonTypeCustom];
    self.more.frame = CGRectMake(0,0,self.view.bounds.size.width,52);
    [self.more setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
    [self.more addTarget:self action:@selector(loadNextPage) forControlEvents:UIControlEventTouchUpInside];
    self.tableView.tableFooterView = self.more;
    self.view.backgroundColor = [IGTheme backgroundColor];
    self.tableView.backgroundColor = [IGTheme backgroundColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self action:@selector(refreshPulled) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = refresh;
    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, MAX(10, self.view.bounds.size.width - 40), 60)];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.textColor = [IGTheme textSecondaryColor];
    self.statusLabel.font = [IGTheme bodyFont];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.statusLabel.text = @"Загружаю Reels…";
    [self.view addSubview:self.statusLabel];
    [self loadReelsWithMaxId:@"" keepExisting:NO];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.visible = YES;
    NSSet *hidden = [NSSet setWithArray:[[IGSession sharedSession] localIDs:@"IGHiddenReels"]];
    for (IGMedia *item in [self.medias copy]) if ([hidden containsObject:item.pk]) [self.medias removeObject:item];
    [self.tableView reloadData];
    [self openFirstClipIfReady];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.visible = NO;
    self.autoOpen = NO;
    self.pendingSelection = nil;
}

- (void)startFullscreen {
    self.autoOpen = YES;
    [self openFirstClipIfReady];
}

- (BOOL)canPlay:(IGMedia *)media {
    NSURL *url = media.videoURL.length ? [NSURL URLWithString:media.videoURL] : nil;
    return url.host.length && [@[@"https", @"http"] containsObject:url.scheme.lowercaseString];
}

- (void)openFirstClipIfReady {
    if (self.tabBarController && self.tabBarController.selectedViewController != self.navigationController) return;
    if (!self.autoOpen || self.loading || !self.visible || !self.view.window || self.presentedViewController) return;
    for (NSIndexPath *path in self.tableView.indexPathsForVisibleRows) {
        if ((NSUInteger)path.row < self.medias.count && [self canPlay:self.medias[path.row]]) {
            [self openClip:self.medias[path.row]];
            return;
        }
    }
    for (IGMedia *media in self.medias) {
        if ([self canPlay:media]) { [self openClip:media]; break; }
    }
}

- (void)toggleSource {
    if (self.loading) return;
    IGAPIClient *api = [IGAPIClient sharedClient];
    api.connectedReels = !api.connectedReels;
    self.navigationItem.leftBarButtonItem.title = api.connectedReels ? @"Подписки" : @"Для вас";
    self.nextMaxId = @"";
    [self.medias removeAllObjects];
    [self.tableView reloadData];
    [self refreshPulled];
}
- (void)loadNextPage { [self loadReelsWithMaxId:self.nextMaxId keepExisting:YES]; }
- (void)refreshPulled { [self loadReelsWithMaxId:@"" keepExisting:NO]; }

- (void)loadReelsWithMaxId:(NSString *)maxId keepExisting:(BOOL)keepExisting {
    if (self.loading) return;
    self.loading = YES;
    [self.more setTitle:@"Загрузка…" forState:UIControlStateNormal];
    [[IGAPIClient sharedClient] fetchReelsWithMaxId:maxId completion:^(NSArray *medias, NSString *nextMaxId, NSError *error) {
        [self.refreshControl endRefreshing];
        IGMedia *selected = self.pendingSelection;
        self.pendingSelection = nil;
        if (error) {
            self.loading = NO;
            self.manualOnly = YES;
            [self.more setTitle:@"Повторить загрузку" forState:UIControlStateNormal];
            self.statusLabel.hidden = self.medias.count > 0;
            self.statusLabel.text = IGLocalizedErrorText(error);
            if (selected && self.view.window) [self openClip:selected];
            return;
        }
        if (!keepExisting) [self.medias removeAllObjects];
        if (!maxId.length) [self.usedCursors removeAllObjects];
        else [self.usedCursors addObject:maxId];
        NSUInteger before = self.medias.count;
        NSMutableSet *seen = [NSMutableSet set];
        [seen addObjectsFromArray:[[IGSession sharedSession] localIDs:@"IGHiddenReels"]];
        for (IGMedia *existing in self.medias) [seen addObject:existing.pk ?: @""];
        for (IGMedia *candidate in medias ?: @[]) {
            if (!candidate.pk.length || [seen containsObject:candidate.pk]) continue;
            [seen addObject:candidate.pk];
            [self.medias addObject:candidate];
        }
        self.nextMaxId = [self.usedCursors containsObject:nextMaxId] ? @"" : nextMaxId;
        self.manualOnly = self.medias.count == before;
        [self.more setTitle:self.nextMaxId.length ? @"Загрузить ещё Reels" : @"Запросить новую подборку" forState:UIControlStateNormal];
        self.statusLabel.hidden = [self.medias count] > 0;
        if ([self.medias count] == 0) self.statusLabel.text = @"Reels пока нет";
        [self.tableView reloadData];
        self.loading = NO;
        if (selected && self.view.window) [self openClip:selected];
        else [self openFirstClipIfReady];
    }];
}

- (CGFloat)rowHeightForMedia:(IGMedia *)media {
    CGFloat width = self.tableView.bounds.size.width;
    CGFloat imageHeight = width * 1.25;
    if (media.width > 0 && media.height > 0) {
        CGFloat natural = width * (CGFloat)media.height / (CGFloat)media.width;
        imageHeight = MIN(width * 1.6, MAX(width * 0.75, natural));
    }
    return 52 + imageHeight + 44;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.medias count];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self rowHeightForMedia:self.medias[indexPath.row]];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseId = @"IGReelCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseId];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UIView *ring = [IGTheme avatarRingViewWithSize:36];
        ring.tag = 103;
        ring.frame = CGRectMake(12, 8, 36, 36);
        [cell.contentView addSubview:ring];
        UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(2, 2, 32, 32)];
        avatar.tag = 104;
        [IGTheme configureAvatarImageView:avatar];
        [ring addSubview:avatar];
        UILabel *userLabel = [[UILabel alloc] init];
        userLabel.tag = 101;
        userLabel.font = [UIFont boldSystemFontOfSize:15];
        userLabel.backgroundColor = [UIColor clearColor];
        [cell.contentView addSubview:userLabel];
        UIImageView *imageView = [[UIImageView alloc] init];
        imageView.tag = 100;
        imageView.contentMode = UIViewContentModeScaleAspectFill;
        imageView.clipsToBounds = YES;
        [cell.contentView addSubview:imageView];
        UILabel *badge = [[UILabel alloc] init];
        badge.tag = 107;
        badge.font = [UIFont boldSystemFontOfSize:12];
        badge.textColor = [UIColor whiteColor];
        badge.backgroundColor = [UIColor colorWithRed:0 green:0 blue:0 alpha:0.45];
        badge.layer.cornerRadius = 10;
        badge.clipsToBounds = YES;
        badge.textAlignment = NSTextAlignmentCenter;
        badge.text = @"\u25B6 Reels";
        [cell.contentView addSubview:badge];
        UILabel *likesLabel = [[UILabel alloc] init];
        likesLabel.tag = 105;
        likesLabel.font = [UIFont boldSystemFontOfSize:13];
        likesLabel.backgroundColor = [UIColor clearColor];
        [cell.contentView addSubview:likesLabel];
        UIButton *more = [UIButton buttonWithType:UIButtonTypeCustom];
        more.tag = 108;
        [more setTitle:@"•••" forState:UIControlStateNormal];
        [more addTarget:self action:@selector(showReelDetails:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:more];
    }
    cell.backgroundColor = [IGTheme surfaceColor];
    cell.contentView.backgroundColor = [IGTheme surfaceColor];
    IGMedia *media = self.medias[indexPath.row];
    CGFloat width = tableView.bounds.size.width;
    CGFloat imageHeight = [self rowHeightForMedia:media] - 96;
    UIImageView *avatar = (UIImageView *)[cell.contentView viewWithTag:104];
    avatar.image = nil;
    avatar.accessibilityIdentifier = media.userPk;
    [IGTheme configureAvatarImageView:avatar];
    if ([media.profilePicURL length] > 0) {
        NSString *ownerPk = media.userPk;
        __weak UIImageView *weakAvatar = avatar;
        [[IGImageLoader sharedLoader] loadImageForURL:media.profilePicURL maxPixel:128 completion:^(UIImage *image) {
            if ([weakAvatar.accessibilityIdentifier isEqualToString:ownerPk]) weakAvatar.image = image;
        }];
    }
    UIView *ring = [cell.contentView viewWithTag:103];
    ring.backgroundColor = [IGTheme accentColor];
    UILabel *userLabel = (UILabel *)[cell.contentView viewWithTag:101];
    UIButton *more = (UIButton *)[cell.contentView viewWithTag:108];
    more.frame = CGRectMake(width-52,4,48,44);
    [more setTitleColor:[IGTheme textPrimaryColor] forState:UIControlStateNormal];
    userLabel.frame = CGRectMake(56, 16, width - 112, 20);
    userLabel.text = media.username;
    userLabel.textColor = [IGTheme textPrimaryColor];
    UIImageView *imageView = (UIImageView *)[cell.contentView viewWithTag:100];
    imageView.frame = CGRectMake(0, 52, width, imageHeight);
    imageView.image = nil;
    imageView.backgroundColor = [IGTheme borderColor];
    imageView.accessibilityIdentifier = media.pk;
    if ([media.imageURL length] > 0) {
        __weak UIImageView *weakImage = imageView;
        [[IGImageLoader sharedLoader] loadImageForURL:media.imageURL maxPixel:1080 completion:^(UIImage *image) {
            if ([weakImage.accessibilityIdentifier isEqualToString:media.pk]) weakImage.image = image;
        }];
    }
    UILabel *badge = (UILabel *)[cell.contentView viewWithTag:107];
    badge.frame = CGRectMake(width - 92, 60, 84, 20);
    badge.hidden = !media.videoURL.length;
    UILabel *likesLabel = (UILabel *)[cell.contentView viewWithTag:105];
    UIButton *repost = (UIButton *)[cell.contentView viewWithTag:119];
    if (!repost) {
        repost = [UIButton buttonWithType:UIButtonTypeCustom];
        repost.tag = 119;
        [repost setTitle:@"Репост" forState:UIControlStateNormal];
        repost.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        [repost setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
        [repost addTarget:self action:@selector(showReelDetails:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:repost];
    }
    repost.frame = CGRectMake(width-84,52+imageHeight,80,44);
    repost.accessibilityIdentifier = media.pk;
    [repost setTitle:media.reposted ? @"✓ Репост" : @"Репост" forState:UIControlStateNormal];
    likesLabel.frame = CGRectMake(12, 52 + imageHeight + 10, width - 100, 18);
    likesLabel.textColor = [IGTheme textPrimaryColor];
    likesLabel.text = [NSString stringWithFormat:@"♡ %ld    Комментарии: %ld    %@", (long)media.likeCount, (long)media.commentCount, media.caption ?: @""];
    return cell;
}

- (void)showReelDetails:(UIButton *)button {
    NSIndexPath *path = [self.tableView indexPathForRowAtPoint:[button convertPoint:CGPointZero toView:self.tableView]];
    if (!path || (NSUInteger)path.row >= self.medias.count) return;
    IGMedia *media = self.medias[path.row];
    if (button.tag == 119) {
        [IGRepostPanel show:media inView:self.tabBarController.view ?: self.navigationController.view closed:^{
            if (media.reposted && [button.accessibilityIdentifier isEqual:media.pk])
                [button setTitle:@"✓ Репост" forState:UIControlStateNormal];
        }];
        return;
    }
    IGMediaDetailViewController *detail = [[IGMediaDetailViewController alloc] initWithMedia:media];
    [self.navigationController pushViewController:detail animated:YES];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    IGMedia *media = self.medias[indexPath.row];
    self.autoOpen = NO;
    if ([self canPlay:media]) {
        if (self.loading) self.pendingSelection = media;
        else [self openClip:media];
        return;
    }
    IGMediaDetailViewController *detail = [[IGMediaDetailViewController alloc] initWithMedia:media];
    [self.navigationController pushViewController:detail animated:YES];
}

- (void)openClip:(IGMedia *)media {
    if (!self.visible || self.presentedViewController) return;
    NSMutableArray *playable = [NSMutableArray array];
    for (IGMedia *item in self.medias) if ([self canPlay:item]) [playable addObject:item];
    NSUInteger index = [[playable valueForKey:@"pk"] indexOfObject:media.pk];
    if (index == NSNotFound) return;
    self.autoOpen = NO;
    IGStoryViewerViewController *viewer = [[IGStoryViewerViewController alloc] initWithClips:playable index:index nextMaxId:self.nextMaxId];
    viewer.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:viewer animated:YES completion:nil];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (self.presentedViewController || !(scrollView.dragging || scrollView.decelerating)) return;
    CGFloat remaining = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.size.height;
    if (remaining < 600 && [self.nextMaxId length] > 0 && !self.loading && !self.manualOnly) {
        [self loadReelsWithMaxId:self.nextMaxId keepExisting:YES];
    }
}

@end
