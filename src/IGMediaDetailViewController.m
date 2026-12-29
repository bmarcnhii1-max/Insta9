#import "IGMediaDetailViewController.h"
#import "IGWarp.h"
#import "IGAPIClient.h"
#import "IGProfileAPI.h"
#import "IGSharePanel.h"
#import "IGSession.h"
#import "IGTheme.h"
#import "IGImageLoader.h"
#import <QuartzCore/QuartzCore.h>

@implementation IGRepostPanel {
    IGMedia *_media;
    NSUInteger _account;
    UIButton *_profile, *_cancel;
    UILabel *_title;
    UIView *_sheet;
    void (^_closed)(void);
    BOOL _busy;
}
+ (void)show:(IGMedia *)media inView:(UIView *)view closed:(void (^)(void))closed {
    IGRepostPanel *panel = [[self alloc] initWithFrame:view.bounds];
    panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    panel->_media = media;
    panel->_closed = [closed copy];
    panel->_account = [IGSession sharedSession].accountGeneration;
    [view addSubview:panel];
    [panel build];
}
- (UIButton *)option:(NSString *)text tag:(NSInteger)tag {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.tag = tag;
    button.backgroundColor = [IGTheme surfaceColor];
    button.layer.cornerRadius = 14;
    button.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [button setTitleColor:[IGTheme textPrimaryColor] forState:UIControlStateNormal];
    [button setTitle:text forState:UIControlStateNormal];
    [button addTarget:self action:@selector(choose:) forControlEvents:UIControlEventTouchUpInside];
    [_sheet addSubview:button];
    return button;
}
- (void)build {
    self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    UIButton *outside = [UIButton buttonWithType:UIButtonTypeCustom];
    outside.frame = self.bounds;
    outside.autoresizingMask = self.autoresizingMask;
    [outside addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:outside];
    _sheet = [UIView new];
    _sheet.backgroundColor = [IGTheme backgroundColor];
    _sheet.layer.cornerRadius = 22;
    [self addSubview:_sheet];
    _title = [UILabel new];
    _title.numberOfLines = 2;
    _title.textAlignment = NSTextAlignmentCenter;
    _title.backgroundColor = [UIColor clearColor];
    _title.textColor = [IGTheme textPrimaryColor];
    _title.font = [UIFont boldSystemFontOfSize:16];
    [_sheet addSubview:_title];
    BOOL allowed = _media.canReshare && _media.pk.length && _media.userPk.length && _media.mediaId.length;
    NSString *account = [IGSession sharedSession].lastUsername;
    _title.text = account.length ? [NSString stringWithFormat:@"Репост в профиль @%@?",account] : @"Сделать репост в профиль?";
    if (!allowed) _title.text = @"Репост недоступен для этой публикации";
    if (_media.reposted) _title.text = @"✓ Уже в профиле";
    _profile = [self option:@"Сделать репост" tag:1];
    _profile.hidden = !allowed || _media.reposted;
    _profile.backgroundColor = [UIColor colorWithRed:0.47 green:0.22 blue:0.86 alpha:1];
    [_profile setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _cancel = [self option:_profile.hidden ? @"Закрыть" : @"Отмена" tag:0];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = MIN(480,self.bounds.size.width);
    CGFloat height = _profile.hidden ? 124 : 180;
    _sheet.frame = CGRectMake((self.bounds.size.width-w)/2,self.bounds.size.height-height,w,height+20);
    _title.frame = CGRectMake(12,6,w-24,50);
    _profile.frame = CGRectMake(14,62,w-28,48);
    _cancel.frame = CGRectMake(14,height-62,w-28,48);
}
- (void)close {
    if (_busy) return;
    [self removeFromSuperview];
    if (_closed) _closed();
    _closed = nil;
}
- (void)choose:(UIButton *)sender {
    if (_busy || !self.window) return;
    if (!sender.tag || _account != [IGSession sharedSession].accountGeneration) { [self close]; return; }
    if (sender == _profile && !_profile.hidden && !_media.reposted) [self confirmRepost];
}
- (void)confirmRepost {
    _busy = YES;
    [_profile setTitle:@"Публикация…" forState:UIControlStateNormal];
    _cancel.hidden = YES;
    [[IGAPIClient sharedClient] repostMedia:_media completion:^(NSError *error) {
        self->_busy = NO;
        if (self->_account != [IGSession sharedSession].accountGeneration) { [self close]; return; }
        if (!error) {
            IGMedia *media = self->_media;
            if (!media.reposted && media.repostCount) media.repostCount = @(media.repostCount.integerValue+1);
            media.reposted = YES;
            [self close];
            return;
        }
        self->_title.text = @"Публикация не подтверждена";
        self->_profile.hidden = YES;
        self->_cancel.hidden = NO;
        [self->_cancel setTitle:@"Закрыть" forState:UIControlStateNormal];
        [self setNeedsLayout];
    }];
}
@end
#import "IGProfileViewController.h"
#import "IGCommentsViewController.h"
#import <QuartzCore/QuartzCore.h>
#import <MediaPlayer/MediaPlayer.h>
#import <AudioToolbox/AudioToolbox.h>

@interface IGMediaDetailViewController () <UIScrollViewDelegate, UIActionSheetDelegate, NSURLConnectionDataDelegate, UIAlertViewDelegate>
@property (nonatomic) NSUInteger actionAccount;
@property (nonatomic, strong) IGMedia *media;
@property (nonatomic, strong) IGMedia *currentItem;
@property (nonatomic) NSInteger itemIndex;
@property (nonatomic, strong) UILabel *counter;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, copy) NSString *videoPath;
@property (nonatomic, strong) NSOutputStream *videoStream;
@property (nonatomic, strong) UIButton *likeButton;
@property (nonatomic, strong) UILabel *likesLabel;
@property (nonatomic, strong) UIScrollView *imageScrollView;
@property (nonatomic, strong) UIImageView *photoImageView;
@end

@implementation IGMediaDetailViewController

- (instancetype)initWithMedia:(IGMedia *)media {
    self = [super init];
    if (self) _media = media;
    if ([self respondsToSelector:@selector(setHidesBottomBarWhenPushed:)]) self.hidesBottomBarWhenPushed = YES;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.media.username;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(showActions)];
    self.navigationItem.titleView = [IGTheme titleViewWithText:self.media.username ?: @""];
    self.view.backgroundColor = [IGTheme backgroundColor];
    CGFloat width = self.view.bounds.size.width;

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    scroll.backgroundColor = [IGTheme backgroundColor];
    [self.view addSubview:scroll];

    CGFloat maxImageHeight = self.view.bounds.size.height * 0.85;
    if (maxImageHeight < 120) maxImageHeight = 120;
    CGSize fittedSize;
    if (self.media.width > 0 && self.media.height > 0) {
        fittedSize = [IGTheme aspectFitSize:CGSizeMake(self.media.width, self.media.height)
                                   maxWidth:width maxHeight:maxImageHeight];
    } else {
        fittedSize = CGSizeMake(width, width * 0.75);
    }
    CGFloat imageHeight = fittedSize.height;
    UIScrollView *imageScroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, width, imageHeight)];
    imageScroll.delegate = self;
    imageScroll.maximumZoomScale = 3.0;
    imageScroll.minimumZoomScale = 1.0;
    imageScroll.showsHorizontalScrollIndicator = NO;
    imageScroll.showsVerticalScrollIndicator = NO;
    imageScroll.backgroundColor = [IGTheme borderColor];
    [scroll addSubview:imageScroll];
    self.imageScrollView = imageScroll;

    CGFloat imageOriginX = (width - fittedSize.width) / 2.0;
    UIImageView *imageView = [[UIImageView alloc] initWithFrame:CGRectMake(imageOriginX, 0, fittedSize.width, fittedSize.height)];
    imageView.contentMode = UIViewContentModeScaleAspectFit;
    imageView.clipsToBounds = YES;
    imageView.backgroundColor = [IGTheme borderColor];
    imageView.userInteractionEnabled = YES;
    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(photoDoubleTapped:)];
    doubleTap.numberOfTapsRequired = 2;
    [imageView addGestureRecognizer:doubleTap];
    [imageScroll addSubview:imageView];
    self.photoImageView = imageView;
    if (self.media.carouselItems.count > 1) {
        for (NSNumber *direction in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
            UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
            swipe.direction = direction.unsignedIntegerValue;
            [imageScroll addGestureRecognizer:swipe];
        }
        self.counter = [[UILabel alloc] initWithFrame:CGRectMake(width - 76, 8, 68, 24)];
        self.counter.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
        self.counter.textColor = [UIColor whiteColor];
        self.counter.font = [UIFont boldSystemFontOfSize:13];
        self.counter.textAlignment = NSTextAlignmentCenter;
        self.counter.layer.cornerRadius = 12;
        self.counter.clipsToBounds = YES;
        [scroll addSubview:self.counter];
    }
    if (self.media.isVideo || self.media.carouselItems.count) {
        UIButton *playButton = [UIButton buttonWithType:UIButtonTypeCustom];
        playButton.frame = CGRectMake(imageOriginX + fittedSize.width / 2 - 30, imageHeight / 2 - 30, 60, 60);
        [playButton setTitle:@"\u25B6" forState:UIControlStateNormal];
        playButton.titleLabel.font = [UIFont systemFontOfSize:34];
        [playButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        playButton.backgroundColor = [UIColor colorWithRed:0 green:0 blue:0 alpha:0.45];
        playButton.layer.cornerRadius = 30;
        [playButton addTarget:self action:@selector(playVideoTapped) forControlEvents:UIControlEventTouchUpInside];
        [imageScroll addSubview:playButton];
        self.playButton = playButton;
    }
    [self showItem:self.initialSlide < self.media.carouselItems.count ? self.initialSlide : 0];

    CGFloat y = imageHeight + 16;
    UIView *ring = [IGTheme avatarRingViewWithSize:36];
    ring.frame = CGRectMake(16, y, 36, 36);
    [scroll addSubview:ring];
    UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(2, 2, 32, 32)];
    [IGTheme configureAvatarImageView:avatar];
    avatar.userInteractionEnabled = YES;
    [ring addSubview:avatar];
    if ([self.media.profilePicURL length] > 0) {
        [[IGImageLoader sharedLoader] loadImageForURL:self.media.profilePicURL maxPixel:128 completion:^(UIImage *image) {
            avatar.image = image;
        }];
    }

    UILabel *userLabel = [[UILabel alloc] initWithFrame:CGRectMake(64, y + 8, MAX(10, width - 80), 20)];
    userLabel.font = [UIFont boldSystemFontOfSize:15];
    userLabel.textColor = [IGTheme textPrimaryColor];
    userLabel.text = self.media.username;
    userLabel.backgroundColor = [UIColor clearColor];
    [scroll addSubview:userLabel];

    self.likeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.likeButton.frame = CGRectMake(width - 52, y + 2, 36, 36);
    self.likeButton.titleLabel.font = [UIFont systemFontOfSize:24];
    [self.likeButton setTitle:(self.media.userLiked ? @"\u2665" : @"\u2661") forState:UIControlStateNormal];
    [self.likeButton setTitleColor:self.media.userLiked ? [IGTheme accentColor] : [IGTheme textMutedColor] forState:UIControlStateNormal];
    [self.likeButton addTarget:self action:@selector(toggleLike) forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:self.likeButton];

    y += 44;
    if (self.media.likeCount > 0) {
        UILabel *likes = [[UILabel alloc] initWithFrame:CGRectMake(16, y, width - 32, 18)];
        likes.font = [UIFont boldSystemFontOfSize:13];
        likes.textColor = [IGTheme textPrimaryColor];
        likes.text = [NSString stringWithFormat:@"%ld", (long)self.media.likeCount];
        likes.backgroundColor = [UIColor clearColor];
        self.likesLabel = likes;
        [scroll addSubview:likes];
        y += 22;
    }
    if ([self.media.caption length] > 0) {
        NSMutableAttributedString *caption = [[NSMutableAttributedString alloc] init];
        if ([self.media.username length] > 0) {
            [caption appendAttributedString:[[NSAttributedString alloc] initWithString:self.media.username attributes:@{
                NSFontAttributeName: [UIFont boldSystemFontOfSize:14],
                NSForegroundColorAttributeName: [IGTheme textPrimaryColor],
            }]];
            [caption appendAttributedString:[[NSAttributedString alloc] initWithString:@" "]];
        }
        [caption appendAttributedString:[[NSAttributedString alloc] initWithString:self.media.caption attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:14],
            NSForegroundColorAttributeName: [IGTheme textPrimaryColor],
        }]];
        CGFloat textWidth = width - 32;
        NSString *captionPlain = [self.media.username length] > 0
            ? [NSString stringWithFormat:@"%@ %@", self.media.username, self.media.caption]
            : self.media.caption;
        CGSize size = [captionPlain sizeWithFont:[UIFont systemFontOfSize:14]
                               constrainedToSize:CGSizeMake(textWidth, CGFLOAT_MAX)
                                   lineBreakMode:NSLineBreakByWordWrapping];
        UILabel *captionLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, y, textWidth, size.height)];
        captionLabel.attributedText = caption;
        captionLabel.numberOfLines = 0;
        captionLabel.backgroundColor = [UIColor clearColor];
        [scroll addSubview:captionLabel];
        y += size.height + 16;
    }
    CGFloat buttonsWidth = (width - 40) / 2;
    UIButton *commentsButton = [UIButton buttonWithType:UIButtonTypeCustom];
    commentsButton.frame = CGRectMake(16, y, buttonsWidth, 36);
    [commentsButton setTitle:[NSString stringWithFormat:@"Комментарии · %ld", (long)self.media.commentCount] forState:UIControlStateNormal];
    [commentsButton setTitleColor:[IGTheme textPrimaryColor] forState:UIControlStateNormal];
    commentsButton.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    commentsButton.backgroundColor = [IGTheme surfaceColor];
    commentsButton.layer.borderWidth = 1;
    commentsButton.layer.borderColor = [IGTheme borderColor].CGColor;
    commentsButton.layer.cornerRadius = 18;
    [commentsButton addTarget:self action:@selector(openComments) forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:commentsButton];

    UIButton *shareButton = [UIButton buttonWithType:UIButtonTypeCustom];
    shareButton.frame = CGRectMake(24 + buttonsWidth, y, buttonsWidth, 36);
    [shareButton setTitle:@"Поделиться" forState:UIControlStateNormal];
    [shareButton setTitleColor:[IGTheme textPrimaryColor] forState:UIControlStateNormal];
    shareButton.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    shareButton.backgroundColor = [IGTheme surfaceColor];
    shareButton.layer.borderWidth = 1;
    shareButton.layer.borderColor = [IGTheme borderColor].CGColor;
    shareButton.layer.cornerRadius = 18;
    [shareButton addTarget:self action:@selector(shareTapped) forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:shareButton];
    y += 52;

    scroll.contentSize = CGSizeMake(width, MAX(y + 16, self.view.bounds.size.height));
}


- (void)showItem:(NSInteger)index {
    NSArray *items = self.media.carouselItems;
    self.itemIndex = index;
    self.currentItem = items.count ? items[index] : self.media;
    IGMedia *item = self.currentItem;
    self.counter.text = [NSString stringWithFormat:@"%ld / %lu", (long)index + 1, (unsigned long)items.count];
    self.imageScrollView.zoomScale = 1;
    self.imageScrollView.contentOffset = CGPointZero;
    self.imageScrollView.maximumZoomScale = item.isVideo ? 1 : 3;
    self.playButton.hidden = !item.videoURL.length;
    self.photoImageView.image = nil;
    if (!item.imageURL.length) return;
    __weak typeof(self) weakSelf = self;
    [[IGImageLoader sharedLoader] loadImageForURL:item.imageURL maxPixel:1080 completion:^(UIImage *image) {
        if (weakSelf.currentItem == item) weakSelf.photoImageView.image = image;
    }];
}

- (void)swiped:(UISwipeGestureRecognizer *)gesture {
    if (self.imageScrollView.zoomScale > 1.01 || self.imageScrollView.zooming) return;
    NSInteger next = self.itemIndex + (gesture.direction == UISwipeGestureRecognizerDirectionLeft ? 1 : -1);
    if (next >= 0 && next < (NSInteger)self.media.carouselItems.count) [self showItem:next];
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return scrollView == self.imageScrollView ? self.photoImageView : nil;
}

- (void)photoDoubleTapped:(UITapGestureRecognizer *)gesture {
    if (self.currentItem.isVideo) {
        [self playVideoTapped];
        return;
    }
    if (self.imageScrollView.zoomScale > 1.01) {
        [self.imageScrollView setZoomScale:1.0 animated:YES];
        return;
    }
    CGPoint point = [gesture locationInView:self.imageScrollView];
    CGFloat scale = 2.5;
    CGSize boundsSize = self.imageScrollView.bounds.size;
    CGRect zoomRect = CGRectMake(point.x - boundsSize.width / scale / 2,
                                 point.y - boundsSize.height / scale / 2,
                                 boundsSize.width / scale, boundsSize.height / scale);
    CGFloat maxOriginX = self.photoImageView.frame.origin.x + self.photoImageView.frame.size.width - zoomRect.size.width;
    CGFloat maxOriginY = self.photoImageView.frame.origin.y + self.photoImageView.frame.size.height - zoomRect.size.height;
    zoomRect.origin.x = MAX(self.photoImageView.frame.origin.x, MIN(zoomRect.origin.x, MAX(self.photoImageView.frame.origin.x, maxOriginX)));
    zoomRect.origin.y = MAX(self.photoImageView.frame.origin.y, MIN(zoomRect.origin.y, MAX(self.photoImageView.frame.origin.y, maxOriginY)));
    [self.imageScrollView zoomToRect:zoomRect animated:YES];
    if (!self.media.userLiked) [self toggleLike];
}

- (void)playVideoTapped {
    if (!self.currentItem.videoURL.length) return;
    NSURL *url = IGWarpMediaURL([NSURL URLWithString:self.currentItem.videoURL]);
    if (!url) return;
    MPMoviePlayerViewController *player = [[MPMoviePlayerViewController alloc] initWithContentURL:url];
    [self presentMoviePlayerViewControllerAnimated:player];
}

- (void)openComments {
    IGCommentsViewController *comments = [[IGCommentsViewController alloc] initWithMedia:self.media];
    [self.navigationController pushViewController:comments animated:YES];
}

- (void)showActions {
    self.actionAccount = [IGSession sharedSession].accountGeneration;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil
        destructiveButtonTitle:nil otherButtonTitles:@"Скопировать ссылку",
        self.currentItem.isVideo ? @"Сохранить видео" : @"Сохранить фото", nil];
    sheet.tag = 1;
    [sheet addButtonWithTitle:self.media.saved ? @"Убрать из сохранённых" : @"Сохранить в Instagram"];
    if (self.media.canReshare && self.media.pk.length && self.media.userPk.length) {
        [sheet addButtonWithTitle:self.media.reposted ? @"✓ Уже в профиле" : @"Репост в профиль"];
    }
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:@"Отмена"];
    [sheet showFromBarButtonItem:self.navigationItem.rightBarButtonItem animated:YES];
}

- (void)notify:(NSString *)message {
    [[[UIAlertView alloc] initWithTitle:@"Insta9" message:message delegate:nil
        cancelButtonTitle:@"ОК" otherButtonTitles:nil] show];
}

- (void)copyPostLink {
    NSString *code = self.media.code;
    NSCharacterSet *valid = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
    if (!code.length || [code rangeOfCharacterFromSet:valid.invertedSet].location != NSNotFound) {
        [self notify:@"Ссылка на публикацию недоступна"];
        return;
    }
    [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"https://www.instagram.com/p/%@/", code];
    [self notify:@"Ссылка скопирована"];
}

- (void)finishSave:(NSString *)message {
    [self.videoStream close];
    self.videoStream = nil;
    if (self.videoPath) [[NSFileManager defaultManager] removeItemAtPath:self.videoPath error:nil];
    self.videoPath = nil;
    self.navigationItem.rightBarButtonItem.enabled = YES;
    if (self.view.window) [self notify:message];
}

- (void)saveCurrentItem {
    IGMedia *item = self.currentItem;
    if (!item.isVideo) {
        UIImage *photo = self.photoImageView.image;
        if (!photo) {
            [self notify:@"Фото ещё не загружено"];
            return;
        }
        self.navigationItem.rightBarButtonItem.enabled = NO;
        UIImageWriteToSavedPhotosAlbum(photo, self, @selector(media:didFinishSavingWithError:contextInfo:),
                                       (__bridge_retained void *)self);
        return;
    }
    NSURL *url = item.videoURL.length ? IGWarpMediaURL([NSURL URLWithString:item.videoURL]) : nil;
    if (!url.host.length || ![url.scheme.lowercaseString isEqualToString:@"https"]) {
        [self notify:@"Видео недоступно"];
        return;
    }
    self.navigationItem.rightBarButtonItem.enabled = NO;
    NSString *name = [[[NSUUID UUID] UUIDString] stringByAppendingPathExtension:@"mp4"];
    self.videoPath = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPShouldHandleCookies = NO;
    request.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    if (![NSURLConnection connectionWithRequest:request delegate:self]) [self finishSave:@"Не удалось загрузить видео"];
}

// Stream to disk so large clips do not occupy the device's limited RAM.
- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if (![response isKindOfClass:[NSHTTPURLResponse class]] || [(NSHTTPURLResponse *)response statusCode] != 200) {
        [connection cancel];
        [self finishSave:@"Не удалось загрузить видео"];
        return;
    }
    [self.videoStream close];
    self.videoStream = [NSOutputStream outputStreamToFileAtPath:self.videoPath append:NO];
    [self.videoStream open];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    while (remaining) {
        NSInteger written = [self.videoStream write:bytes maxLength:remaining];
        if (written <= 0) {
            [connection cancel];
            [self finishSave:@"Не удалось записать видео. Проверьте свободное место."];
            return;
        }
        bytes += written;
        remaining -= written;
    }
}

- (NSCachedURLResponse *)connection:(NSURLConnection *)connection willCacheResponse:(NSCachedURLResponse *)response {
    return nil;
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    [self finishSave:@"Не удалось загрузить видео"];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    [self.videoStream close];
    self.videoStream = nil;
    if (!UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(self.videoPath)) {
        [self finishSave:@"Формат видео не поддерживается"];
        return;
    }
    UISaveVideoAtPathToSavedPhotosAlbum(self.videoPath, self, @selector(media:didFinishSavingWithError:contextInfo:),
                                        (__bridge_retained void *)self);
}

- (void)media:(id)media didFinishSavingWithError:(NSError *)error contextInfo:(void *)context {
    // Keep the completion target alive even if the user navigates away.
    IGMediaDetailViewController *owner = (__bridge_transfer IGMediaDetailViewController *)context;
    dispatch_async(dispatch_get_main_queue(), ^{
        [owner finishSave:error ? @"Не удалось сохранить. Проверьте доступ к фото в «Настройки» → «Конфиденциальность» и свободное место." : @"Сохранено в Фото"];
    });
}

- (void)shareTapped {
    [IGSharePanel showMedia:self.media on:self closed:nil];
}

- (void)finishSocialAction:(NSError *)error message:(NSString *)message {
    self.navigationItem.rightBarButtonItem.enabled = YES;
    if (self.view.window && self.actionAccount == [IGSession sharedSession].accountGeneration)
        [self notify:error ? @"Instagram не подтвердил действие" : message];
}

- (void)actionSheet:(UIActionSheet *)actionSheet didDismissWithButtonIndex:(NSInteger)buttonIndex {
    if (buttonIndex == actionSheet.cancelButtonIndex) return;
    if (actionSheet.tag == 1) {
        if (self.actionAccount != [IGSession sharedSession].accountGeneration) return;
        if (buttonIndex == 0) [self copyPostLink];
        if (buttonIndex == 1) [self saveCurrentItem];
        if (buttonIndex == 2) {
            self.navigationItem.rightBarButtonItem.enabled = NO;
            [[IGAPIClient sharedClient] setSaved:!self.media.saved media:self.media completion:^(NSError *error) {
                [self finishSocialAction:error message:self.media.saved ? @"Сохранено" : @"Удалено из сохранённых"];
            }];
        }
        if (buttonIndex == 3) [IGRepostPanel show:self.media inView:self.navigationController.view ?: self.view closed:nil];
        return;
    }
}

- (void)toggleLike {
    if (!self.likeButton.enabled) return;
    BOOL target = !self.media.userLiked;
    self.likeButton.enabled = NO;
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] setLiked:target mediaId:self.media.mediaId completion:^(NSError *error) {
        weakSelf.likeButton.enabled = YES;
        if (error) return;
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
        weakSelf.media.userLiked = target;
        weakSelf.media.likeCount += target ? 1 : -1;
        if (weakSelf.media.likeCount < 0) weakSelf.media.likeCount = 0;
        [weakSelf.likeButton setTitle:(target ? @"\u2665" : @"\u2661") forState:UIControlStateNormal];
        [weakSelf.likeButton setTitleColor:target ? [IGTheme accentColor] : [IGTheme textMutedColor] forState:UIControlStateNormal];
        weakSelf.likesLabel.text = [NSString stringWithFormat:@"%ld", (long)weakSelf.media.likeCount];
    }];
}


@end
