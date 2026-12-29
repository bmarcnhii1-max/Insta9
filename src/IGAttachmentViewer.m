#import "IGAttachmentViewer.h"
#import "IGWarp.h"
#import "IGImageLoader.h"
#import <MediaPlayer/MediaPlayer.h>

@interface IGAttachmentViewer () <UIScrollViewDelegate>
@end

@implementation IGAttachmentViewer {
    UIScrollView *_zoom;
    IGDirectAttachment *_attachment;
    NSArray *_slides;
    NSInteger _index;
    UIImageView *_photo;
    UILabel *_counter;
    UILabel *_status;
    MPMoviePlayerController *_player;
    BOOL _closed;
}

- (instancetype)initWithAttachment:(IGDirectAttachment *)attachment {
    self = [super init];
    if (self) {
        _attachment = attachment;
        self.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    CGRect bounds = self.view.bounds;
    _photo = [[UIImageView alloc] initWithFrame:CGRectMake(0, 68, bounds.size.width, MAX(1, bounds.size.height-68))];
    _photo.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _photo.contentMode = UIViewContentModeScaleAspectFit;
    _photo.userInteractionEnabled = YES;
    _zoom = [[UIScrollView alloc] initWithFrame:_photo.frame];
    _zoom.autoresizingMask = _photo.autoresizingMask;
    _zoom.delegate = self;
    _zoom.bouncesZoom = NO;
    [self.view addSubview:_zoom];
    _photo.frame = _zoom.bounds;
    [_zoom addSubview:_photo];
    for (NSNumber *direction in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
        UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipe:)];
        swipe.direction = direction.unsignedIntegerValue;
        [_photo addGestureRecognizer:swipe];
    }
    _counter = [[UILabel alloc] initWithFrame:CGRectMake(16, 20, bounds.size.width - 122, 48)];
    _status = [[UILabel alloc] initWithFrame:CGRectMake(12, bounds.size.height/2-35, bounds.size.width-24, 70)];
    for (UILabel *label in @[_counter, _status]) {
        label.textColor = [UIColor whiteColor];
        label.backgroundColor = [UIColor clearColor];
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [self.view addSubview:label];
    }
    _status.autoresizingMask |= UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    _status.numberOfLines = 3;
    _status.textAlignment = NSTextAlignmentCenter;
    _status.text = @"Загрузка…";
    _counter.text = _attachment.label;
    UIButton *close = [UIButton buttonWithType:UIButtonTypeCustom];
    close.frame = CGRectMake(bounds.size.width-104, 20, 100, 48);
    close.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [close setTitle:@"Закрыть" forState:UIControlStateNormal];
    [close addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:close];
    if (!_attachment.postID.length || _attachment.media.videoURL.length || _attachment.media.carouselItems.count)
        [self showResolvedPost:_attachment.media];
}

- (void)showResolvedPost:(IGMedia *)post {
    if (_closed) return;
    BOOL fallback = !post;
    if (!post) post = _attachment.media;
    if (!post) { _status.text = @"Публикация недоступна"; return; }
    _slides = post.carouselItems.count ? post.carouselItems : @[post];
    [self displaySlide];
    if (fallback && !post.videoURL.length) _counter.text = @"Доступна только обложка";
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView { return _photo; }

- (void)swipe:(UISwipeGestureRecognizer *)gesture {
    if (_zoom.zoomScale > 1) return;
    NSInteger next = _index + (gesture.direction == UISwipeGestureRecognizerDirectionLeft ? 1 : -1);
    if (next < 0 || next >= (NSInteger)_slides.count) return;
    _index = next;
    [self displaySlide];
}

- (void)stopMovie {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:MPMoviePlayerPlaybackDidFinishNotification object:nil];
    [_player stop];
    [_player.view removeFromSuperview];
    _player = nil;
}

- (void)displaySlide {
    [self stopMovie];
    _photo.image = nil;
    _counter.text = _slides.count > 1 ? [NSString stringWithFormat:@"Альбом · %ld / %lu", (long)_index+1, (unsigned long)_slides.count] : _attachment.label;
    IGMedia *media = _slides[_index];
    _zoom.zoomScale = 1;
    _zoom.maximumZoomScale = media.videoURL.length ? 1 : 3;
    _photo.frame = _zoom.bounds;
    _zoom.contentSize = _zoom.bounds.size;
    _status.text = @"Загрузка…";
    if (media.videoURL.length) {
        NSURL *remote = IGWarpMediaURL([NSURL URLWithString:media.videoURL]);
        if (!remote) return;
        _player = [[MPMoviePlayerController alloc] initWithContentURL:remote];
        _player.view.frame = _photo.bounds;
        _player.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _player.controlStyle = MPMovieControlStyleEmbedded;
        _player.scalingMode = MPMovieScalingModeAspectFit;
        [_photo addSubview:_player.view];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(finished:) name:MPMoviePlayerPlaybackDidFinishNotification object:_player];
        _status.text = nil;
        [_player prepareToPlay];
        [_player play];
    } else if (media.imageURL.length) {
        __weak typeof(self) weakSelf = self;
        [[IGImageLoader sharedLoader] loadImageForURL:media.imageURL maxPixel:1080 completion:^(UIImage *image) {
            IGAttachmentViewer *viewer = weakSelf;
            if (!viewer || viewer->_closed || viewer->_slides[viewer->_index] != media) return;
            viewer->_photo.image = image;
            viewer->_status.text = image ? nil : @"Фото недоступно";
        }];
    } else _status.text = @"Вложение недоступно";
}

- (void)finished:(NSNotification *)notification {
    if (notification.object != _player) return;
    if ([notification.userInfo[MPMoviePlayerPlaybackDidFinishReasonUserInfoKey] integerValue] == MPMovieFinishReasonPlaybackError) {
        [self stopMovie];
        _status.text = @"Не удалось воспроизвести видео";
    }
}

- (void)close {
    _closed = YES;
    [self stopMovie];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)dealloc { _zoom.delegate = nil; [[NSNotificationCenter defaultCenter] removeObserver:self]; }
@end
