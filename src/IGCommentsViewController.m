#import "IGCommentsViewController.h"
#import "IGAPIClient.h"
#import "IGErrorText.h"
#import "IGImageLoader.h"
#import "IGProfileViewController.h"
#import "IGTheme.h"

@interface IGCommentsViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) IGMedia *media;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIView *inputBar;
@property (nonatomic, strong) UITextField *inputField;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) NSMutableArray *comments;
@property (nonatomic, copy) NSString *nextMinId;
@property (nonatomic, assign) BOOL loading;
@end

@implementation IGCommentsViewController

- (instancetype)initWithMedia:(IGMedia *)media {
    self = [super init];
    if (self) _media = media;
    if ([self respondsToSelector:@selector(setHidesBottomBarWhenPushed:)]) self.hidesBottomBarWhenPushed = YES;
    return self;
}

static NSString *IGTimeAgoString(long long createdAt) {
    if (createdAt <= 0) return @"";
    NSTimeInterval seconds = [[NSDate date] timeIntervalSince1970] - (NSTimeInterval)createdAt;
    if (seconds < 60) return @"только что";
    if (seconds < 3600) return [NSString stringWithFormat:@"%ld мин назад", (long)(seconds / 60)];
    if (seconds < 86400) return [NSString stringWithFormat:@"%ld ч назад", (long)(seconds / 3600)];
    return [NSString stringWithFormat:@"%ld д назад", (long)(seconds / 86400)];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.story ? @"Комментарии к истории" : @"Комментарии";
    self.navigationItem.titleView = [IGTheme titleViewWithText:self.title];
    self.view.backgroundColor = [IGTheme backgroundColor];
    self.comments = [self.story.publicComments mutableCopy] ?: [NSMutableArray array];

    CGFloat inputHeight = 52;
    self.tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, self.view.bounds.size.height - inputHeight)
                                                  style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [IGTheme backgroundColor];
    self.tableView.separatorColor = [IGTheme borderColor];
    [self.view addSubview:self.tableView];

    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(reloadFresh) forControlEvents:UIControlEventValueChanged];
    [self.tableView addSubview:self.refreshControl];

    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, self.view.bounds.size.height - inputHeight, self.view.bounds.size.width, inputHeight)];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    bar.backgroundColor = [IGTheme surfaceColor];
    self.inputBar = bar;
    UIView *hairline = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 1)];
    hairline.backgroundColor = [IGTheme borderColor];
    hairline.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [bar addSubview:hairline];
    [self.view addSubview:bar];

    self.inputField = [[UITextField alloc] initWithFrame:CGRectMake(12, 8, MAX(10, self.view.bounds.size.width - 112), 36)];
    self.inputField.placeholder = @"Комментарий…";
    self.inputField.borderStyle = UITextBorderStyleNone;
    self.inputField.backgroundColor = [IGTheme backgroundColor];
    self.inputField.textColor = [IGTheme textPrimaryColor];
    self.inputField.layer.borderWidth = 1;
    self.inputField.layer.borderColor = [IGTheme borderColor].CGColor;
    self.inputField.layer.cornerRadius = 18;
    self.inputField.clipsToBounds = YES;
    [IGTheme configureTextField:self.inputField];
    UIView *padding = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 36)];
    self.inputField.leftView = padding;
    self.inputField.leftViewMode = UITextFieldViewModeAlways;
    self.inputField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.inputField.returnKeyType = UIReturnKeySend;
    self.inputField.enablesReturnKeyAutomatically = NO;
    [self.inputField addTarget:self action:@selector(sendTapped) forControlEvents:UIControlEventEditingDidEndOnExit];
    [bar addSubview:self.inputField];

    UIButton *sendButton = [UIButton buttonWithType:UIButtonTypeCustom];
    sendButton.frame = CGRectMake(self.view.bounds.size.width - 88, 8, 76, 36);
    sendButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [sendButton setTitle:@"Отправить" forState:UIControlStateNormal];
    [sendButton setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
    sendButton.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [sendButton addTarget:self action:@selector(sendTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:sendButton];
    if (self.story) {
        self.inputField.placeholder = self.story.canComment ? @"Публичный комментарий" : @"Комментарии отключены";
        self.inputField.enabled = sendButton.enabled = self.story.canComment;
    }

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 100, MAX(10, self.view.bounds.size.width - 40), 60)];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.textColor = [IGTheme textSecondaryColor];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.font = [IGTheme bodyFont];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.statusLabel.text = @"Загружаю комментарии…";
    [self.view addSubview:self.statusLabel];

    self.statusLabel.hidden = self.comments.count > 0;
    [self reloadFresh];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillShow:) name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
}

- (void)viewWillDisappear:(BOOL)animated {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [super viewWillDisappear:animated];
}

- (void)layoutInputBarWithKeyboardHeight:(CGFloat)keyboardHeight {
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    CGFloat barY = height - 52 - keyboardHeight;
    self.inputBar.frame = CGRectMake(0, barY, width, 52);
    self.tableView.frame = CGRectMake(0, 0, width, barY);
}

- (void)keyboardWillShow:(NSNotification *)notification {
    CGFloat kbHeight = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue].size.height;
    NSNumber *duration = notification.userInfo[UIKeyboardAnimationDurationUserInfoKey];
    [UIView animateWithDuration:[duration doubleValue] animations:^{
        [self layoutInputBarWithKeyboardHeight:kbHeight];
    }];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    NSNumber *duration = notification.userInfo[UIKeyboardAnimationDurationUserInfoKey];
    [UIView animateWithDuration:[duration doubleValue] animations:^{
        [self layoutInputBarWithKeyboardHeight:0];
    }];
}

- (void)reloadFresh {
    [self loadCommentsWithMinId:@"" keepExisting:NO];
}

- (void)loadCommentsWithMinId:(NSString *)minId keepExisting:(BOOL)keepExisting {
    if (self.loading) { [self.refreshControl endRefreshing]; return; }
    self.loading = YES;
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] fetchCommentsForMediaId:self.media.mediaId minId:minId
                                             completion:^(NSArray *comments, NSString *nextMinId, NSError *error) {
        weakSelf.loading = NO;
        [weakSelf.refreshControl endRefreshing];
        if (error) {
            weakSelf.statusLabel.text = IGLocalizedErrorText(error);
            weakSelf.statusLabel.hidden = [weakSelf.comments count] > 0;
            return;
        }
        if (!keepExisting && (comments.count || !weakSelf.story)) [weakSelf.comments removeAllObjects];
        NSMutableSet *seen = [NSMutableSet set];
        for (IGComment *existing in weakSelf.comments) [seen addObject:existing.pk ?: @""];
        for (IGComment *candidate in comments ?: @[]) {
            if (![seen containsObject:candidate.pk ?: @""]) [weakSelf.comments addObject:candidate];
        }
        weakSelf.nextMinId = [nextMinId isEqualToString:weakSelf.nextMinId] ? @"" : nextMinId;
        if (weakSelf.story && weakSelf.comments.count) weakSelf.story.publicComments = [weakSelf.comments copy];
        weakSelf.statusLabel.hidden = [weakSelf.comments count] > 0;
        if ([weakSelf.comments count] == 0) weakSelf.statusLabel.text = @"Комментариев пока нет";
        [weakSelf.tableView reloadData];
    }];
}

- (void)sendTapped {
    if (self.story && !self.story.canComment) return;
    NSString *text = [self.inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([text length] == 0) return;
    self.inputField.text = @"";
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] postComment:text mediaId:self.media.mediaId completion:^(NSError *error) {
        if (error) {
            weakSelf.inputField.text = text;
            weakSelf.statusLabel.hidden = NO;
            weakSelf.statusLabel.text = IGLocalizedErrorText(error);
            return;
        }
        [weakSelf reloadFresh];
    }];
}

- (CGFloat)textHeightForComment:(IGComment *)comment width:(CGFloat)width {
    CGFloat textWidth = MAX(10, width - 110);
    CGSize size = [[comment.text length] > 0 ? comment.text : @"" sizeWithFont:[UIFont systemFontOfSize:14]
                        constrainedToSize:CGSizeMake(textWidth, CGFLOAT_MAX)
                            lineBreakMode:NSLineBreakByWordWrapping];
    return MAX(18, size.height);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.comments count];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    IGComment *comment = self.comments[indexPath.row];
    return [self textHeightForComment:comment width:tableView.bounds.size.width] + 52;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseId = @"IGCommentCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseId];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = [IGTheme surfaceColor];
        cell.contentView.backgroundColor = [IGTheme surfaceColor];

        UIView *ring = [IGTheme avatarRingViewWithSize:36];
        ring.tag = 301;
        ring.frame = CGRectMake(12, 8, 36, 36);
        ring.userInteractionEnabled = YES;
        [ring addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(profileTapped:)]];
        [cell.contentView addSubview:ring];

        UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(2, 2, 32, 32)];
        avatar.tag = 302;
        [IGTheme configureAvatarImageView:avatar];
        [ring addSubview:avatar];

        UILabel *nameLabel = [[UILabel alloc] init];
        nameLabel.tag = 303;
        nameLabel.font = [UIFont boldSystemFontOfSize:14];
        nameLabel.textColor = [IGTheme textPrimaryColor];
        nameLabel.backgroundColor = [UIColor clearColor];
        [cell.contentView addSubview:nameLabel];

        UILabel *textLabel = [[UILabel alloc] init];
        textLabel.tag = 304;
        textLabel.font = [UIFont systemFontOfSize:14];
        textLabel.textColor = [IGTheme textPrimaryColor];
        textLabel.backgroundColor = [UIColor clearColor];
        textLabel.numberOfLines = 0;
        [cell.contentView addSubview:textLabel];

        UILabel *metaLabel = [[UILabel alloc] init];
        metaLabel.tag = 305;
        metaLabel.font = [UIFont systemFontOfSize:11];
        metaLabel.textColor = [IGTheme textMutedColor];
        metaLabel.backgroundColor = [UIColor clearColor];
        [cell.contentView addSubview:metaLabel];

        UIButton *likeButton = [UIButton buttonWithType:UIButtonTypeCustom];
        likeButton.tag = 306;
        likeButton.titleLabel.font = [UIFont systemFontOfSize:20];
        [likeButton addTarget:self action:@selector(commentLikeTapped:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:likeButton];
    }
    cell.backgroundColor = [IGTheme surfaceColor];
    cell.contentView.backgroundColor = [IGTheme surfaceColor];
    IGComment *comment = self.comments[indexPath.row];
    CGFloat width = tableView.bounds.size.width;
    CGFloat textWidth = MAX(10, width - 110);
    CGFloat textHeight = [self textHeightForComment:comment width:width];

    UIView *ring = [cell.contentView viewWithTag:301];
    ring.accessibilityIdentifier = comment.userPk;
    UIImageView *avatar = (UIImageView *)[cell.contentView viewWithTag:302];
    avatar.image = nil;
    NSString *avatarPk = comment.userPk;
    if ([comment.profilePicURL length] > 0) {
        __weak UIImageView *weakAvatar = avatar;
        [[IGImageLoader sharedLoader] loadImageForURL:comment.profilePicURL maxPixel:128 completion:^(UIImage *image) {
            if ([weakAvatar.accessibilityIdentifier isEqualToString:avatarPk]) weakAvatar.image = image;
        }];
    }
    avatar.accessibilityIdentifier = avatarPk;

    UILabel *nameLabel = (UILabel *)[cell.contentView viewWithTag:303];
    nameLabel.frame = CGRectMake(58, 6, textWidth, 18);
    nameLabel.text = comment.username;
    nameLabel.textColor = [IGTheme textPrimaryColor];

    UILabel *textLabel = (UILabel *)[cell.contentView viewWithTag:304];
    textLabel.frame = CGRectMake(58, 24, textWidth, textHeight);
    textLabel.text = comment.text;
    textLabel.textColor = [IGTheme textPrimaryColor];

    UILabel *metaLabel = (UILabel *)[cell.contentView viewWithTag:305];
    metaLabel.frame = CGRectMake(58, 24 + textHeight + 4, textWidth, 14);
    NSString *ago = IGTimeAgoString(comment.createdAt);
    metaLabel.text = comment.likeCount > 0
        ? [NSString stringWithFormat:@"%ld · %@", (long)comment.likeCount, ago]
        : ago;

    metaLabel.textColor = [IGTheme textMutedColor];
    UIButton *likeButton = (UIButton *)[cell.contentView viewWithTag:306];
    likeButton.frame = CGRectMake(width - 44, 8, 36, 36);
    likeButton.accessibilityIdentifier = comment.pk;
    [likeButton setTitle:(comment.hasLiked ? @"♥" : @"♡") forState:UIControlStateNormal];
    [likeButton setTitleColor:comment.hasLiked ? [IGTheme accentColor] : [IGTheme textMutedColor] forState:UIControlStateNormal];
    return cell;
}

- (void)profileTapped:(UITapGestureRecognizer *)gesture {
    NSString *userId = gesture.view.accessibilityIdentifier;
    if ([userId length] == 0) return;
    IGProfileViewController *profile = [[IGProfileViewController alloc] initWithUserId:userId username:nil];
    [self.navigationController pushViewController:profile animated:YES];
}

- (void)commentLikeTapped:(UIButton *)button {
    NSString *commentId = button.accessibilityIdentifier;
    IGComment *target = nil;
    for (IGComment *c in self.comments) {
        if ([c.pk isEqualToString:commentId]) { target = c; break; }
    }
    if (!target || !button.enabled) return;
    BOOL newValue = !target.hasLiked;
    button.enabled = NO;
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] setCommentLiked:newValue mediaId:self.media.mediaId commentId:commentId
                                    completion:^(NSError *error) {
        button.enabled = YES;
        if (error) return;
        target.hasLiked = newValue;
        target.likeCount += newValue ? 1 : -1;
        if (target.likeCount < 0) target.likeCount = 0;
        [weakSelf.tableView reloadData];
    }];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    CGFloat remaining = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.size.height;
    if (remaining < 400 && [self.nextMinId length] > 0 && !self.loading) {
        [self loadCommentsWithMinId:self.nextMinId keepExisting:YES];
    }
}

@end
