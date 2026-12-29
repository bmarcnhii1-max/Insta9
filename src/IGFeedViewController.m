#import "IGFeedViewController.h"
#import "IGFeedCache.h"
#import "IGAPIClient.h"
#import "IGErrorText.h"
#import "IGImageLoader.h"
#import "IGModels.h"
#import "IGProfileViewController.h"
#import "IGSession.h"
#import "IGTheme.h"
#import "IGMediaDetailViewController.h"
#import "IGStoryViewerViewController.h"
#import <AudioToolbox/AudioToolbox.h>

@interface IGFeedViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSMutableArray *medias;
@property (nonatomic, copy) NSString *accountID;
@property (nonatomic, copy) NSArray *previousPosts;
@property (nonatomic) BOOL showingSnapshot;
@property (nonatomic) BOOL hasFreshPage;
@property (nonatomic) CGFloat lastTableWidth;
@property (nonatomic, strong) UIView *loadingPlaceholder;
@property (nonatomic, strong) NSMutableDictionary *slideIndexes;
@property (nonatomic, assign) NSInteger feedAutoPages;
@property (nonatomic) NSUInteger batchTarget;
@property (nonatomic, assign) NSInteger emptyPages;
@property (nonatomic, copy) NSString *nextMaxId;
@property (nonatomic, strong) UIButton *moreButton;
@property (nonatomic, copy) NSString *manualCursor;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, strong) UIScrollView *trayScrollView;
@property (nonatomic, strong) NSArray *trayItems;
@end

@implementation IGFeedViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Лента";
    self.medias = [NSMutableArray array];
    self.slideIndexes = [NSMutableDictionary dictionary];
    self.accountID = [IGSession sharedSession].dsUserId;

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = [IGTheme backgroundColor];
    [self.view addSubview:self.tableView];
    UIScrollView *tray = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 92)];
    tray.backgroundColor = [IGTheme backgroundColor];
    tray.showsHorizontalScrollIndicator = NO;
    tray.delegate = self;
    UIView *trayHairline = [[UIView alloc] initWithFrame:CGRectMake(0, 91, self.view.bounds.size.width, 1)];
    trayHairline.backgroundColor = [IGTheme borderColor];
    trayHairline.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [tray addSubview:trayHairline];
    self.trayScrollView = tray;
    self.tableView.tableHeaderView = tray;
    self.moreButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.moreButton.frame = CGRectMake(0, 0, self.view.bounds.size.width, 56);
    self.moreButton.titleLabel.font = [UIFont systemFontOfSize:14];
    [self.moreButton setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
    [self.moreButton addTarget:self action:@selector(loadMoreTapped) forControlEvents:UIControlEventTouchUpInside];
    self.tableView.tableFooterView = self.moreButton;
    self.loadingPlaceholder = [[UIView alloc] initWithFrame:self.view.bounds];
    self.loadingPlaceholder.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.loadingPlaceholder.userInteractionEnabled = NO;
    for (NSValue *rect in @[[NSValue valueWithCGRect:CGRectMake(16, 108, 36, 36)],
                            [NSValue valueWithCGRect:CGRectMake(66, 119, 132, 13)],
                            [NSValue valueWithCGRect:CGRectMake(16, 160, self.view.bounds.size.width - 32, 320)]]) {
        UIView *block = [[UIView alloc] initWithFrame:rect.CGRectValue];
        block.backgroundColor = [IGTheme borderColor];
        block.layer.cornerRadius = block.frame.size.height == 36 ? 18 : 5;
        if (block.frame.size.height > 100) block.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [self.loadingPlaceholder addSubview:block];
    }
    [self.view addSubview:self.loadingPlaceholder];

    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(refreshPulled) forControlEvents:UIControlEventValueChanged];
    [self.tableView addSubview:self.refreshControl];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, MAX(10, self.view.bounds.size.width - 40), 80)];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.textColor = [IGTheme textSecondaryColor];
    self.statusLabel.font = [IGTheme bodyFont];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.statusLabel.text = @"Загружаю ленту…";
    self.statusLabel.hidden = YES;
    [self.view addSubview:self.statusLabel];
    __weak typeof(self) weakSelf = self;
    [[IGFeedCache sharedCache] readForAccount:self.accountID completion:^(NSArray *posts) {
        IGFeedViewController *feed = weakSelf;
        if (!posts.count || feed.hasFreshPage || ![feed.accountID isEqualToString:[IGSession sharedSession].dsUserId]) return;
        feed.showingSnapshot = YES;
        feed.previousPosts = posts;
        [feed.medias setArray:posts];
        feed.loadingPlaceholder.hidden = YES;
        feed.statusLabel.hidden = YES;
        [feed.tableView reloadData];
        [feed updateFooter:feed.loading ? @"Обновляю…" : @"Сохранённая лента"];
    }];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(cacheCleared:) name:@"IGClearFeedCache" object:nil];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)cacheCleared:(NSNotification *)note {
    self.previousPosts = nil;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize size = self.view.bounds.size;
    CGFloat width = size.width > size.height ? MIN(680, size.width) : size.width;
    self.tableView.frame = CGRectMake(floor((size.width - width) / 2), 0, width, size.height);
    self.view.backgroundColor = [IGTheme backgroundColor];
    if (width != self.lastTableWidth) {
        self.lastTableWidth = width;
        if (self.medias.count) [self.tableView reloadData];
        [self loadVisibleAvatars];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (!self.hasFreshPage && !self.loading) {
        [self loadFeedWithMaxId:@"" keepExisting:NO];
        if (!self.trayItems) [self fetchTray];
    }
}

- (void)refreshPulled { [self loadFeedWithMaxId:@"" keepExisting:NO]; }

- (void)loadMoreTapped {
    NSString *cursor = self.manualCursor;
    if (!cursor.length || self.loading) return;
    self.feedAutoPages = 0;
    self.batchTarget = self.medias.count + ([[NSUserDefaults standardUserDefaults] boolForKey:@"IGDataSaver"] ? 2 : 5);
    [self loadFeedWithMaxId:cursor keepExisting:YES];
}

- (void)updateFooter:(NSString *)message {
    NSString *title = [NSString stringWithFormat:@"Постов: %lu · %@", (unsigned long)self.medias.count, message];
    [self.moreButton setTitle:title forState:UIControlStateNormal];
    self.moreButton.enabled = self.manualCursor.length > 0;
}

- (void)loadFeedWithMaxId:(NSString *)maxId keepExisting:(BOOL)keepExisting {
    if (self.loading) { [self.refreshControl endRefreshing]; return; }
    if (!keepExisting) {
        self.feedAutoPages = 0;
        self.batchTarget = [[NSUserDefaults standardUserDefaults] boolForKey:@"IGDataSaver"] ? 3 : 8;
    }
    self.loading = YES;
    self.manualCursor = nil;
    [self updateFooter:@"Загрузка…"];
    [[IGAPIClient sharedClient] fetchFeedWithMaxId:maxId completion:^(IGFeedPage *page, NSError *error) {
        if (![self.accountID isEqualToString:[IGSession sharedSession].dsUserId]) return;
        self.loadingPlaceholder.hidden = YES;
        [self.refreshControl endRefreshing];
        if (error) {
            self.loading = NO;
            self.nextMaxId = @"";
            self.manualCursor = maxId;
            [self updateFooter:maxId.length ? @"Ошибка · Повторить" : @"Потяните вниз для обновления"];
            NSString *kind = error.userInfo[IGErrorKindKey] ?: @"";
            if ([kind isEqualToString:@"login_required"]) {
                [[IGSession sharedSession] clearAuthorization];
                if ([[IGSession sharedSession].dsUserId isEqualToString:self.accountID]) {
                    self.statusLabel.text = @"Не удалось удалить сеанс из Связки ключей";
                    self.statusLabel.hidden = NO;
                    return;
                }
                [[IGFeedCache sharedCache] removeAccount:self.accountID];
                [[NSNotificationCenter defaultCenter] postNotificationName:IGSessionDidLogoutNotification object:nil];
                return;
            }
            self.statusLabel.text = IGLocalizedErrorText(error);
            if (self.showingSnapshot) [self updateFooter:@"Сохранённая лента · Потяните для обновления"];
            self.statusLabel.hidden = self.medias.count > 0;
            return;
        }
        if (!keepExisting && self.medias.count && !page.medias.count && !page.nextMaxId.length) {
            self.loading = NO;
            self.nextMaxId = nil;
            [self updateFooter:@"Нет новых публикаций"];
            return;
        }
        if (!keepExisting) {
            if (self.medias.count) self.previousPosts = [self.medias subarrayWithRange:NSMakeRange(0, MIN(30, self.medias.count))];
            [self.medias removeAllObjects];
            [self.slideIndexes removeAllObjects];
            self.emptyPages = 0;
        }
        self.hasFreshPage = YES;
        self.showingSnapshot = NO;
        NSUInteger before = self.medias.count;
        NSMutableSet *seen = [NSMutableSet set];
        for (IGMedia *existing in self.medias) [seen addObject:existing.pk ?: existing.mediaId];
        for (IGMedia *candidate in page.medias) {
            NSString *key = candidate.pk ?: candidate.mediaId;
            if (!key.length || [seen containsObject:key]) continue;
            [seen addObject:key];
            [self.medias addObject:candidate];
        }
        self.emptyPages = self.medias.count > before ? 0 : self.emptyPages + 1;
        self.manualCursor = page.nextMaxId;
        self.nextMaxId = self.emptyPages >= 2 ? @"" : (page.nextMaxId ?: @"");
        [self updateFooter:!self.manualCursor.length ? @"Конец ленты" :
            (self.emptyPages ? @"Нет новых · Загрузить ещё" : @"Загрузить ещё")];
        self.statusLabel.hidden = [self.medias count] > 0;
        if ([self.medias count] == 0) self.statusLabel.text = @"Лента пуста";
        if (!keepExisting) {
            [self.tableView reloadData];
        } else if (self.medias.count > before) {
            NSMutableArray *rows = [NSMutableArray array];
            for (NSUInteger i = before; i < self.medias.count; i++)
                [rows addObject:[NSIndexPath indexPathForRow:i inSection:0]];
            [self.tableView insertRowsAtIndexPaths:rows withRowAnimation:UITableViewRowAnimationNone];
            NSIndexPath *last = [[self.tableView indexPathsForVisibleRows] lastObject];
            if (last) [self prefetchAfterRow:last.row];
        }
        self.loading = NO;
        if (self.view.window && self.medias.count < self.batchTarget && self.nextMaxId.length && self.feedAutoPages < 4) {
            self.feedAutoPages++;
            [self loadFeedWithMaxId:self.nextMaxId keepExisting:YES];
        } else if (before < 30 && self.medias.count) [self saveSnapshot];
    }];
}

- (void)saveSnapshot {
    NSMutableArray *recent = [[self.medias subarrayWithRange:NSMakeRange(0, MIN(30, self.medias.count))] mutableCopy];
    NSMutableSet *ids = [NSMutableSet setWithArray:[recent valueForKey:@"pk"]];
    for (IGMedia *post in self.previousPosts) {
        if (recent.count == 30) break;
        if (![ids containsObject:post.pk]) [recent addObject:post];
    }
    self.previousPosts = recent;
    [[IGFeedCache sharedCache] savePosts:recent forAccount:self.accountID];
}

- (void)prefetchAfterRow:(NSUInteger)row {
    if (self.showingSnapshot || [[NSUserDefaults standardUserDefaults] boolForKey:@"IGDataSaver"]) return;
    NSUInteger end = MIN(row + 3, self.medias.count);
    for (NSUInteger i = row + 1; i < end; i++) {
        IGMedia *media = self.medias[i];
        if (media.carouselItems.count) media = media.carouselItems[0];
        if (media.imageURL.length)
            [[IGImageLoader sharedLoader] loadImageForURL:media.imageURL maxPixel:1080 completion:^(UIImage *image) {}];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [self prefetchAfterRow:indexPath.row];
}

- (CGFloat)rowHeightForMedia:(IGMedia *)media {
    if (media.carouselItems.count) media = media.carouselItems[0];
    if (media.width <= 0 || media.height <= 0) return 420;
    CGFloat tableWidth = self.tableView.bounds.size.width;
    CGFloat naturalHeight = tableWidth * (CGFloat)media.height / (CGFloat)media.width;
    CGFloat maxHeight = tableWidth * 1.25;
    CGFloat minHeight = tableWidth / 1.91;
    CGFloat imageHeight = MIN(maxHeight, MAX(minHeight, naturalHeight));
    return imageHeight + 116;
}

#pragma mark - table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.medias count];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self rowHeightForMedia:self.medias[indexPath.row]];
}

- (void)showPost:(IGMedia *)post inCell:(UITableViewCell *)cell {
    UIImageView *photo = (UIImageView *)[cell.contentView viewWithTag:100];
    UILabel *badge = (UILabel *)[cell.contentView viewWithTag:107];
    NSUInteger slide = [self.slideIndexes[post.pk] unsignedIntegerValue];
    if (slide >= post.carouselItems.count) slide = 0;
    IGMedia *item = post.carouselItems.count ? post.carouselItems[slide] : post;
    badge.hidden = !item.isVideo && post.carouselItems.count < 2;
    badge.text = post.carouselItems.count > 1 ?
        [NSString stringWithFormat:@"%@%lu/%lu", item.isVideo ? @"▶ " : @"", (unsigned long)slide+1, (unsigned long)post.carouselItems.count] : @"▶ видео";
    photo.userInteractionEnabled = post.carouselItems.count > 1;
    photo.accessibilityIdentifier = post.pk;
    photo.image = nil;
    BOOL saver = [[NSUserDefaults standardUserDefaults] boolForKey:@"IGDataSaver"];
    BOOL preview = item.previewURL.length && ![item.previewURL isEqualToString:item.imageURL];
    __weak UIImageView *weakPhoto = photo;
    __weak typeof(self) weakSelf = self;
    BOOL (^matches)(void) = ^BOOL{
        return [weakPhoto.accessibilityIdentifier isEqualToString:post.pk] &&
               [weakSelf.slideIndexes[post.pk] unsignedIntegerValue] == slide;
    };
    if (preview) {
        [[IGImageLoader sharedLoader] loadImageForURL:item.previewURL maxPixel:480 completion:^(UIImage *image) {
            if (matches() && image && !weakPhoto.image) weakPhoto.image = image;
            if (matches() && !image && saver && item.imageURL.length) {
                [[IGImageLoader sharedLoader] loadImageForURL:item.imageURL maxPixel:640 completion:^(UIImage *fallback) {
                    if (matches()) weakPhoto.image = fallback;
                }];
            }
        }];
    }
    if ((!preview || !saver) && item.imageURL.length) {
        [[IGImageLoader sharedLoader] loadImageForURL:item.imageURL maxPixel:saver ? 640 : 1080 completion:^(UIImage *image) {
            UIImageView *view = weakPhoto;
            if (!matches() || !image) return;
            if (view.window && view.image && !weakSelf.tableView.decelerating) {
                [UIView transitionWithView:view duration:0.16 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                                animations:^{ view.image = image; } completion:nil];
            } else view.image = image;
        }];
    }
}

- (void)swipePost:(UISwipeGestureRecognizer *)swipe {
    UIView *view = swipe.view;
    while (view && ![view isKindOfClass:[UITableViewCell class]]) view = view.superview;
    if (!view) return;
    UITableViewCell *cell = (UITableViewCell *)view;
    NSIndexPath *path = [self.tableView indexPathForCell:cell];
    if (!path || path.row >= (NSInteger)self.medias.count) return;
    IGMedia *post = self.medias[path.row];
    NSInteger index = [self.slideIndexes[post.pk] integerValue] + (swipe.direction == UISwipeGestureRecognizerDirectionLeft ? 1 : -1);
    if (index < 0 || index >= (NSInteger)post.carouselItems.count) return;
    self.slideIndexes[post.pk] = @(index);
    [self showPost:post inCell:cell];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseId = @"IGFeedCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseId];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = [IGTheme surfaceColor];
        cell.contentView.backgroundColor = [IGTheme surfaceColor];
    }
    IGMedia *media = self.medias[indexPath.row];
    cell.backgroundColor = [IGTheme surfaceColor];
    cell.contentView.backgroundColor = [IGTheme surfaceColor];
    CGFloat width = tableView.bounds.size.width;
    CGFloat rowHeight = [self rowHeightForMedia:media];
    CGFloat imageHeight = rowHeight - 116;

    UIView *ring = [cell.contentView viewWithTag:103];
    if (!ring) {
        ring = [IGTheme avatarRingViewWithSize:36];
        ring.tag = 103;
        ring.frame = CGRectMake(12, 8, 36, 36);
        ring.userInteractionEnabled = YES;
        [ring addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(profileTapped:)]];
        [cell.contentView addSubview:ring];
    }
    UIImageView *avatarView = (UIImageView *)[cell.contentView viewWithTag:104];
    if (!avatarView) {
        avatarView = [[UIImageView alloc] initWithFrame:CGRectMake(2, 2, 32, 32)];
        avatarView.tag = 104;
        [IGTheme configureAvatarImageView:avatarView];
        [ring addSubview:avatarView];
    }
    avatarView.image = nil;
    avatarView.accessibilityIdentifier = media.userPk;
    ring.accessibilityIdentifier = media.userPk;
    if ([media.profilePicURL length] > 0) {
        __weak UIImageView *weakAvatar = avatarView;
        [[IGImageLoader sharedLoader] loadImageForURL:media.profilePicURL maxPixel:128 completion:^(UIImage *image) {
            if ([weakAvatar.accessibilityIdentifier isEqualToString:media.userPk]) weakAvatar.image = image;
        }];
    }

    UILabel *userLabel = (UILabel *)[cell.contentView viewWithTag:101];
    if (!userLabel) {
        userLabel = [[UILabel alloc] init];
        userLabel.tag = 101;
        userLabel.font = [UIFont boldSystemFontOfSize:15];
        userLabel.textColor = [IGTheme textPrimaryColor];
        userLabel.backgroundColor = [UIColor clearColor];
        userLabel.userInteractionEnabled = YES;
        [userLabel addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(profileTapped:)]];
        [cell.contentView addSubview:userLabel];
    }
    userLabel.frame = CGRectMake(56, 16, width - 68, 20);
    userLabel.text = media.username;
    userLabel.textColor = [IGTheme textPrimaryColor];
    userLabel.accessibilityIdentifier = media.userPk;

    UIImageView *imageView = (UIImageView *)[cell.contentView viewWithTag:100];
    if (!imageView) {
        imageView = [[UIImageView alloc] init];
        imageView.tag = 100;
        for (NSNumber *direction in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
            UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipePost:)];
            swipe.direction = direction.unsignedIntegerValue;
            [imageView addGestureRecognizer:swipe];
        }
        imageView.contentMode = UIViewContentModeScaleAspectFill;
        imageView.clipsToBounds = YES;
        imageView.backgroundColor = [IGTheme borderColor];
        [cell.contentView addSubview:imageView];
        UIButton *likeOverlay = [UIButton buttonWithType:UIButtonTypeCustom];
        likeOverlay.tag = 106;
        likeOverlay.titleLabel.font = [UIFont systemFontOfSize:26];
        likeOverlay.layer.shadowColor = [UIColor blackColor].CGColor;
        likeOverlay.layer.shadowOpacity = 0.55;
        likeOverlay.layer.shadowRadius = 3;
        likeOverlay.layer.shadowOffset = CGSizeMake(0, 1);
        [likeOverlay addTarget:self action:@selector(feedLikeTapped:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:likeOverlay];
        UILabel *videoBadge = [[UILabel alloc] init];
        videoBadge.tag = 107;
        videoBadge.font = [UIFont boldSystemFontOfSize:12];
        videoBadge.textColor = [UIColor whiteColor];
        videoBadge.backgroundColor = [UIColor colorWithRed:0 green:0 blue:0 alpha:0.45];
        videoBadge.layer.cornerRadius = 10;
        videoBadge.clipsToBounds = YES;
        videoBadge.textAlignment = NSTextAlignmentCenter;
        videoBadge.text = @"\u25B6 \u0432\u0438\u0434\u0435\u043E";
        [cell.contentView addSubview:videoBadge];
    }
    imageView.frame = CGRectMake(0, 52, width, imageHeight);
    imageView.backgroundColor = [IGTheme borderColor];

    UILabel *likesLabel = (UILabel *)[cell.contentView viewWithTag:105];
    if (!likesLabel) {
        likesLabel = [[UILabel alloc] init];
        likesLabel.tag = 105;
        likesLabel.font = [UIFont boldSystemFontOfSize:13];
        likesLabel.textColor = [IGTheme accentColor];
        likesLabel.backgroundColor = [UIColor clearColor];
        [cell.contentView addSubview:likesLabel];
    }
    UIButton *repost = (UIButton *)[cell.contentView viewWithTag:119];
    if (!repost) {
        repost = [UIButton buttonWithType:UIButtonTypeCustom];
        repost.tag = 119;
        [repost setTitle:@"Репост" forState:UIControlStateNormal];
        [repost setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
        repost.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        [repost addTarget:self action:@selector(feedRepost:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:repost];
    }
    repost.frame = CGRectMake(width-86,52+imageHeight,82,32);
    repost.accessibilityIdentifier = media.pk;
    [repost setTitle:media.reposted ? @"✓ Репост" : @"Репост" forState:UIControlStateNormal];
    likesLabel.frame = CGRectMake(12, 52 + imageHeight + 8, width - 108, 18);
    likesLabel.text = media.likeCount > 0 ? [NSString stringWithFormat:@"\u2665 %ld", (long)media.likeCount] : @"";

    UILabel *captionLabel = (UILabel *)[cell.contentView viewWithTag:102];
    if (!captionLabel) {
        captionLabel = [[UILabel alloc] init];
        captionLabel.tag = 102;
        captionLabel.numberOfLines = 2;
        captionLabel.backgroundColor = [UIColor clearColor];
        [cell.contentView addSubview:captionLabel];
    }
    captionLabel.frame = CGRectMake(12, 52 + imageHeight + 26, width - 24, 36);
    NSMutableAttributedString *caption = [[NSMutableAttributedString alloc] init];
    if ([media.username length] > 0) {
        [caption appendAttributedString:[[NSAttributedString alloc] initWithString:media.username attributes:@{
            NSFontAttributeName: [UIFont boldSystemFontOfSize:14],
            NSForegroundColorAttributeName: [IGTheme textPrimaryColor],
        }]];
        [caption appendAttributedString:[[NSAttributedString alloc] initWithString:@" "]];
    }
    [caption appendAttributedString:[[NSAttributedString alloc] initWithString:media.caption ?: @"" attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:14],
        NSForegroundColorAttributeName: [IGTheme textPrimaryColor],
    }]];
    captionLabel.attributedText = caption;
    UIButton *likeOverlay = (UIButton *)[cell.contentView viewWithTag:106];
    likeOverlay.frame = CGRectMake(width - 48, 52 + imageHeight - 48, 40, 40);
    likeOverlay.accessibilityIdentifier = media.pk;
    [likeOverlay setTitle:(media.userLiked ? @"\u2665" : @"\u2661") forState:UIControlStateNormal];
    [likeOverlay setTitleColor:(media.userLiked ? [IGTheme accentColor] : [UIColor whiteColor]) forState:UIControlStateNormal];
    UILabel *videoBadge = (UILabel *)[cell.contentView viewWithTag:107];
    videoBadge.frame = CGRectMake(width - 72, 60, 64, 20);
    [self showPost:media inCell:cell];
    return cell;
}

- (void)feedRepost:(UIButton *)button {
    for (IGMedia *media in self.medias) {
        if (![media.pk isEqual:button.accessibilityIdentifier]) continue;
        [IGRepostPanel show:media inView:self.tabBarController.view ?: self.navigationController.view closed:^{
            if ([button.accessibilityIdentifier isEqual:media.pk] && media.reposted)
                [button setTitle:@"✓ Репост" forState:UIControlStateNormal];
        }];
        break;
    }
}

- (void)feedLikeTapped:(UIButton *)button {
    NSString *pk = button.accessibilityIdentifier;
    IGMedia *target = nil;
    for (IGMedia *candidate in self.medias) {
        if ([candidate.pk isEqualToString:pk]) { target = candidate; break; }
    }
    if (!target || !button.enabled) return;
    BOOL newValue = !target.userLiked;
    button.enabled = NO;
    [button setTitle:(newValue ? @"\u2665" : @"\u2661") forState:UIControlStateNormal];
    [button setTitleColor:(newValue ? [IGTheme accentColor] : [UIColor whiteColor]) forState:UIControlStateNormal];
    [[IGAPIClient sharedClient] setLiked:newValue mediaId:target.mediaId completion:^(NSError *error) {
        button.enabled = YES;
        if (error) {
            [button setTitle:(target.userLiked ? @"\u2665" : @"\u2661") forState:UIControlStateNormal];
            [button setTitleColor:(target.userLiked ? [IGTheme accentColor] : [UIColor whiteColor]) forState:UIControlStateNormal];
            return;
        }
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
        target.userLiked = newValue;
        target.likeCount += newValue ? 1 : -1;
        if (target.likeCount < 0) target.likeCount = 0;
    }];
}

- (void)fetchTray {
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] fetchReelsTrayWithCompletion:^(NSArray *trayItems, NSError *error) {
        if (error) return;
        weakSelf.trayItems = trayItems ?: @[];
        [weakSelf populateTray];
    }];
}

- (void)populateTray {
    UIScrollView *tray = self.trayScrollView;
    for (UIView *sub in [tray.subviews copy]) {
        if (sub.tag >= 500) [sub removeFromSuperview];
    }
    CGFloat x = 8;
    for (IGStoryTrayItem *item in self.trayItems ?: @[]) {
        UIView *ring = [IGTheme avatarRingViewWithSize:56];
        if (item.closeFriends) ring.backgroundColor = [UIColor colorWithRed:0.12 green:0.78 blue:0.33 alpha:1];
        ring.tag = 501 + (NSInteger)((x - 8) / 72);
        ring.frame = CGRectMake(x, 8, 56, 56);
        ring.userInteractionEnabled = YES;
        ring.accessibilityIdentifier = item.trayId;
        [ring addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(trayTapped:)]];
        UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(2, 2, 52, 52)];
        [IGTheme configureAvatarImageView:avatar];
        [ring addSubview:avatar];
        avatar.tag = 101;
        [tray addSubview:ring];
        UILabel *nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(x - 4, 68, 64, 16)];
        nameLabel.tag = 500;
        nameLabel.font = [UIFont systemFontOfSize:11];
        nameLabel.textColor = [IGTheme textPrimaryColor];
        nameLabel.backgroundColor = [UIColor clearColor];
        nameLabel.textAlignment = NSTextAlignmentCenter;
        nameLabel.text = item.closeFriends ? [@"★ " stringByAppendingString:item.username ?: @""] : item.username;
        [tray addSubview:nameLabel];
        x += 72;
    }
    tray.contentSize = CGSizeMake(MAX(x + 8, tray.bounds.size.width), 92);
    [self loadVisibleAvatars];
}

- (void)loadVisibleAvatars {
    UIScrollView *tray = self.trayScrollView;
    NSInteger first = MAX(0, (NSInteger)(tray.contentOffset.x / 72) - 1);
    NSInteger end = MIN((NSInteger)self.trayItems.count, first + (NSInteger)(tray.bounds.size.width / 72) + 4);
    for (NSInteger i = first; i < end; i++) {
        IGStoryTrayItem *item = self.trayItems[i];
        UIImageView *avatar = (UIImageView *)[[tray viewWithTag:501 + i] viewWithTag:101];
        if (!avatar || avatar.accessibilityIdentifier || !item.profilePicURL.length) continue;
        avatar.accessibilityIdentifier = item.trayId ?: @"pending";
        __weak UIImageView *weakAvatar = avatar;
        [[IGImageLoader sharedLoader] loadImageForURL:item.profilePicURL maxPixel:128 completion:^(UIImage *image) {
            weakAvatar.image = image;
        }];
    }
}

- (void)trayTapped:(UITapGestureRecognizer *)gesture {
    NSString *trayId = gesture.view.accessibilityIdentifier;
    IGStoryTrayItem *found = nil;
    for (IGStoryTrayItem *item in self.trayItems ?: @[]) {
        if ([item.trayId isEqualToString:trayId]) { found = item; break; }
    }
    if (!found) return;
    IGStoryViewerViewController *viewer = [[IGStoryViewerViewController alloc] initWithTrayItems:self.trayItems index:[self.trayItems indexOfObject:found]];
    [self presentViewController:viewer animated:YES completion:nil];
}

- (void)profileTapped:(UITapGestureRecognizer *)gesture {
    NSString *userId = gesture.view.accessibilityIdentifier;
    if ([userId length] == 0) return;
    IGProfileViewController *profile = [[IGProfileViewController alloc] initWithUserId:userId username:nil];
    [self.navigationController pushViewController:profile animated:YES];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    IGMedia *media = self.medias[indexPath.row];
    IGMediaDetailViewController *detail = [[IGMediaDetailViewController alloc] initWithMedia:media];
    detail.initialSlide = [self.slideIndexes[media.pk] unsignedIntegerValue];
    [self.navigationController pushViewController:detail animated:YES];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView == self.trayScrollView) { [self loadVisibleAvatars]; return; }
    if (self.loading || !self.nextMaxId.length || !(scrollView.dragging || scrollView.decelerating)) return;
    NSIndexPath *last = [[self.tableView indexPathsForVisibleRows] lastObject];
    if (last && last.row + 5 >= (NSInteger)self.medias.count && scrollView.contentOffset.y > 0)
        [self loadMoreTapped];
}

@end
