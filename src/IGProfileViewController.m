#import "IGProfileViewController.h"
#import "IGPhotoPicker.h"
#import "IGStoryEditor.h"
#import "IGAPIClient.h"
#import "IGProfileAPI.h"
#import "IGErrorText.h"
#import "IGImageLoader.h"
#import "IGModels.h"
#import "IGSession.h"
#import "IGTheme.h"
#import "IGMediaDetailViewController.h"
#import "IGUserListViewController.h"
#import "IGSettingsViewController.h"
#import "IGStoryViewerViewController.h"
#import "IGCloseFriendsViewController.h"

#import "IGDirectViewControllers.h"
enum { IGPostPhoto = 1, IGAvatarPhoto, IGStoryPhoto, IGBioEdit, IGEditMenu, IGCreateMenu };

@interface IGProfileViewController () <UICollectionViewDataSource, UICollectionViewDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) IGPhotoPicker *photoPicker;
@property (nonatomic, strong) UIPopoverController *sharePopover;
@property (nonatomic, strong) UIButton *editButton;
@property (nonatomic, copy) NSArray *statButtons, *sections;
@property (nonatomic, strong) UIScrollView *highlightStrip;
@property (nonatomic) CGFloat gridWidth;
@property (nonatomic) NSUInteger account, gridRequest;
@property (nonatomic) NSInteger sectionIndex;
@property (nonatomic) BOOL ownerLayout;
@property (nonatomic, assign) NSInteger photoTarget;
@property (nonatomic, assign) BOOL saving;
@property (nonatomic, copy) NSString *userId;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, strong) IGUser *user;
@property (nonatomic, strong) NSMutableArray *medias;
@property (nonatomic, strong) NSArray *highlights;
@property (nonatomic, assign) BOOL highlightsLoaded;
@property (nonatomic, copy) NSString *nextMaxId;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *bioLabel;
@property (nonatomic, strong) UIView *profileHeader;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *followButton, *messageButton, *infoButton;
@property (nonatomic, strong) NSData *pendingPublishData;
@property (nonatomic, assign) NSInteger pendingPublishWidth;
@property (nonatomic, assign) NSInteger pendingPublishHeight;
@end

@implementation IGProfileViewController

- (instancetype)initWithUserId:(NSString *)userId username:(NSString *)username {
    self = [super init];
    if (self) {
        _userId = [userId copy];
        _username = [username copy];
        _medias = [NSMutableArray array];
        _account = [IGSession sharedSession].accountGeneration;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Профиль";
    self.navigationItem.titleView = [IGTheme titleViewWithText:self.username ?: @"Профиль"];
    self.view.backgroundColor = [IGTheme backgroundColor];
    CGFloat width = self.view.bounds.size.width;
    CGFloat contentWidth = MIN(width, 600);
    CGFloat contentX = (width - contentWidth) / 2.0;
    CGFloat baseX = contentX + 16;
    self.profileHeader = [[UIView alloc] initWithFrame:CGRectMake(0,0,width,200)];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateHeaderTheme:) name:IGThemeDidChangeNotification object:nil];
    CGFloat diameter = UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPhone ? 64 : 80;
    UIView *avatarRing = [IGTheme avatarRingViewWithSize:diameter];
    avatarRing.frame = CGRectMake(baseX, 10, diameter, diameter);
    avatarRing.autoresizingMask = UIViewAutoresizingFlexibleRightMargin;
    [self.profileHeader addSubview:avatarRing];
    avatarRing.userInteractionEnabled = YES;
    [avatarRing addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openProfileStory)]];
    self.avatarView = [[UIImageView alloc] initWithFrame:CGRectMake(2, 2, diameter-4, diameter-4)];
    [IGTheme configureAvatarImageView:self.avatarView];
    [avatarRing addSubview:self.avatarView];

    self.nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(contentX + 108, 16, MAX(10, contentWidth - 124), 24)];
    self.nameLabel.font = [IGTheme titleFont];
    self.nameLabel.textColor = [IGTheme textPrimaryColor];
    self.nameLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.nameLabel.text = self.username ?: @"";
    self.nameLabel.backgroundColor = [UIColor clearColor];
    [self.profileHeader addSubview:self.nameLabel];

    NSMutableArray *stats = [NSMutableArray array];
    for (NSString *title in @[@"постов",@"подписчиков",@"подписок"]) {
        UIButton *stat = [self profileButton:@"" action:@selector(countsTapped:)];
        stat.tag = stats.count;
        stat.backgroundColor = [UIColor clearColor];
        stat.contentEdgeInsets = UIEdgeInsetsMake(0,2,20,2);
        stat.titleLabel.font = [UIFont boldSystemFontOfSize:16];
        UILabel *caption = [[UILabel alloc] init];
        caption.tag = 101;
        caption.font = [UIFont systemFontOfSize:11];
        caption.adjustsFontSizeToFitWidth = YES;
        caption.textAlignment = NSTextAlignmentCenter;
        caption.backgroundColor = [UIColor clearColor];
        caption.textColor = [IGTheme textSecondaryColor];
        caption.text = title;
        [stat addSubview:caption];
        [stats addObject:stat];
    }
    self.statButtons = stats;
    self.bioLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.bioLabel.numberOfLines = 3;
    self.bioLabel.font = [IGTheme bodyFont];
    self.bioLabel.textColor = [IGTheme textPrimaryColor];
    self.bioLabel.backgroundColor = [UIColor clearColor];
    self.bioLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.profileHeader addSubview:self.bioLabel];
    [self installGridAtHeight:0];
    [self loadProfile];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)updateHeaderTheme:(NSNotification *)note {
    if (![self.profileHeader isDescendantOfView:self.view]) [IGTheme applyThemeToViewHierarchy:self.profileHeader];
}

- (UIButton *)profileButton:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.backgroundColor = [IGTheme surfaceColor];
    b.layer.cornerRadius = 7;
    b.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[IGTheme textPrimaryColor] forState:UIControlStateNormal];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.profileHeader addSubview:b];
    return b;
}

- (void)configureProfile {
    if (self.sections) return;
    self.ownerLayout = [self isCurrentOwner];
    if (self.ownerLayout) {
        UIBarButtonItem *create = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(createTapped)];
        UIBarButtonItem *star = [[UIBarButtonItem alloc] initWithTitle:@"★" style:UIBarButtonItemStylePlain target:self action:@selector(openFriends)];
        star.tintColor = [UIColor colorWithRed:.16 green:.82 blue:.39 alpha:1];
        star.accessibilityLabel = @"Близкие друзья";
        UIBarButtonItem *settings = [[UIBarButtonItem alloc] initWithTitle:@"⚙︎" style:UIBarButtonItemStylePlain target:self action:@selector(openSettings)];
        settings.accessibilityLabel = @"Настройки";
        self.navigationItem.rightBarButtonItems = @[settings,star,create];
        UIButton *account = [UIButton buttonWithType:UIButtonTypeCustom];
        account.frame = CGRectMake(0,0,128,44);
        account.titleLabel.font = [UIFont boldSystemFontOfSize:15];
        account.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [account setTitle:[NSString stringWithFormat:@"%@ ⌄",self.username ?: @"Профиль"] forState:UIControlStateNormal];
        [account setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [account addTarget:self action:@selector(accountsTapped) forControlEvents:UIControlEventTouchUpInside];
        if (self.navigationController.viewControllers.count == 1) {
            self.navigationItem.titleView = nil;
            self.navigationItem.title = @"";
            self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:account];
        } else self.navigationItem.titleView = account;
        self.editButton = [self profileButton:@"Изменить профиль" action:@selector(editTapped)];
    } else {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"•••" style:UIBarButtonItemStylePlain target:self action:@selector(copyProfile)];
        self.navigationItem.rightBarButtonItem.accessibilityLabel = @"Ссылка на профиль";
        self.followButton = [self profileButton:@"" action:@selector(toggleFollow)];
        self.messageButton = [self profileButton:@"Написать" action:@selector(openConversation)];
        self.infoButton = [self profileButton:@"⌄" action:@selector(showInfo)];
        self.infoButton.accessibilityLabel = @"Информация о профиле";
        [self refreshFollow];
    }
    NSArray *titles = self.ownerLayout ? @[@"Посты",@"Сохранённое",@"Архив"] : @[@"Посты",@"Reels",@"Отметки"];
    NSMutableArray *buttons = [NSMutableArray array];
    for (NSString *title in titles) {
        UIButton *b = [self profileButton:title action:@selector(selectSection:)];
        b.tag = buttons.count;
        b.backgroundColor = [UIColor clearColor];
        [b setTitleColor:[IGTheme textSecondaryColor] forState:UIControlStateNormal];
        [b setTitleColor:[IGTheme textPrimaryColor] forState:UIControlStateSelected];
        b.selected = b.tag == 0;
        [buttons addObject:b];
    }
    self.sections = buttons;
}

- (void)refreshFollow {
    NSString *title = self.user.following ? @"Подписки" : self.user.outgoingRequest ? @"Запрос отправлен" : @"Подписаться";
    self.followButton.enabled = self.user.followingKnown || self.user.outgoingRequest;
    if (!self.followButton.enabled) title = @"Статус неизвестен";
    [self.followButton setTitle:title forState:UIControlStateNormal];
    if (self.user.privateProfile) self.navigationItem.titleView = [IGTheme titleViewWithText:[@"🔒 " stringByAppendingString:self.username ?: @""]];
    for (UIButton *b in self.sections) b.enabled = ![self locked];
}

- (void)notice:(NSString *)message {
    [[[UIAlertView alloc] initWithTitle:self.username message:message delegate:nil cancelButtonTitle:@"ОК" otherButtonTitles:nil] show];
}
- (void)showInfo {
    [self notice:[NSString stringWithFormat:@"%@\n%@",self.user.privateProfile ? @"Закрытый профиль" : @"Открытый профиль",self.user.biography ?: @""]];
}
- (void)copyProfile {
    if (!self.username.length) return;
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://www.instagram.com/%@/",self.username]];
    if (!url) return;
    UIActivityViewController *actions = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
        self.sharePopover = [[UIPopoverController alloc] initWithContentViewController:actions];
        [self.sharePopover presentPopoverFromBarButtonItem:self.navigationItem.rightBarButtonItem permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
    } else [self presentViewController:actions animated:YES completion:nil];
}
- (void)openConversation {
    if (!self.messageButton.enabled || self.account != [IGSession sharedSession].accountGeneration || self.ownerLayout) return;
    self.messageButton.enabled = NO;
    [[IGAPIClient sharedClient] profileConversation:self.userId completion:^(NSString *tid, NSError *error) {
        self.messageButton.enabled = YES;
        if (self.account != [IGSession sharedSession].accountGeneration || self.navigationController.topViewController != self || !self.view.window) return;
        if (!tid.length) { [self notice:error ? @"Не удалось открыть Direct" : @"Личный диалог не найден"]; return; }
        IGDirectThreadViewController *chat = [[IGDirectThreadViewController alloc] initWithThreadId:tid title:self.username participants:@[self.user]];
        [self.navigationController pushViewController:chat animated:YES];
    }];
}

- (void)installGridAtHeight:(CGFloat)headerHeight {
    CGFloat width = self.view.bounds.size.width;
    CGFloat contentWidth = MIN(width, 600);
    CGFloat contentX = (width - contentWidth) / 2;
    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    layout.minimumInteritemSpacing = 2;
    layout.minimumLineSpacing = 2;
    self.collectionView = [[UICollectionView alloc] initWithFrame:self.view.bounds
                                             collectionViewLayout:layout];
    self.collectionView.alwaysBounceVertical = YES;
    [self.collectionView registerClass:[UICollectionReusableView class] forSupplementaryViewOfKind:UICollectionElementKindSectionHeader withReuseIdentifier:@"ProfileHeader"];
    self.collectionView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.collectionView.backgroundColor = [IGTheme backgroundColor];
    self.collectionView.dataSource = self;
    self.collectionView.delegate = self;
    [self.collectionView registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"IGGridCell"];
    [self.view addSubview:self.collectionView];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(contentX + 20, headerHeight + 24, MAX(10, contentWidth - 40), 60)];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.textColor = [IGTheme textSecondaryColor];
    self.statusLabel.font = [IGTheme bodyFont];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.statusLabel.text = @"Загружаю профиль…";
    [self.collectionView addSubview:self.statusLabel];

}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize size = self.view.bounds.size;
    CGFloat width = MIN(size.width, 600);
    CGFloat x = floor((size.width - width) / 2);
    CGFloat top = 0;
    if (self.profileHeader) {
        CGFloat diameter = self.avatarView.bounds.size.width+4;
        self.avatarView.superview.frame = CGRectMake(x+12,10,diameter,diameter);
        CGFloat column = (width-diameter-24)/3;
        for (UIButton *stat in self.statButtons) {
            stat.frame = CGRectMake(x+diameter+16+stat.tag*column,10+(diameter-52)/2,column,52);
            [stat viewWithTag:101].frame = CGRectMake(1,29,column-2,16);
        }
        CGFloat bioY = diameter+16;
        self.nameLabel.frame = CGRectMake(x+16,bioY,width-32,20);
        if (self.nameLabel.text.length) bioY += 22;
        CGFloat bioHeight = self.bioLabel.text.length ? ceil([self.bioLabel sizeThatFits:CGSizeMake(width-32,CGFLOAT_MAX)].height) : 0;
        self.bioLabel.frame = CGRectMake(x+16,bioY,width-32,bioHeight);
        CGFloat buttonsY = bioY + (bioHeight ? bioHeight+8 : 0);
        CGFloat half = (width-32)/2;
        self.editButton.frame = CGRectMake(x+12,buttonsY,width-24,38);
        self.followButton.frame = CGRectMake(x+12,buttonsY,half-21,38);
        self.messageButton.frame = CGRectMake(x+20+half-21,buttonsY,half-21,38);
        self.infoButton.frame = CGRectMake(x+width-48,buttonsY,36,38);
        top = buttonsY + (self.user ? 46 : 4);
        if (self.highlightStrip) {
            CGFloat stripHeight = self.highlightStrip.contentSize.height;
            self.highlightStrip.frame = CGRectMake(x,top,width,stripHeight);
            top += stripHeight;
        }
        for (UIButton *b in self.sections) b.frame = CGRectMake(x+b.tag*width/3,top,width/3,40);
        if (self.sections.count) top += 40;
        self.profileHeader.frame = CGRectMake(0,0,size.width,top);
    }
    self.collectionView.frame = self.view.bounds;
    self.statusLabel.frame = CGRectMake(x+20, top+16, width-40, 60);
    UICollectionViewFlowLayout *layout = (UICollectionViewFlowLayout *)self.collectionView.collectionViewLayout;
    if (self.gridWidth != size.width || layout.headerReferenceSize.height != top) {
        self.gridWidth = size.width;
        layout.headerReferenceSize = top ? CGSizeMake(size.width,top) : CGSizeZero;
        [self.collectionView.collectionViewLayout invalidateLayout];
    }
}

- (BOOL)locked {
    return ![self isCurrentOwner] && self.user.privateProfile && !self.user.following;
}

- (void)resetGrid {
    self.gridRequest++;
    self.loading = NO;
    self.nextMaxId = nil;
    [self.medias removeAllObjects];
    [self.collectionView reloadData];
    self.statusLabel.hidden = NO;
    self.statusLabel.text = [self locked] ? @"Закрытый профиль" : @"Загружаю…";
    [self loadMediasWithMaxId:@""];
}

- (void)selectSection:(UIButton *)sender {
    if (self.account != [IGSession sharedSession].accountGeneration || (self.ownerLayout && ![self isCurrentOwner])) return;
    if (sender.tag == self.sectionIndex && (self.loading || self.medias.count)) return;
    self.sectionIndex = sender.tag;
    for (UIButton *b in self.sections) b.selected = b == sender;
    [self resetGrid];
}

- (void)toggleFollow {
    if (!self.user || !self.followButton.enabled || self.account != [IGSession sharedSession].accountGeneration) return;
    BOOL target = !(self.user.following || self.user.outgoingRequest);
    self.followButton.enabled = NO;
    [[IGAPIClient sharedClient] followProfile:self.user following:target completion:^(NSError *error) {
        if (self.account != [IGSession sharedSession].accountGeneration) return;
        self.followButton.enabled = YES;
        if (error) { [self notice:@"Instagram не подтвердил подписку"]; return; }
        [self refreshFollow];
        if ([self locked]) {
            [self.highlightStrip removeFromSuperview];
            self.highlightStrip = nil;
            self.highlightsLoaded = NO;
            [self.view setNeedsLayout];
            [self resetGrid];
        } else if (self.user.privateProfile) {
            [self loadHighlights];
            [self resetGrid];
        }
    }];
}

- (void)countsTapped:(UIButton *)sender {
    NSString *ownerId = self.user.pk;
    if (!ownerId.length || [self locked]) return;
    if (sender.tag == 0) {
        [self selectSection:self.sections[0]];
        CGFloat maxY = MAX(0,self.collectionView.contentSize.height-self.collectionView.bounds.size.height);
        [self.collectionView setContentOffset:CGPointMake(0,MIN(maxY,self.profileHeader.bounds.size.height-40)) animated:YES];
        return;
    }
    BOOL followingList = sender.tag == 2;
    IGUserListViewController *list = [[IGUserListViewController alloc] initWithUserId:ownerId followingList:followingList];
    [self.navigationController pushViewController:list animated:YES];
}

- (UIImage *)resizedImageForUpload:(UIImage *)image {
    CGSize size = image.size;
    if (self.photoTarget == IGStoryPhoto) {
        CGFloat fit = MIN(720 / size.width, 1280 / size.height);
        CGFloat w = size.width * fit, h = size.height * fit;
        UIGraphicsBeginImageContext(CGSizeMake(720, 1280));
        [[UIColor blackColor] setFill];
        UIRectFill(CGRectMake(0, 0, 720, 1280));
        [image drawInRect:CGRectMake((720-w)/2, (1280-h)/2, w, h)];
        UIImage *story = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        return story;
    }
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

- (BOOL)isCurrentOwner {
    return self.account == [IGSession sharedSession].accountGeneration && self.userId.length && [self.userId isEqualToString:[IGSession sharedSession].dsUserId] &&
        (!self.user || [self.user.pk isEqualToString:self.userId]);
}

- (void)createTapped {
    if (![self isCurrentOwner] || self.saving) return;
    UIAlertView *menu = [[UIAlertView alloc] initWithTitle:@"Создать" message:nil delegate:self cancelButtonTitle:@"Отмена" otherButtonTitles:@"Публикация",@"История",nil];
    menu.tag = IGCreateMenu;
    [menu show];
}

- (void)editTapped {
    if (![self isCurrentOwner] || self.saving) return;
    UIAlertView *menu = [[UIAlertView alloc] initWithTitle:@"Изменить профиль" message:nil delegate:self cancelButtonTitle:@"Отмена" otherButtonTitles:@"Изменить описание",@"Сменить фото профиля",nil];
    menu.tag = IGEditMenu;
    [menu show];
}

- (void)openFriends {
    if ([self isCurrentOwner]) [self.navigationController pushViewController:[[IGCloseFriendsViewController alloc] init] animated:YES];
}

- (void)accountsTapped {
    if ([self isCurrentOwner]) [[NSNotificationCenter defaultCenter] postNotificationName:@"IGShowAccounts" object:nil];
}

- (void)addStory { [self pickPhotoFor:IGStoryPhoto]; }

- (void)publishTapped {
    [self pickPhotoFor:IGPostPhoto];
}

- (void)pickPhotoFor:(NSInteger)target {
    if (![self isCurrentOwner] || self.saving) return;
    self.photoTarget = target;
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
        self.statusLabel.hidden = NO;
        self.statusLabel.text = @"Фото недоступны на этом устройстве";
        return;
    }
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.allowsEditing = target == IGAvatarPhoto;
    picker.delegate = self;
    self.photoPicker = [IGPhotoPicker new];
    [self.photoPicker present:picker from:self];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *image = info[UIImagePickerControllerEditedImage] ?: info[UIImagePickerControllerOriginalImage];
    UIImage *resized = image ? [self resizedImageForUpload:image] : nil;
    [self.photoPicker dismiss:picker completion:^{
        if (!resized || ![self isCurrentOwner] || !self.view.window) return;
        if (self.photoTarget == IGAvatarPhoto) { [self confirmImage:resized]; return; }
        IGStoryEditor *editor = [IGStoryEditor new];
        editor.original = resized;
        editor.story = self.photoTarget == IGStoryPhoto;
        __weak typeof(self) weakSelf = self;
        editor.finished = ^(UIImage *output) { [weakSelf confirmImage:output]; };
        [self presentViewController:[[UINavigationController alloc] initWithRootViewController:editor] animated:YES completion:nil];
    }];
}

- (void)confirmImage:(UIImage *)resized {
    if (!resized || ![self isCurrentOwner] || !self.view.window) return;
    self.pendingPublishData = UIImageJPEGRepresentation(resized, 0.85);
    self.pendingPublishWidth = (NSInteger)floor(resized.size.width);
    self.pendingPublishHeight = (NSInteger)floor(resized.size.height);
    if (self.photoTarget != IGPostPhoto) {
        BOOL story = self.photoTarget == IGStoryPhoto;
        UIAlertView *confirm = [[UIAlertView alloc] initWithTitle:story ? @"Опубликовать в истории?" : @"Сменить фото профиля?"
            message:self.user.username delegate:self cancelButtonTitle:@"Отмена"
            otherButtonTitles:story ? @"Опубликовать" : @"Сохранить", nil];
        confirm.tag = self.photoTarget;
        [confirm show];
        return;
    }
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Новая публикация"
                                                    message:@"Подпись (необязательно)"
                                                   delegate:self
                                          cancelButtonTitle:@"Отмена"
                                          otherButtonTitles:@"Опубликовать", nil];
    alert.alertViewStyle = UIAlertViewStylePlainTextInput;
    alert.tag = IGPostPhoto;
    [alert show];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [self.photoPicker dismiss:picker];
}

- (void)profileSaveFinished:(NSError *)error story:(BOOL)story {
    self.saving = NO;
    if (![self isCurrentOwner]) return;
    if (!error && !story) {
        [[IGAPIClient sharedClient] fetchUserById:self.userId completion:^(IGUser *user, NSError *failure) {
            if (!failure && user && [self isCurrentOwner]) [self applyUser:user];
        }];
    }
    [[[UIAlertView alloc] initWithTitle:error ? IGLocalizedErrorText(error) : (story ? @"История опубликована" : @"Сохранено")
        message:nil delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
}

- (void)alertView:(UIAlertView *)alertView didDismissWithButtonIndex:(NSInteger)buttonIndex {
    if (buttonIndex == alertView.cancelButtonIndex || buttonIndex < 1 || ![self isCurrentOwner] || self.saving) {
        self.pendingPublishData = nil;
        return;
    }
    if (alertView.tag == IGCreateMenu) {
        if (buttonIndex == 1) [self publishTapped];
        if (buttonIndex == 2) [self addStory];
        return;
    }
    if (alertView.tag == IGEditMenu) {
        if (buttonIndex == 1 && self.user) {
            UIAlertView *edit = [[UIAlertView alloc] initWithTitle:@"О себе" message:nil delegate:self
                cancelButtonTitle:@"Отмена" otherButtonTitles:@"Сохранить", nil];
            edit.tag = IGBioEdit;
            edit.alertViewStyle = UIAlertViewStylePlainTextInput;
            [edit textFieldAtIndex:0].text = self.user.biography;
            [edit show];
        } else if (buttonIndex == 2) [self pickPhotoFor:IGAvatarPhoto];
        return;
    }
    if (buttonIndex != 1) return;
    if (alertView.tag == IGBioEdit) {
        NSString *bio = [alertView textFieldAtIndex:0].text;
        if (![bio stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length ||
            [bio isEqualToString:self.user.biography]) return;
        self.saving = YES;
        [[IGAPIClient sharedClient] updateProfileBiography:bio completion:^(NSError *error) {
            [self profileSaveFinished:error story:NO];
        }];
        return;
    }
    if (alertView.tag != self.photoTarget) return;
    NSData *data = self.pendingPublishData;
    NSInteger width = self.pendingPublishWidth;
    NSInteger height = self.pendingPublishHeight;
    self.pendingPublishData = nil;
    if (!data) return;
    if (alertView.tag == IGAvatarPhoto || alertView.tag == IGStoryPhoto) {
        BOOL story = alertView.tag == IGStoryPhoto;
        self.saving = YES;
        [[IGAPIClient sharedClient] uploadProfilePhoto:data story:story width:width height:height completion:^(NSError *error) {
            [self profileSaveFinished:error story:story];
        }];
        return;
    }
    if (alertView.tag != IGPostPhoto) return;
    NSString *caption = [alertView textFieldAtIndex:0].text ?: @"";
    self.saving = YES;
    self.statusLabel.hidden = NO;
    self.statusLabel.text = @"Публикую…";
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] publishPhotoData:data width:width height:height caption:caption
                                      completion:^(NSError *error) {
        weakSelf.saving = NO;
        if (![weakSelf isCurrentOwner]) return;
        if (error) {
            weakSelf.statusLabel.text = @"Не удалось опубликовать";
            return;
        }
        weakSelf.statusLabel.text = @"Опубликовано";
        weakSelf.statusLabel.hidden = NO;
        [weakSelf resetGrid];
    }];
}

- (void)openSettings {
    IGSettingsViewController *settings = [[IGSettingsViewController alloc] init];
    [self.navigationController pushViewController:settings animated:YES];
}

- (void)loadProfile {
    IGAPIClient *client = [IGAPIClient sharedClient];
    if ([self.userId length] == 0 && [self.username length] > 0) {
        [client fetchUserByUsername:self.username completion:^(IGUser *user, NSError *error) {
            if (error) { self.statusLabel.text = IGLocalizedErrorText(error); return; }
            self.userId = user.pk;
            [self applyUser:user];
            [self loadHighlights];
            [self loadMediasWithMaxId:@""];
        }];
        return;
    }
    [client fetchUserById:self.userId completion:^(IGUser *user, NSError *error) {
        if (error) { self.statusLabel.text = IGLocalizedErrorText(error); return; }
        [self applyUser:user];
        [self loadHighlights];
        [self loadMediasWithMaxId:@""];
    }];
}

- (void)applyUser:(IGUser *)user {
    if (self.account != [IGSession sharedSession].accountGeneration || !user.pk.length || ![user.pk isEqual:self.userId]) return;
    self.user = user;
    if (user.username.length) self.username = user.username;
    if (!self.ownerLayout) self.navigationItem.title = user.username.length > 0 ? user.username : @"Профиль";
    if ([self.navigationItem.titleView isKindOfClass:[UILabel class]]) {
        UILabel *titleLabel = (UILabel *)self.navigationItem.titleView;
        titleLabel.text = self.navigationItem.title;
        [titleLabel sizeToFit];
    }
    self.nameLabel.text = user.fullName;
    NSArray *counts = @[@(user.mediaCount),@(user.followerCount),@(user.followingCount)];
    for (UIButton *button in self.statButtons)
        [button setTitle:[counts[button.tag] stringValue] forState:UIControlStateNormal];
    self.bioLabel.text = [user.biography stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [self.view setNeedsLayout];
    [self configureProfile];
    if ([self locked]) {
        self.statusLabel.hidden = NO;
        self.statusLabel.text = @"Закрытый профиль";
        for (UIButton *b in self.sections) b.enabled = NO;
    }
    if ([user.profilePicURL length] > 0) {
        [[IGImageLoader sharedLoader] loadImageForURL:user.profilePicURL maxPixel:320 completion:^(UIImage *image) {
            self.avatarView.image = image;
        }];
    }
}

- (void)loadMediasWithMaxId:(NSString *)maxId {
    if (self.loading || [self.userId length] == 0) return;
    if (!self.user || self.account != [IGSession sharedSession].accountGeneration || [self locked]) return;
    NSUInteger request = ++self.gridRequest;
    self.loading = YES;
    __weak typeof(self) weakSelf = self;
    void (^handler)(IGFeedPage *, NSError *) = ^(IGFeedPage *page, NSError *error) {
        if (!weakSelf || request != weakSelf.gridRequest || weakSelf.account != [IGSession sharedSession].accountGeneration) return;
        weakSelf.loading = NO;
        if (weakSelf.ownerLayout && ![weakSelf isCurrentOwner]) return;
        if (error) {
            if ([weakSelf.medias count] == 0) weakSelf.statusLabel.text = IGLocalizedErrorText(error);
            weakSelf.statusLabel.hidden = [weakSelf.medias count] > 0;
            return;
        }
        {
            NSMutableSet *seen = [NSMutableSet set];
            for (IGMedia *existing in weakSelf.medias) [seen addObject:existing.pk ?: @""];
            for (IGMedia *candidate in page.medias ?: @[]) {
                if (!candidate.pk.length || [seen containsObject:candidate.pk]) continue;
                [seen addObject:candidate.pk];
                [weakSelf.medias addObject:candidate];
            }
        }
        {
            NSString *newNext = page.nextMaxId ?: @"";
            weakSelf.nextMaxId = [newNext isEqualToString:weakSelf.nextMaxId] ? @"" : newNext;
        }
        weakSelf.statusLabel.hidden = [weakSelf.medias count] > 0;
        if (!weakSelf.medias.count) weakSelf.statusLabel.text = @"В этом разделе пока пусто";
        [weakSelf.collectionView reloadData];
    };
    if (self.sectionIndex && self.ownerLayout) {
        if (![self isCurrentOwner]) { self.loading = NO; return; }
        [[IGAPIClient sharedClient] fetchProfileArchive:self.sectionIndex == 2 maxId:maxId completion:handler];
    } else if (self.sectionIndex) {
        [[IGAPIClient sharedClient] profileMedia:self.userId clips:self.sectionIndex == 1 maxId:maxId completion:handler];
    } else {
        [[IGAPIClient sharedClient] fetchUserMediasForUserId:self.userId maxId:maxId completion:handler];
    }
}

#pragma mark - collection

- (UICollectionReusableView *)collectionView:(UICollectionView *)grid viewForSupplementaryElementOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path {
    UICollectionReusableView *header = [grid dequeueReusableSupplementaryViewOfKind:kind withReuseIdentifier:@"ProfileHeader" forIndexPath:path];
    if (self.profileHeader.superview != header) [header addSubview:self.profileHeader];
    return header;
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return [self.medias count];
}

- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)collectionViewLayout sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    CGFloat gridWidth = collectionView.bounds.size.width;
    NSInteger columns = gridWidth >= 700 ? 4 : 3;
    CGFloat side = floor((gridWidth - (columns - 1) * 2) / (CGFloat)columns);
    return CGSizeMake(side, side);
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"IGGridCell" forIndexPath:indexPath];
    IGMedia *media = self.medias[indexPath.row];
    UIImageView *imageView = (UIImageView *)[cell.contentView viewWithTag:200];
    if (!imageView) {
        imageView = [[UIImageView alloc] init];
        imageView.tag = 200;
        imageView.contentMode = UIViewContentModeScaleAspectFill;
        imageView.clipsToBounds = YES;
        imageView.backgroundColor = [IGTheme borderColor];
        [cell.contentView addSubview:imageView];
        UILabel *videoBadge = [[UILabel alloc] init];
        videoBadge.tag = 201;
        videoBadge.font = [UIFont boldSystemFontOfSize:11];
        videoBadge.textColor = [UIColor whiteColor];
        videoBadge.backgroundColor = [UIColor colorWithRed:0 green:0 blue:0 alpha:0.45];
        videoBadge.layer.cornerRadius = 8;
        videoBadge.clipsToBounds = YES;
        videoBadge.textAlignment = NSTextAlignmentCenter;
        videoBadge.text = @"\u25B6";
        [cell.contentView addSubview:videoBadge];
    }
    imageView.frame = cell.contentView.bounds;
    imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    imageView.image = nil;
    imageView.accessibilityIdentifier = media.pk;
    if ([media.imageURL length] > 0) {
        __weak UIImageView *weakImageView = imageView;
        [[IGImageLoader sharedLoader] loadImageForURL:media.imageURL maxPixel:512 completion:^(UIImage *image) {
            if ([weakImageView.accessibilityIdentifier isEqualToString:media.pk]) weakImageView.image = image;
        }];
    }
    UILabel *videoBadge = (UILabel *)[cell.contentView viewWithTag:201];
    videoBadge.frame = CGRectMake(6, cell.contentView.bounds.size.height - 22, 26, 16);
    videoBadge.hidden = !media.isVideo;
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    IGMedia *media = self.medias[indexPath.row];
    IGMediaDetailViewController *detail = [[IGMediaDetailViewController alloc] initWithMedia:media];
    [self.navigationController pushViewController:detail animated:YES];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    CGFloat remaining = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.size.height;
    if ((scrollView.dragging || scrollView.decelerating) && remaining < 400 && [self.nextMaxId length] > 0) {
        [self loadMediasWithMaxId:self.nextMaxId];
    }
}

- (void)loadHighlights {
    if (!self.user || self.account != [IGSession sharedSession].accountGeneration || [self.userId length] == 0 || self.highlightsLoaded) return;
    if ([self locked]) return;
    self.highlightsLoaded = YES;
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] fetchHighlightsForUserId:self.userId completion:^(NSArray *highlights, NSError *error) {
        typeof(self) selfStrong = weakSelf;
        if (!selfStrong || error || [highlights count] == 0 || [selfStrong locked] || selfStrong.account != [IGSession sharedSession].accountGeneration) return;
        selfStrong.highlights = highlights;
        CGFloat width = selfStrong.view.bounds.size.width;
        CGFloat diameter = UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPhone ? 52 : 64;
        CGFloat height = diameter+28, cardWidth = diameter+16;
        UIScrollView *strip = [[UIScrollView alloc] initWithFrame:CGRectMake(0,0,width,height)];
        selfStrong.highlightStrip = strip;
        strip.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        strip.showsHorizontalScrollIndicator = NO;
        [selfStrong.profileHeader addSubview:strip];
        CGFloat x = 6;
        for (IGHighlight *hl in highlights) {
            UIView *container = [[UIView alloc] initWithFrame:CGRectMake(x,0,cardWidth,height)];
            container.accessibilityIdentifier = hl.highlightId;
            container.userInteractionEnabled = YES;
            [container addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:selfStrong action:@selector(highlightTapped:)]];
            UIView *ring = [IGTheme avatarRingViewWithSize:diameter];
            ring.frame = CGRectMake(8,2,diameter,diameter);
            ring.userInteractionEnabled = NO;
            [container addSubview:ring];
            UIImageView *cover = [[UIImageView alloc] initWithFrame:CGRectMake(2,2,diameter-4,diameter-4)];
            [IGTheme configureAvatarImageView:cover];
            cover.userInteractionEnabled = NO;
            [ring addSubview:cover];
            UILabel *initial = [[UILabel alloc] initWithFrame:cover.bounds];
            initial.backgroundColor = [UIColor clearColor];
            initial.textAlignment = NSTextAlignmentCenter;
            initial.textColor = [IGTheme textSecondaryColor];
            initial.text = hl.title.length ? [hl.title substringWithRange:[hl.title rangeOfComposedCharacterSequenceAtIndex:0]] : @"☆";
            [cover addSubview:initial];
            if ([hl.coverURL length] > 0) {
                [[IGImageLoader sharedLoader] loadImageForURL:hl.coverURL maxPixel:256 completion:^(UIImage *image) {
                    cover.image = image;
                    initial.hidden = image != nil;
                }];
            }
            UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0,diameter+5,cardWidth,18)];
            title.text = hl.title;
            title.font = [UIFont systemFontOfSize:11];
            title.textColor = [IGTheme textPrimaryColor];
            title.backgroundColor = [UIColor clearColor];
            title.textAlignment = NSTextAlignmentCenter;
            title.lineBreakMode = NSLineBreakByTruncatingTail;
            title.userInteractionEnabled = NO;
            [container addSubview:title];
            [strip addSubview:container];
            x += cardWidth+2;
        }
        strip.contentSize = CGSizeMake(x+6,height);
        [selfStrong.view setNeedsLayout];
    }];
}

- (void)openProfileStory {
    if ([self locked] || !self.user) return;
    [self openStoryTray:self.userId];
}

- (void)highlightTapped:(UITapGestureRecognizer *)gesture {
    NSString *highlightId = gesture.view.accessibilityIdentifier;
    IGHighlight *target = nil;
    for (IGHighlight *hl in self.highlights) {
        if ([hl.highlightId isEqualToString:highlightId]) { target = hl; break; }
    }
    if (!target.highlightId.length) return;
    [self openStoryTray:[target.highlightId hasPrefix:@"highlight:"] ? target.highlightId :
        [@"highlight:" stringByAppendingString:target.highlightId]];
}

- (void)openStoryTray:(NSString *)trayId {
    if (!trayId.length || self.presentedViewController) return;
    IGStoryTrayItem *tray = [[IGStoryTrayItem alloc] init];
    tray.trayId = trayId;
    tray.username = self.username;
    tray.profilePicURL = self.user.profilePicURL;
    tray.userPk = self.userId;
    IGStoryViewerViewController *viewer = [[IGStoryViewerViewController alloc] initWithTrayItem:tray];
    [self presentViewController:viewer animated:YES completion:nil];
}


@end
