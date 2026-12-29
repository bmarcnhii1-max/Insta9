#import "IGDirectViewControllers.h"
#import "IGWarp.h"
#import "IGPhotoPicker.h"
#import "IGAPIClient.h"
#import "IGErrorText.h"
#import "IGModels.h"
#import "IGSession.h"
#import "IGTheme.h"
#import "IGDirectExtras.h"
#import "IGAttachmentViewer.h"
#import "IGGroupComposer.h"
#import "IGNotesHeader.h"
#import "IGImageLoader.h"
#import "IGProfileViewController.h"
#import "IGDirectMedia.h"
#import <MediaPlayer/MediaPlayer.h>

#pragma mark - inbox

static void IGChatImage(UIImageView *view, NSString *url, CGFloat size) {
    view.image = nil;
    view.accessibilityIdentifier = url;
    view.contentMode = UIViewContentModeScaleAspectFill;
    view.clipsToBounds = YES;
    view.backgroundColor = [IGTheme borderColor];
    if (!url.length) return;
    __weak UIImageView *target = view;
    [[IGImageLoader sharedLoader] loadImageForURL:url maxPixel:size completion:^(UIImage *image) {
        if ([target.accessibilityIdentifier isEqual:url]) target.image = image;
    }];
}

static NSString *ChatPreview(IGChatItem *message) {
    IGMedia *media = message.attachment.media;
    IGMedia *slide = [media.carouselItems firstObject];
    return slide.imageURL.length ? slide.imageURL : media.imageURL;
}

@interface IGDirectListViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSArray *threads;
@property (nonatomic, strong) NSArray *visibleThreads;
@property (nonatomic, strong) IGNotesHeader *notesHeader;
@property (nonatomic, copy) NSString *chatQuery;
@property (nonatomic, copy) NSArray *pins;
@property (nonatomic) NSUInteger pinAccount;
@property (nonatomic, strong) NSSet *unread;
@property (nonatomic) BOOL fetchingInbox;
@property (nonatomic, copy) NSString *olderCursor;
@property (nonatomic, strong) UIButton *moreThreads;
@property (nonatomic) BOOL paged;
@property (nonatomic) BOOL polling;
@property (nonatomic) BOOL paused;
@end

@implementation IGDirectListViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Direct";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Группа +" style:UIBarButtonItemStylePlain target:self action:@selector(newGroup)];
    self.moreThreads = [UIButton buttonWithType:UIButtonTypeCustom];
    self.moreThreads.frame = CGRectMake(0,0,self.view.bounds.size.width,52);
    [self.moreThreads setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
    [self.moreThreads addTarget:self action:@selector(loadOlderThreads) forControlEvents:UIControlEventTouchUpInside];
    if (!self.threads) self.threads = @[];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [IGTheme backgroundColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 72;
    [self.view addSubview:self.tableView];

    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(refreshDirect) forControlEvents:UIControlEventValueChanged];
    self.notesHeader = [[IGNotesHeader alloc] initWithFrame:CGRectMake(0,0,self.view.bounds.size.width,166)];
    self.tableView.tableHeaderView = self.notesHeader;
    self.visibleThreads = self.threads;
    self.pinAccount = [IGSession sharedSession].accountGeneration;
    self.pins = [[IGSession sharedSession] localIDs:@"IGPinnedThreads"];
    [self.tableView addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(pinThread:)]];
    __weak typeof(self) owner = self;
    self.notesHeader.filter = ^(NSString *query) {
        owner.chatQuery = query;
        [owner filterThreads];
    };
    [self.tableView addSubview:self.refreshControl];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 220, MAX(10, self.view.bounds.size.width - 40), 60)];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.textColor = [IGTheme textSecondaryColor];
    self.statusLabel.font = [IGTheme bodyFont];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.statusLabel.text = @"Загружаю сообщения…";
    [self.view addSubview:self.statusLabel];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.paused = NO;
    [self.notesHeader refreshIfNeeded];
    [self reload];
}
- (void)refreshDirect {
    [self.notesHeader refresh];
    [self reload];
}
- (void)pinThread:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || self.pinAccount != [IGSession sharedSession].accountGeneration) return;
    NSIndexPath *path = [self.tableView indexPathForRowAtPoint:[gesture locationInView:self.tableView]];
    if (!path || (NSUInteger)path.row >= self.visibleThreads.count) return;
    IGDirectThread *thread = self.visibleThreads[path.row];
    NSMutableArray *pins = [self.pins mutableCopy];
    if ([pins containsObject:thread.threadId]) [pins removeObject:thread.threadId];
    else [pins insertObject:thread.threadId atIndex:0];
    if ([[IGSession sharedSession] saveLocalIDs:pins key:@"IGPinnedThreads"]) {
        self.pins = pins;
        [self filterThreads];
    }
}
- (void)filterThreads {
    NSMutableArray *rows = [NSMutableArray array];
    for (IGDirectThread *thread in self.threads) {
        NSMutableString *names = [NSMutableString stringWithString:thread.title ?: @""];
        for (IGUser *user in thread.participants) [names appendFormat:@" %@ %@",user.username ?: @"",user.fullName ?: @""];
        if (!self.chatQuery.length || [names rangeOfString:self.chatQuery options:NSCaseInsensitiveSearch].location != NSNotFound)
            [rows addObject:thread];
    }
    for (NSString *key in self.pins.reverseObjectEnumerator) {
        NSUInteger index = [[rows valueForKey:@"threadId"] indexOfObject:key];
        if (index == NSNotFound) continue;
        IGDirectThread *thread = rows[index];
        [rows removeObjectAtIndex:index];
        [rows insertObject:thread atIndex:0];
    }
    self.visibleThreads = rows;
    self.statusLabel.hidden = rows.count > 0;
    if (!rows.count) self.statusLabel.text = self.chatQuery.length ? @"Совпадений нет" : @"Сообщений пока нет";
    [self.tableView reloadData];
}

- (void)didMoveToParentViewController:(UIViewController *)parent {
    [super didMoveToParentViewController:parent];
    if (parent && !self.polling) {
        self.polling = YES;
        [self pollInbox];
    }
}

- (void)pollInbox {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 45 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        typeof(self) controller = weakSelf;
        if (!controller.parentViewController) { controller.polling = NO; return; }
        if (!controller.paused && controller.isViewLoaded && controller.view.window &&
            [UIApplication sharedApplication].applicationState == UIApplicationStateActive && [IGSession sharedSession].isLoggedIn)
            [controller reload];
        [controller pollInbox];
    });
}

- (void)newGroup {
    [self.navigationController pushViewController:[IGGroupComposer new] animated:YES];
}
- (void)reload { [self requestThreads:nil]; }
- (void)loadOlderThreads {
    if (self.olderCursor.length) [self requestThreads:self.olderCursor];
}
- (void)scrollViewDidScroll:(UIScrollView *)scroll {
    if (!self.paused && scroll.dragging && scroll.contentOffset.y > 0 &&
        scroll.contentOffset.y + scroll.bounds.size.height > scroll.contentSize.height-80) [self loadOlderThreads];
}
- (void)requestThreads:(NSString *)cursor {
    if (self.fetchingInbox) return;
    self.fetchingInbox = YES;
    NSString *viewer = [IGSession sharedSession].dsUserId;
    if (cursor.length) [self.moreThreads setTitle:@"Загрузка…" forState:UIControlStateNormal];
    [[IGAPIClient sharedClient] directInboxCursor:cursor completion:^(NSArray *threads, NSSet *unread, NSString *next, NSError *error) {
        self.fetchingInbox = NO;
        [self.refreshControl endRefreshing];
        if (![viewer isEqual:[IGSession sharedSession].dsUserId]) return;
        if (error) {
            if (cursor.length) {
                self.paused = YES;
                [self.moreThreads setTitle:@"Повторить загрузку" forState:UIControlStateNormal];
                return;
            }
            self.paused = ![error.domain isEqual:NSURLErrorDomain] && ![error.userInfo[IGErrorKindKey] isEqual:@"network"];
            self.statusLabel.text = IGLocalizedErrorText(error);
            self.statusLabel.hidden = self.threads.count > 0;
            return;
        }
        self.paused = NO;
        NSMutableArray *all = [NSMutableArray array];
        NSMutableSet *ids = [NSMutableSet set];
        NSArray *existing = cursor.length || self.paged ? self.threads : @[];
        for (NSArray *page in (cursor.length ? @[existing,threads] : @[threads,existing])) {
            for (IGDirectThread *thread in page) {
                if ([ids containsObject:thread.threadId]) continue;
                [ids addObject:thread.threadId];
                [all addObject:thread];
            }
        }
        NSMutableSet *badges = [NSMutableSet setWithSet:self.unread ?: [NSSet set]];
        [badges intersectSet:ids];
        for (IGDirectThread *thread in threads) [badges removeObject:thread.threadId];
        [badges unionSet:unread];
        self.unread = badges;
        self.tabBarItem.badgeValue = badges.count ? @(badges.count).stringValue : nil;
        if (cursor.length || !self.paged) self.olderCursor = next;
        if (cursor.length) self.paged = YES;
        self.threads = all;
        [self.moreThreads setTitle:@"Загрузить ещё чаты" forState:UIControlStateNormal];
        self.tableView.tableFooterView = self.olderCursor.length ? self.moreThreads : nil;
        [self filterThreads];
    }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.visibleThreads.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseId = @"IGDirectCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseId];
        UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(12, 10, 52, 52)];
        avatar.tag = 401;
        avatar.layer.cornerRadius = 26;
        [cell.contentView addSubview:avatar];
        for (NSInteger i = 0; i < 2; i++) {
            UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(76, 14+22*i, tableView.bounds.size.width-96, 22)];
            label.tag = 402+i;
            label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            label.backgroundColor = [UIColor clearColor];
            [cell.contentView addSubview:label];
        }
    }
    IGDirectThread *thread = self.visibleThreads[indexPath.row];
    IGUser *peer = nil;
    for (IGUser *user in thread.participants)
        if (![user.pk isEqual:[IGSession sharedSession].dsUserId]) { peer = user; break; }
    IGChatImage((UIImageView *)[cell.contentView viewWithTag:401],peer.profilePicURL,120);
    UILabel *name = (UILabel *)[cell.contentView viewWithTag:402];
    UILabel *preview = (UILabel *)[cell.contentView viewWithTag:403];
    BOOL unread = [self.unread containsObject:thread.threadId];
    name.text = thread.title.length ? thread.title : @"Диалог";
    if ([self.pins containsObject:thread.threadId]) name.text = [@"★ " stringByAppendingString:name.text];
    name.textColor = [IGTheme textPrimaryColor];
    name.font = unread ? [UIFont boldSystemFontOfSize:16] : [UIFont systemFontOfSize:16];
    preview.text = thread.lastText;
    preview.textColor = unread ? [IGTheme textPrimaryColor] : [IGTheme textSecondaryColor];
    preview.font = [UIFont systemFontOfSize:14];
    cell.backgroundColor = [IGTheme backgroundColor];
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0,0,10,10)];
    dot.backgroundColor = [IGTheme accentColor];
    dot.layer.cornerRadius = 5;
    cell.accessoryView = unread ? dot : nil;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    IGDirectThread *thread = self.visibleThreads[indexPath.row];
    IGDirectThreadViewController *threadVC = [[IGDirectThreadViewController alloc] initWithThreadId:thread.threadId title:thread.title participants:thread.participants];
    [self.navigationController pushViewController:threadVC animated:YES];
}

@end

#pragma mark - thread

@interface IGDirectThreadViewController () <UITableViewDataSource, UITableViewDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, UIActionSheetDelegate>
@property (nonatomic, copy) NSString *threadId;
@property (nonatomic, copy) NSString *threadTitle;
@property (nonatomic, copy) NSArray *participants;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UITextField *inputField;
@property (nonatomic, strong) UIView *inputBar;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSArray *messages;
@property (nonatomic, strong) NSTimer *messageTimer;
@property (nonatomic) BOOL fetchingMessages;
@property (nonatomic) BOOL reloadPending;
@property (nonatomic, strong) IGChatItem *selectedItem;
@property (nonatomic, strong) IGChatItem *replyTarget;
@property (nonatomic, strong) UIButton *replyButton;
@property (nonatomic, strong) UIActionSheet *sheet;
@property (nonatomic, strong) IGPhotoPicker *photoPicker;
@property (nonatomic) BOOL uploading;
@property (nonatomic, copy) NSString *attachmentError;
@property (nonatomic) BOOL sending;
@end

@implementation IGDirectThreadViewController

- (instancetype)initWithThreadId:(NSString *)threadId title:(NSString *)title participants:(NSArray *)participants {
    self = [super init];
    if (self) {
        if ([self respondsToSelector:@selector(setHidesBottomBarWhenPushed:)]) self.hidesBottomBarWhenPushed = YES;
        _threadId = [threadId copy];
        _threadTitle = [title copy];
        NSMutableArray *others = [NSMutableArray array];
        for (IGUser *user in participants)
            if (![user.pk isEqual:[IGSession sharedSession].dsUserId]) [others addObject:user];
        _participants = [others copy];
        _messages = @[];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [self.threadTitle length] > 0 ? self.threadTitle : @"Диалог";
    if (self.participants.count) {
        UIButton *name = [UIButton buttonWithType:UIButtonTypeCustom];
        name.frame = CGRectMake(0, 0, 180, 44);
        name.titleLabel.font = [UIFont boldSystemFontOfSize:16];
        name.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [name setTitleColor:self.navigationController.navigationBar.titleTextAttributes[NSForegroundColorAttributeName] ?: [IGTheme textPrimaryColor] forState:UIControlStateNormal];
        [name setTitle:[self.title stringByAppendingString:@" ›"] forState:UIControlStateNormal];
        [name addTarget:self action:@selector(showParticipants) forControlEvents:UIControlEventTouchUpInside];
        self.navigationItem.titleView = name;
    }
    self.view.backgroundColor = [IGTheme backgroundColor];

    CGFloat inputHeight = 52;
    self.tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, self.view.bounds.size.height - inputHeight)
                                                  style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = [IGTheme backgroundColor];
    [self.view addSubview:self.tableView];

    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, self.view.bounds.size.height - inputHeight, self.view.bounds.size.width, inputHeight)];
    self.inputBar = bar;
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    bar.backgroundColor = [IGTheme surfaceColor];
    UIView *topHairline = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 1)];
    topHairline.backgroundColor = [IGTheme borderColor];
    topHairline.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [bar addSubview:topHairline];
    [self.view addSubview:bar];
    self.replyButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.replyButton.backgroundColor = [IGTheme surfaceColor];
    [self.replyButton setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
    self.replyButton.titleLabel.font = [UIFont systemFontOfSize:13];
    self.replyButton.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.replyButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    [self.replyButton addTarget:self action:@selector(cancelReply) forControlEvents:UIControlEventTouchUpInside];
    self.replyButton.hidden = YES;
    [self.view addSubview:self.replyButton];

    self.inputField = [[UITextField alloc] initWithFrame:CGRectMake(48, 8, MAX(10, self.view.bounds.size.width - 156), 36)];
    self.inputField.placeholder = @"Сообщение…";
    UIScrollView *emoji = [[UIScrollView alloc] initWithFrame:CGRectMake(0,0,self.view.bounds.size.width,44)];
    emoji.backgroundColor = [IGTheme surfaceColor];
    CGFloat x = 4;
    for (NSString *symbol in @[@"❤️",@"😂",@"😍",@"🔥",@"👍",@"😢",@"👏",@"😘",@"😎",@"🙏",@"😁",@"😮"]) {
        UIButton *key = [UIButton buttonWithType:UIButtonTypeCustom];
        key.frame = CGRectMake(x,0,44,44);
        key.titleLabel.font = [UIFont systemFontOfSize:23];
        [key setTitle:symbol forState:UIControlStateNormal];
        [key addTarget:self action:@selector(insertEmoji:) forControlEvents:UIControlEventTouchUpInside];
        [emoji addSubview:key];
        x += 44;
    }
    emoji.contentSize = CGSizeMake(x+4,44);
    self.inputField.inputAccessoryView = emoji;
    self.inputField.borderStyle = UITextBorderStyleNone;
    self.inputField.backgroundColor = [IGTheme backgroundColor];
    self.inputField.layer.borderWidth = 1;
    self.inputField.layer.borderColor = [IGTheme borderColor].CGColor;
    self.inputField.layer.cornerRadius = 18;
    self.inputField.clipsToBounds = YES;
    [IGTheme configureTextField:self.inputField];
    UIView *inputPadding = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 36)];
    self.inputField.leftView = inputPadding;
    self.inputField.leftViewMode = UITextFieldViewModeAlways;
    self.inputField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.inputField.returnKeyType = UIReturnKeySend;
    [self.inputField addTarget:self action:@selector(sendTapped) forControlEvents:UIControlEventEditingDidEndOnExit];
    UIButton *photoButton = [UIButton buttonWithType:UIButtonTypeCustom];
    photoButton.frame = CGRectMake(8, 8, 36, 36);
    [photoButton setTitle:@"+" forState:UIControlStateNormal];
    [photoButton setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
    photoButton.titleLabel.font = [UIFont systemFontOfSize:28];
    [photoButton addTarget:self action:@selector(photoButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:photoButton];
    [bar addSubview:self.inputField];

    UIButton *sendButton = [UIButton buttonWithType:UIButtonTypeCustom];
    sendButton.frame = CGRectMake(self.view.bounds.size.width - 88, 8, 76, 36);
    sendButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [sendButton setTitle:@"Отправить" forState:UIControlStateNormal];
    [sendButton setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
    sendButton.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [sendButton addTarget:self action:@selector(sendTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:sendButton];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 100, MAX(10, self.view.bounds.size.width - 40), 60)];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.textColor = [IGTheme textSecondaryColor];
    self.statusLabel.font = [IGTheme bodyFont];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.statusLabel.text = @"Загружаю диалог…";
    [self.view addSubview:self.statusLabel];

}


- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillShow:) name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
    [self.messageTimer invalidate];
    self.messageTimer = [NSTimer scheduledTimerWithTimeInterval:30 target:self selector:@selector(pollChat:) userInfo:nil repeats:YES];
    [self reloadMessages];
}

- (void)pollChat:(NSTimer *)timer {
    if (!self.fetchingMessages && self.view.window && [UIApplication sharedApplication].applicationState == UIApplicationStateActive)
        [self reloadMessages];
}

- (void)viewWillDisappear:(BOOL)animated {
    self.sheet.delegate = nil;
    [self.sheet dismissWithClickedButtonIndex:self.sheet.cancelButtonIndex animated:NO];
    self.sheet = nil;
    [self.messageTimer invalidate];
    self.messageTimer = nil;
    self.reloadPending = NO;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [super viewWillDisappear:animated];
}

- (void)layoutInputBarWithKeyboardHeight:(CGFloat)keyboardHeight {
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    CGFloat barHeight = 52;
    CGFloat barY = height - barHeight - keyboardHeight;
    self.inputBar.frame = CGRectMake(0, barY, width, barHeight);
    self.replyButton.frame = CGRectMake(0, barY - 36, width, 36);
    self.tableView.frame = CGRectMake(0, 0, width, MAX(0,barY - (self.replyTarget ? 36 : 0)));
}

- (void)keyboardWillShow:(NSNotification *)notification {
    NSDictionary *info = notification.userInfo;
    NSValue *frameValue = info[UIKeyboardFrameEndUserInfoKey];
    CGFloat kbHeight = frameValue.CGRectValue.size.height;
    NSNumber *duration = info[UIKeyboardAnimationDurationUserInfoKey];
    [UIView animateWithDuration:[duration doubleValue] animations:^{
        [self layoutInputBarWithKeyboardHeight:kbHeight];
    }];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    NSDictionary *info = notification.userInfo;
    NSNumber *duration = info[UIKeyboardAnimationDurationUserInfoKey];
    [UIView animateWithDuration:[duration doubleValue] animations:^{
        [self layoutInputBarWithKeyboardHeight:0];
    }];
}

- (void)reloadMessages {
    if (!self.messageTimer) return;
    if (self.fetchingMessages) { self.reloadPending = YES; return; }
    self.fetchingMessages = YES;
    [[IGAPIClient sharedClient] directItems:self.threadId completion:^(NSArray *messages, NSError *error) {
        self.fetchingMessages = NO;
        BOOL pending = self.reloadPending;
        self.reloadPending = NO;
        if (!self.messageTimer) return;
        if (error) {
            if (![error.domain isEqualToString:NSURLErrorDomain] &&
                ![error.userInfo[IGErrorKindKey] isEqualToString:@"network"]) [self.messageTimer invalidate];
            self.statusLabel.text = IGLocalizedErrorText(error);
            self.statusLabel.hidden = NO;
            return;
        }
        BOOL followBottom = !self.messages.count ||
            self.tableView.contentSize.height - self.tableView.contentOffset.y - self.tableView.bounds.size.height <= 80;
        self.messages = messages ?: @[];
        if (!self.uploading) {
            self.statusLabel.hidden = [self.messages count] > 0;
            if ([self.messages count] == 0) self.statusLabel.text = @"Сообщений пока нет";
        }
        [self.tableView reloadData];
        if (followBottom && [self.messages count] > 0) {
            NSIndexPath *last = [NSIndexPath indexPathForRow:[self.messages count] - 1 inSection:0];
            [self.tableView scrollToRowAtIndexPath:last atScrollPosition:UITableViewScrollPositionBottom animated:NO];
        }
        if (pending) [self reloadMessages];
    }];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self showAttachmentError];
}

- (UIImage *)resizedImageForDirect:(UIImage *)image {
    CGSize size = image.size;
    CGFloat maxSide = 1080;
    if (MAX(size.width, size.height) <= maxSide) return image;
    CGFloat scale = maxSide / MAX(size.width, size.height);
    CGSize newSize = CGSizeMake(floor(size.width * scale), floor(size.height * scale));
    UIGraphicsBeginImageContext(newSize);
    [image drawInRect:CGRectMake(0, 0, newSize.width, newSize.height)];
    UIImage *resized = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return resized;
}

- (void)photoButtonTapped {
    if (self.uploading || self.sheet) return;
    if (self.replyTarget) {
        self.statusLabel.hidden = NO;
        self.statusLabel.text = @"Отмените ответ, чтобы добавить вложение";
        return;
    }
    [self.inputField resignFirstResponder];
    self.sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:@"Отмена"
        destructiveButtonTitle:nil otherButtonTitles:@"Фото или видео", @"Голосовое сообщение", nil];
    self.sheet.tag = 1;
    [self.sheet showInView:self.view];
}

- (void)pickMedia {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
        self.statusLabel.hidden = NO;
        self.statusLabel.text = @"Фото недоступны на этом устройстве";
        return;
    }
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    NSArray *types = [UIImagePickerController availableMediaTypesForSourceType:picker.sourceType];
    if ([types containsObject:@"public.movie"]) picker.mediaTypes = @[@"public.image", @"public.movie"];
    picker.delegate = self;
    self.photoPicker = [IGPhotoPicker new];
    [self.photoPicker present:picker from:self];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    NSURL *movie = info[UIImagePickerControllerMediaURL];
    if (movie) {
        self.uploading = YES;
        self.statusLabel.hidden = NO;
        self.statusLabel.text = @"Подготовка видео…";
        [IGDirectMedia sendMovie:movie thread:self.threadId completion:^(NSError *error) {
            [self attachmentFinished:error];
        }];
        [self.photoPicker dismiss:picker];
        return;
    }
    [self.photoPicker dismiss:picker];
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    if (!image) return;
    NSData *data = UIImageJPEGRepresentation([self resizedImageForDirect:image], 0.85);
    if (!data) return;
    self.statusLabel.hidden = NO;
    self.statusLabel.text = @"Отправляю фото…";
    self.uploading = YES;
    [[IGAPIClient sharedClient] sendDirectPhotoData:data threadId:self.threadId completion:^(NSError *error) {
        [self attachmentFinished:error];
    }];
}

- (void)attachmentFinished:(NSError *)error {
    self.uploading = NO;
    self.statusLabel.hidden = YES;
    if (error) {
        self.attachmentError = [error.domain isEqual:@"IGDirectMedia"] ? error.localizedDescription : IGLocalizedErrorText(error);
        [self showAttachmentError];
    } else [self reloadMessages];
}

- (void)showAttachmentError {
    if (!self.attachmentError.length || !self.messageTimer || !self.view.window || self.presentedViewController) return;
    [[[UIAlertView alloc] initWithTitle:@"Не удалось отправить" message:self.attachmentError delegate:nil
                      cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
    self.attachmentError = nil;
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [self.photoPicker dismiss:picker];
}

- (void)sendTapped {
    NSString *text = [self.inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([text length] == 0 || self.sending) return;
    self.sending = YES;
    self.inputField.enabled = NO;
    void (^done)(NSError *) = ^(NSError *error) {
        self.sending = NO;
        self.inputField.enabled = YES;
        if (error) {
            self.statusLabel.hidden = NO;
            self.statusLabel.text = IGLocalizedErrorText(error);
            return;
        }
        self.inputField.text = @"";
        [self cancelReply];
        [self reloadMessages];
    };
    if (self.replyTarget) [[IGAPIClient sharedClient] directAction:self.replyTarget thread:self.threadId reply:text completion:done];
    else [[IGAPIClient sharedClient] sendDirectText:text threadId:self.threadId completion:done];
}

- (void)cancelReply {
    if (self.sending) return;
    self.replyTarget = nil;
    self.replyButton.hidden = YES;
    [self layoutInputBarWithKeyboardHeight:self.view.bounds.size.height - CGRectGetMaxY(self.inputBar.frame)];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if (self.sheet || self.sending) return;
    IGChatItem *item = self.messages[indexPath.row];
    if (item.sharedProfile) { [self openProfile:item.sharedProfile]; return; }
    if (item.attachment) {
        [self.inputField resignFirstResponder];
        IGDirectAttachment *attachment = item.attachment;
        IGAttachmentViewer *viewer = [[IGAttachmentViewer alloc] initWithAttachment:attachment];
        [self presentViewController:viewer animated:YES completion:nil];
        if (attachment.postID.length && !attachment.media.videoURL.length && !attachment.media.carouselItems.count) {
            __weak IGAttachmentViewer *weakViewer = viewer;
            [[IGAPIClient sharedClient] resolveSharedPost:attachment.postID completion:^(IGMedia *media) {
                [weakViewer showResolvedPost:media];
            }];
        }
        return;
    }
    if (!item.messageId.length) return;
    self.selectedItem = item;
    [self.inputField resignFirstResponder];
    self.sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil
        destructiveButtonTitle:nil otherButtonTitles:@"Ответить", item.ownEmoji.length ? @"Убрать реакцию" : @"❤️ Нравится", nil];
    if (item.playURL) [self.sheet addButtonWithTitle:@"Воспроизвести"];
    self.sheet.cancelButtonIndex = [self.sheet addButtonWithTitle:@"Отмена"];
    [self.sheet showInView:self.view];
}

- (void)insertEmoji:(UIButton *)button { [self.inputField insertText:button.currentTitle]; }

- (void)openProfile:(IGUser *)user {
    [self.inputField resignFirstResponder];
    IGProfileViewController *profile = [[IGProfileViewController alloc] initWithUserId:user.pk username:user.username];
    [self.navigationController pushViewController:profile animated:YES];
}

- (void)showParticipants {
    if (self.sheet || !self.participants.count) return;
    if (self.participants.count == 1) { [self openProfile:self.participants[0]]; return; }
    [self.inputField resignFirstResponder];
    self.sheet = [[UIActionSheet alloc] initWithTitle:@"Участники" delegate:self cancelButtonTitle:nil
        destructiveButtonTitle:nil otherButtonTitles:nil];
    self.sheet.tag = 2;
    for (IGUser *user in self.participants)
        [self.sheet addButtonWithTitle:user.username.length ? [@"@" stringByAppendingString:user.username] : user.pk];
    self.sheet.cancelButtonIndex = [self.sheet addButtonWithTitle:@"Отмена"];
    [self.sheet showInView:self.view];
}

- (void)actionSheet:(UIActionSheet *)sheet didDismissWithButtonIndex:(NSInteger)index {
    self.sheet = nil;
    IGChatItem *item = self.selectedItem;
    self.selectedItem = nil;
    if (index < 0 || index == sheet.cancelButtonIndex || !self.messageTimer) return;
    if (sheet.tag == 2) {
        if ((NSUInteger)index < self.participants.count) [self openProfile:self.participants[index]];
        return;
    }
    if (sheet.tag == 1) {
        if (index == 0) [self pickMedia];
        else {
            __weak typeof(self) weakSelf = self;
            IGDirectMedia *voice = [[IGDirectMedia alloc] init];
            voice.thread = self.threadId;
            voice.finished = ^(NSError *error) { [weakSelf attachmentFinished:error]; };
            [self presentViewController:voice animated:YES completion:nil];
        }
    } else if (index == 0) {
        self.replyTarget = item;
        [self.replyButton setTitle:[NSString stringWithFormat:@"×  Ответ: %@",item.text.length ? item.text : item.displayText]
                        forState:UIControlStateNormal];
        self.replyButton.hidden = NO;
        [self layoutInputBarWithKeyboardHeight:0];
        [self.inputField becomeFirstResponder];
    } else if (index == 1) {
        [[IGAPIClient sharedClient] directAction:item thread:self.threadId reply:nil completion:^(NSError *error) {
            if (error) { self.statusLabel.hidden = NO; self.statusLabel.text = IGLocalizedErrorText(error); }
            else [self reloadMessages];
        }];
    } else if (item.playURL) {
        NSURL *remote = IGWarpMediaURL(item.playURL);
        if (!remote) return;
        MPMoviePlayerViewController *player = [[MPMoviePlayerViewController alloc] initWithContentURL:remote];
        [self presentMoviePlayerViewControllerAnimated:player];
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.messages count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseId = @"IGMessageCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseId];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UILabel *label = [[UILabel alloc] init];
        label.tag = 300;
        for (NSInteger i=301; i<=302; i++) {
            UIImageView *image = [[UIImageView alloc] init];
            image.tag = i;
            image.layer.cornerRadius = 16;
            [cell.contentView addSubview:image];
        }
        label.numberOfLines = 0;
        label.font = [UIFont systemFontOfSize:15];
        [cell.contentView addSubview:label];
    }
    IGDirectMessage *message = self.messages[indexPath.row];
    cell.backgroundColor = [IGTheme backgroundColor];
    UILabel *label = (UILabel *)[cell.contentView viewWithTag:300];
    BOOL mine = [message.userPk isEqualToString:[IGSession sharedSession].dsUserId];
    CGFloat width = tableView.bounds.size.width;
    CGFloat rowHeight = [self tableView:tableView heightForRowAtIndexPath:indexPath];
    NSString *displayText = ((IGChatItem *)message).displayText;
    CGFloat bubbleW = [self bubbleWidthForText:displayText tableWidth:width];
    label.layer.cornerRadius = 14;
    label.clipsToBounds = YES;
    label.backgroundColor = mine ? [IGTheme accentColor] : [IGTheme surfaceColor];
    label.textColor = mine ? [UIColor whiteColor] : [IGTheme textPrimaryColor];
    UIImageView *avatar = (UIImageView *)[cell.contentView viewWithTag:301];
    avatar.hidden = mine;
    avatar.frame = CGRectMake(8,rowHeight-38,32,32);
    IGUser *sender = nil;
    for (IGUser *user in self.participants) if ([user.pk isEqual:message.userPk]) { sender = user; break; }
    NSString *senderAvatar = [(IGChatItem *)message senderAvatar];
    IGChatImage(avatar,senderAvatar.length ? senderAvatar : sender.profilePicURL,80);
    UIImageView *preview = (UIImageView *)[cell.contentView viewWithTag:302];
    NSString *url = ChatPreview((IGChatItem *)message);
    preview.hidden = !url.length;
    CGFloat cover = url.length ? 200 : 0;
    if (cover) bubbleW = MIN(width*0.7,260);
    CGFloat left = mine ? width-bubbleW-12 : 48;
    preview.frame = CGRectMake(left,4,bubbleW,cover);
    IGChatImage(preview,url,480);
    label.frame = CGRectMake(left, cover+6, bubbleW, rowHeight-cover-12);
    label.textAlignment = NSTextAlignmentCenter;
    label.text = displayText;
    return cell;
}

- (CGFloat)bubbleWidthForText:(NSString *)text tableWidth:(CGFloat)width {
    CGSize size = [text sizeWithFont:[UIFont systemFontOfSize:15]
                   constrainedToSize:CGSizeMake(width * 0.7 - 48, CGFLOAT_MAX)
                       lineBreakMode:NSLineBreakByWordWrapping];
    return MIN(width * 0.7, size.width + 24);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    IGChatItem *message = self.messages[indexPath.row];
    NSString *text = message.displayText;
    CGFloat labelWidth = [self bubbleWidthForText:text tableWidth:tableView.bounds.size.width] - 24;
    CGSize size = [text sizeWithFont:[UIFont systemFontOfSize:15]
                   constrainedToSize:CGSizeMake(labelWidth, CGFLOAT_MAX)
                       lineBreakMode:NSLineBreakByWordWrapping];
    return MAX(44, size.height + 26) + (ChatPreview(message).length ? 200 : 0);
}

@end
