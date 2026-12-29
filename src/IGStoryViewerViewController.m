#import "IGStoryViewerViewController.h"
#import "IGWarp.h"
#import "IGAPIClient.h"
#import "IGErrorText.h"
#import "IGImageLoader.h"
#import "IGCommentsViewController.h"
#import "IGStoryActions.h"
#import "IGSharePanel.h"
#import "IGStoryAudienceController.h"
#import "IGMediaDetailViewController.h"
#import "IGSession.h"
#import "IGProfileAPI.h"
#import "IGProfileViewController.h"
#import <QuartzCore/QuartzCore.h>
#import <MediaPlayer/MediaPlayer.h>

static const NSUInteger IGPrefetchLimit = 2 * 1024 * 1024;

static NSString *IGCountLabel(NSNumber *number) {
    if (!number) return @"";
    NSInteger n = number.integerValue;
    if (n < 10000) return number.stringValue;
    return [NSString stringWithFormat:@"%.1f %@",n >= 1000000 ? n/1000000.0 : n/1000.0,n >= 1000000 ? @"млн" : @"тыс."];
}

// Vector icons keep the controls legible on systems missing newer glyphs.
static UIImage *IGReelIcon(NSInteger index, BOOL active) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(32,32),NO,0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    UIColor *color = !active ? [UIColor whiteColor] : index == 0 ? [UIColor redColor] :
        index == 2 ? [UIColor colorWithRed:0.69 green:0.42 blue:1 alpha:1] : [UIColor whiteColor];
    [color setStroke]; [color setFill];
    CGContextSetLineWidth(c,2.2);
    CGContextSetLineCap(c,kCGLineCapRound);
    CGContextSetLineJoin(c,kCGLineJoinRound);
    if (index == 0) {
        CGContextMoveToPoint(c,16,28);
        CGContextAddCurveToPoint(c,-11,10,9,-3,16,9);
        CGContextAddCurveToPoint(c,23,-3,43,10,16,28);
    } else if (index == 1) {
        CGContextMoveToPoint(c,27,21);
        CGContextAddCurveToPoint(c,35,4,11,-4,5,10);
        CGContextAddCurveToPoint(c,0,21,11,32,22,26);
        CGContextAddLineToPoint(c,29,28);
        CGContextClosePath(c);
    } else if (index == 2) {
        CGPoint arrows[] = {{4,16},{4,11},{8,7},{22,7},{18,3},{22,7},{18,11}};
        CGContextAddLines(c,arrows,7);
        for (int i=0;i<7;i++) arrows[i] = CGPointMake(32-arrows[i].x,32-arrows[i].y);
        CGContextAddLines(c,arrows,7);
        if (active) {
            CGPoint check[] = {{12,16},{15,19},{20,14}};
            CGContextAddLines(c,check,3);
        }
    } else if (index == 3) {
        CGPoint plane[] = {{3,6},{29,4},{19,29},{14,17},{3,6},{14,17},{29,4}};
        CGContextAddLines(c,plane,7);
    } else {
        CGPoint mark[] = {{6,28},{6,4},{26,4},{26,28},{16,21},{6,28}};
        CGContextAddLines(c,mark,6);
    }
    CGContextDrawPath(c,active && (index==0 || index==4) ? kCGPathFillStroke : kCGPathStroke);
    UIImage *icon = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return icon;
}

@interface IGStoryViewerViewController () <NSURLConnectionDataDelegate, UIActionSheetDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) NSURLConnection *prefetch;
@property (nonatomic, strong) UIButton *bookmark, *commentBar, *follow, *authorButton;
@property (nonatomic, strong) UILabel *caption, *stateLabel;
@property (nonatomic, strong) UISlider *seek;
@property (nonatomic) BOOL resumeSeek, fast;
@property (nonatomic, strong) NSMutableSet *pendingSaves, *pendingFollows;
@property (nonatomic, strong) NSMutableData *buffer;
@property (nonatomic) NSUInteger expected;
@property (nonatomic, strong) NSURL *cachedFile;
@property (nonatomic, strong) NSURL *secondFile;
@property (nonatomic, copy) NSString *secondURL;
@property (nonatomic, copy) NSArray *hiddenReels;
@property (nonatomic) NSUInteger reelAccount;
@property (nonatomic, strong) NSURL *playingFile;
@property (nonatomic, copy) NSString *cachedURL;
@property (nonatomic, strong) UIView *segments;
@property (nonatomic, strong) UIView *fill;
@property (nonatomic) NSTimeInterval photoElapsed;
@property (nonatomic) NSTimeInterval lastTick;
@property (nonatomic) BOOL held;
@property (nonatomic) BOOL replying;
@property (nonatomic) BOOL returningFromComments;
@property (nonatomic, strong) UIButton *primary;
@property (nonatomic, strong) UIButton *secondary;
@property (nonatomic, strong) UIButton *share;
@property (nonatomic, strong) UIButton *repost;
@property (nonatomic, strong) NSMutableSet *usedCursors;
@property (nonatomic, strong) NSMutableSet *pendingLikes;
@property (nonatomic, strong) IGStoryTrayItem *trayItem;
@property (nonatomic, strong) NSArray *items;
@property (nonatomic, assign) NSInteger index;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) MPMoviePlayerController *moviePlayer;
@property (nonatomic, copy) NSArray *authors;
@property (nonatomic) NSInteger author;
@property (nonatomic) NSUInteger generation;
@property (nonatomic) BOOL loading;
@property (nonatomic) BOOL clips;
@property (nonatomic, copy) NSString *cursor;
@property (nonatomic, strong) NSTimer *advanceTimer;
@end

@implementation IGStoryViewerViewController

- (instancetype)initWithTrayItem:(IGStoryTrayItem *)trayItem {
    return [self initWithTrayItems:@[trayItem] index:0];
}

- (instancetype)initWithTrayItems:(NSArray *)authors index:(NSInteger)index {
    self = [super init];
    if (self) {
        _authors = [authors copy];
        _author = index;
        _trayItem = _authors[index];
    }
    return self;
}

- (instancetype)initWithClips:(NSArray *)clips index:(NSInteger)index nextMaxId:(NSString *)cursor {
    self = [super init];
    if (self) {
        _clips = YES;
        _reelAccount = [IGSession sharedSession].accountGeneration;
        _hiddenReels = [[IGSession sharedSession] localIDs:@"IGHiddenReels"];
        _items = [clips copy];
        _index = index;
        _cursor = [cursor copy];
        _usedCursors = [NSMutableSet set];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.title = self.trayItem.username;

    self.imageView = [[UIImageView alloc] initWithFrame:self.view.bounds];
    self.imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.imageView.contentMode = UIViewContentModeScaleAspectFit;
    self.imageView.backgroundColor = [UIColor blackColor];
    self.imageView.userInteractionEnabled = YES;
    UITapGestureRecognizer *storyTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapStory:)];
    [self.imageView addGestureRecognizer:storyTap];
    if (self.clips) {
        UITapGestureRecognizer *twice = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(doubleLike:)];
        twice.numberOfTapsRequired = 2;
        [self.imageView addGestureRecognizer:twice];
        [storyTap requireGestureRecognizerToFail:twice];
    }
    {
        UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(holdStory:)];
        hold.minimumPressDuration = 0.22;
        [self.imageView addGestureRecognizer:hold];
        [storyTap requireGestureRecognizerToFail:hold];
    }
    UISwipeGestureRecognizer *swipeNext = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipeNext)];
    swipeNext.direction = self.clips ? UISwipeGestureRecognizerDirectionUp : UISwipeGestureRecognizerDirectionLeft;
    [self.imageView addGestureRecognizer:swipeNext];
    UISwipeGestureRecognizer *swipePrev = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipePrev)];
    swipePrev.direction = self.clips ? UISwipeGestureRecognizerDirectionDown : UISwipeGestureRecognizerDirectionRight;
    [self.imageView addGestureRecognizer:swipePrev];
    if (!self.clips) {
        for (NSNumber *direction in @[@(UISwipeGestureRecognizerDirectionUp), @(UISwipeGestureRecognizerDirectionDown)]) {
            UISwipeGestureRecognizer *vertical = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipeStoryVertical:)];
            vertical.direction = direction.unsignedIntegerValue;
            [self.imageView addGestureRecognizer:vertical];
        }
    }
    [self.view addSubview:self.imageView];

    self.titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 24, MAX(10, self.view.bounds.size.width - 32), 24)];
    self.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    self.titleLabel.textColor = [UIColor whiteColor];
    self.titleLabel.backgroundColor = [UIColor clearColor];
    self.titleLabel.text = self.trayItem.username;
    self.titleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:self.titleLabel];

    UIButton *closeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    closeButton.frame = CGRectMake(self.view.bounds.size.width - 52, 16, 40, 40);
    closeButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [closeButton setTitle:@"✕" forState:UIControlStateNormal];
    [closeButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    closeButton.titleLabel.font = [UIFont systemFontOfSize:22];
    [closeButton addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:closeButton];
    if (self.clips) {
        UIButton *menu = [self button:@selector(clipMenu:)];
        menu.frame = CGRectMake(10,20,42,40);
        [menu setTitle:@"•••" forState:UIControlStateNormal];
    }

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, MAX(10, self.view.bounds.size.width - 40), 60)];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.textColor = [UIColor lightGrayColor];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.font = [UIFont systemFontOfSize:14];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.statusLabel.text = @"Загружаю сторис…";
    [self.view addSubview:self.statusLabel];

    self.pendingLikes = [NSMutableSet set];
    self.primary = [self button:self.clips ? @selector(toggleLike) : @selector(reply)];
    self.secondary = [self button:self.clips ? @selector(comments) : @selector(react)];
    self.share = [self button:@selector(shareClip)];
    [self.share setTitle:@"Direct" forState:UIControlStateNormal];
    self.share.hidden = !self.clips;
    self.commentBar = [self button:self.clips ? @selector(comments) : @selector(storyComments)];
    [self.commentBar setTitle:self.clips ? @"Добавить комментарий…" : @"Комментарии" forState:UIControlStateNormal];
    self.commentBar.layer.borderWidth = 1;
    self.commentBar.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.4].CGColor;
    self.commentBar.hidden = !self.clips;
    if (self.clips) {
        self.repost = [self button:@selector(repostClip)];
        self.repost.accessibilityLabel = @"Репост";
        self.pendingSaves = [NSMutableSet set];
        self.pendingFollows = [NSMutableSet set];
        self.bookmark = [self button:@selector(saveClip)];
        self.follow = [self button:@selector(followClip)];
        self.follow.layer.cornerRadius = 8;
        self.follow.layer.borderWidth = 1;
        self.follow.layer.borderColor = [UIColor whiteColor].CGColor;
        self.authorButton = [self button:@selector(openAuthor)];
        self.authorButton.clipsToBounds = YES;
        self.authorButton.imageView.contentMode = UIViewContentModeScaleAspectFill;
        self.caption = [UILabel new];
        self.stateLabel = [UILabel new];
        for (UILabel *label in @[self.caption,self.stateLabel,self.titleLabel]) {
            label.backgroundColor = [UIColor clearColor];
            label.textColor = [UIColor whiteColor];
            label.shadowColor = [UIColor blackColor];
            label.shadowOffset = CGSizeMake(0,1);
            [self.view addSubview:label];
        }
        self.caption.font = [UIFont systemFontOfSize:14];
        self.caption.numberOfLines = 2;
        self.stateLabel.textAlignment = NSTextAlignmentCenter;
        self.stateLabel.font = [UIFont boldSystemFontOfSize:16];
        self.seek = [UISlider new];
        self.seek.minimumTrackTintColor = [UIColor whiteColor];
        self.seek.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.35];
        [self.seek addTarget:self action:@selector(seekStart) forControlEvents:UIControlEventTouchDown];
        [self.seek addTarget:self action:@selector(seekMove) forControlEvents:UIControlEventValueChanged];
        [self.seek addTarget:self action:@selector(seekEnd) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
        [self.view addSubview:self.seek];
        for (UIButton *action in [self rail]) {
            action.backgroundColor = [UIColor clearColor];
            action.layer.shadowColor = [UIColor blackColor].CGColor;
            action.layer.shadowRadius = 2;
            action.layer.shadowOpacity = 0.85;
            action.layer.shadowOffset = CGSizeMake(0,1);
            action.titleLabel.font = [UIFont boldSystemFontOfSize:12];
            [action setTitle:@"" forState:UIControlStateNormal];
        }
    }
    self.segments = [[UIView alloc] init];
    self.segments.userInteractionEnabled = NO;
    [self.view addSubview:self.segments];
    if (self.clips) [self showCurrentItem];
    else [self loadAuthor:self.author backwards:NO];
}

- (UIButton *)button:(SEL)selector {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.backgroundColor = [UIColor colorWithWhite:0 alpha:0.58];
    button.layer.cornerRadius = 20;
    button.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    [button addTarget:self action:selector forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];
    return button;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width, y = self.view.bounds.size.height - 56;
    if (self.clips) {
        CGFloat step = MIN(76,floor((y-80)/5));
        NSInteger i = 0;
        for (UIButton *button in [self rail]) {
            button.frame = CGRectMake(w-66,y-34-(5-i++)*step,64,step);
            [button viewWithTag:811].frame = CGRectMake(17,MAX(0,(step-46)/2),30,MIN(30,step-14));
            [button viewWithTag:812].frame = CGRectMake(0,(step+MIN(30,step-14)-14)/2,64,14);
        }
        self.stateLabel.frame = CGRectMake(50,26,w-106,30);
        self.seek.frame = CGRectMake(10,y-35,w-20,34);
        self.commentBar.frame = CGRectMake(14,y,w-28,44);
        self.commentBar.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        self.commentBar.contentEdgeInsets = UIEdgeInsetsMake(0,16,0,0);
        self.authorButton.frame = CGRectMake(12,y-122,40,40);
        self.titleLabel.frame = CGRectMake(58,y-114,w-216,24);
        self.follow.frame = CGRectMake(w-154,y-118,86,32);
        self.caption.frame = CGRectMake(14,y-78,w-84,40);
    } else {
        CGFloat width = (w-76)/2;
        self.primary.frame = CGRectMake(8,y,width,44);
        self.commentBar.frame = CGRectMake(14+width,y,width,44);
        self.secondary.frame = CGRectMake(w-54,y,46,44);
        self.titleLabel.frame = CGRectMake(16,30,w-76,24);
    }
    self.segments.frame = CGRectMake(10, 22, w - 20, 3);
    NSUInteger count = self.segments.subviews.count;
    if (!count) return;
    CGFloat width = (w - 20) / count;
    NSUInteger i = 0;
    for (UIView *bar in self.segments.subviews)
        bar.frame = CGRectMake(width * i++, 0, width * 0.9, 3);
}

- (NSArray *)rail { return @[self.primary,self.secondary,self.repost,self.share,self.bookmark]; }
- (void)updateButtons {
    if (self.clips) {
        IGMedia *clip = self.items[self.index];
        self.primary.enabled = ![self.pendingLikes containsObject:clip.pk];
        NSArray *values = @[IGCountLabel(@(clip.likeCount)),IGCountLabel(@(clip.commentCount)),IGCountLabel(clip.repostCount),IGCountLabel(clip.shareCount),IGCountLabel(clip.saveCount)];
        NSArray *labels = @[@"Нравится",@"Комментарии",@"Репост",@"Поделиться",@"Сохранить"];
        NSInteger i = 0;
        for (UIButton *button in [self rail]) {
            UIImageView *icon = (UIImageView *)[button viewWithTag:811];
            UILabel *count = (UILabel *)[button viewWithTag:812];
            if (!icon) {
                icon = [UIImageView new]; icon.tag = 811;
                icon.contentMode = UIViewContentModeScaleAspectFit;
                [button addSubview:icon];
                count = [UILabel new]; count.tag = 812;
                count.font = [UIFont boldSystemFontOfSize:12];
                count.textColor = [UIColor whiteColor];
                count.backgroundColor = [UIColor clearColor];
                count.textAlignment = NSTextAlignmentCenter;
                [button addSubview:count];
            }
            BOOL active = (i==0 && clip.userLiked) || (i==2 && clip.reposted) || (i==4 && clip.saved);
            icon.image = IGReelIcon(i,active);
            count.text = values[i];
            button.accessibilityLabel = labels[i++];
            button.accessibilityValue = count.text;
        }
        self.stateLabel.text = clip.reposted ? @"Репост сделан" : @"Reels";
        self.caption.text = clip.caption;
        self.bookmark.enabled = ![self.pendingSaves containsObject:clip.pk];
        self.follow.hidden = !clip.userPk.length || [clip.userPk isEqual:[IGSession sharedSession].dsUserId];
        self.follow.enabled = !clip.followingAuthor && ![self.pendingFollows containsObject:clip.userPk ?: @""];
        [self.follow setTitle:clip.followingAuthor ? @"Подписки" : @"Подписаться" forState:UIControlStateNormal];
        return;
    }
    BOOL mine = [self.trayItem.userPk isEqualToString:[IGSession sharedSession].dsUserId];
    self.primary.hidden = self.secondary.hidden = !self.items.count || !self.trayItem.userPk.length ||
        [self.trayItem.trayId hasPrefix:@"highlight:"];
    self.commentBar.hidden = self.primary.hidden;
    if (self.primary.hidden) return;
    IGStoryItem *story = self.items[self.index];
    self.commentBar.hidden = !story.canComment && !story.publicComments.count;
    self.secondary.hidden = mine;
    self.secondary.enabled = story.pk.length && ![self.pendingLikes containsObject:story.pk];
    [self.primary setTitle:mine ? @"Зрители" : @"Ответить в Direct" forState:UIControlStateNormal];
    [self.secondary setTitle:story.liked ? @"♥" : @"♡" forState:UIControlStateNormal];
    [self.secondary setTitleColor:story.liked ? [UIColor redColor] : [UIColor whiteColor] forState:UIControlStateNormal];
    self.secondary.titleLabel.font = [UIFont systemFontOfSize:26];
}

- (void)reportError:(NSError *)error {
    if (!self.view.window || !error) return;
    [[[UIAlertView alloc] initWithTitle:@"Ошибка" message:IGLocalizedErrorText(error)
        delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
}

- (void)doubleLike:(UITapGestureRecognizer *)tap {
    if (!self.clips || self.loading || self.replying || !self.items.count || self.reelAccount != [IGSession sharedSession].accountGeneration) return;
    IGMedia *clip = self.items[self.index];
    if (!clip.userLiked) [self toggleLike];
    UIImageView *heart = [[UIImageView alloc] initWithImage:IGReelIcon(0,YES)];
    heart.bounds = CGRectMake(0,0,96,96);
    heart.center = [tap locationInView:self.imageView];
    [self.imageView addSubview:heart];
    [UIView animateWithDuration:0.5 animations:^{
        heart.transform = CGAffineTransformMakeScale(1.45,1.45);
        heart.alpha = 0;
    } completion:^(BOOL finished) { [heart removeFromSuperview]; }];
}
- (void)clipMenu:(UIButton *)button {
    if (self.loading || self.replying || !self.items.count) return;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:@"Только на этом устройстве" delegate:self
        cancelButtonTitle:@"Отмена" destructiveButtonTitle:nil otherButtonTitles:@"Не интересно · скрыть ролик",nil];
    sheet.tag = self.generation;
    [sheet showFromRect:button.bounds inView:button animated:YES];
}
- (void)actionSheet:(UIActionSheet *)sheet didDismissWithButtonIndex:(NSInteger)index {
    if (index == 0 && sheet.tag == (NSInteger)self.generation && self.reelAccount == [IGSession sharedSession].accountGeneration) [self hideClip];
}
- (void)hideClip {
    IGMedia *clip = self.items[self.index];
    if (!clip.pk.length) return;
    NSMutableArray *hidden = [self.hiddenReels mutableCopy];
    [hidden addObject:clip.pk];
    if (hidden.count > 500) [hidden removeObjectAtIndex:0];
    if (![[IGSession sharedSession] saveLocalIDs:hidden key:@"IGHiddenReels"]) {
        self.statusLabel.hidden = NO;
        self.statusLabel.text = @"Не удалось скрыть ролик";
        return;
    }
    self.hiddenReels = hidden;
    NSMutableArray *items = [self.items mutableCopy];
    [items removeObjectAtIndex:self.index];
    self.items = items;
    if (!items.count) { [self closeTapped]; return; }
    self.index = MIN(self.index,(NSInteger)items.count-1);
    [self showCurrentItem];
}
- (void)toggleLike {
    IGMedia *clip = self.items[self.index];
    if ([self.pendingLikes containsObject:clip.pk]) return;
    [self.pendingLikes addObject:clip.pk];
    [self updateButtons];
    BOOL liked = !clip.userLiked;
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] setLiked:liked mediaId:clip.mediaId completion:^(NSError *error) {
        [weakSelf.pendingLikes removeObject:clip.pk];
        if (!error) {
            clip.userLiked = liked;
            clip.likeCount = MAX(0, clip.likeCount + (liked ? 1 : -1));
        }
        if (weakSelf.items[weakSelf.index] == clip) {
            [weakSelf updateButtons];
            [weakSelf reportError:error];
        }
    }];
}

- (void)repostClip {
    if (self.loading || self.presentedViewController || !self.items.count) return;
    IGMedia *clip = self.items[self.index];
    BOOL playing = self.moviePlayer.playbackState == MPMoviePlaybackStatePlaying;
    [self.moviePlayer pause];
    __weak typeof(self) weakSelf = self;
    [IGRepostPanel show:clip inView:self.view closed:^{
        [weakSelf updateButtons];
        if (playing && weakSelf.view.window) [weakSelf.moviePlayer play];
    }];
}

- (void)saveClip {
    IGMedia *clip = self.items[self.index];
    if (!clip.pk.length || [self.pendingSaves containsObject:clip.pk]) return;
    [self.pendingSaves addObject:clip.pk];
    self.bookmark.enabled = NO;
    [[IGAPIClient sharedClient] setSaved:!clip.saved media:clip completion:^(NSError *error) {
        [self.pendingSaves removeObject:clip.pk];
        if (!error && clip.saveCount) clip.saveCount = @(MAX(0,clip.saveCount.integerValue+(clip.saved ? 1 : -1)));
        [self updateButtons];
        [self reportError:error];
    }];
}
- (void)followClip {
    IGMedia *clip = self.items[self.index];
    if (!clip.userPk.length || !self.follow.enabled) return;
    [self.pendingFollows addObject:clip.userPk];
    self.follow.enabled = NO;
    [[IGAPIClient sharedClient] setFollowing:YES userId:clip.userPk completion:^(NSError *error) {
        [self.pendingFollows removeObject:clip.userPk];
        if (!error) for (IGMedia *item in self.items) if ([item.userPk isEqual:clip.userPk]) item.followingAuthor = YES;
        [self updateButtons];
        [self reportError:error];
    }];
}
- (void)openAuthor {
    IGMedia *clip = self.items[self.index];
    if (!clip.userPk.length || self.presentedViewController || self.loading) return;
    [self presentPage:[[IGProfileViewController alloc] initWithUserId:clip.userPk username:clip.username]];
}
- (void)storyComments {
    if (self.loading || !self.items.count || self.presentedViewController) return;
    IGStoryItem *story = self.items[self.index];
    if (!story.pk.length) return;
    IGMedia *media = [IGMedia new];
    media.mediaId = [story.pk componentsSeparatedByString:@"_"][0];
    IGCommentsViewController *page = [[IGCommentsViewController alloc] initWithMedia:media];
    page.story = story;
    [self presentPage:page];
}
- (void)comments {
    if (self.loading || self.presentedViewController) return;
    [self presentPage:[[IGCommentsViewController alloc] initWithMedia:self.items[self.index]]];
}
- (void)presentPage:(UIViewController *)comments {
    comments.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeComments)];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:comments];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    self.returningFromComments = YES;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)closeComments {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)shareClip {
    if (self.loading || self.replying || !self.items.count) return;
    self.replying = YES;
    BOOL resume = self.moviePlayer.playbackState == MPMoviePlaybackStatePlaying;
    [self.moviePlayer pause];
    __weak typeof(self) weakSelf = self;
    [IGSharePanel showMedia:self.items[self.index] on:self closed:^{
        weakSelf.replying = NO;
        if (resume && weakSelf.view.window) [weakSelf.moviePlayer play];
    }];
}

- (void)reply {
    if (self.primary.hidden || self.replying) return;
    if ([self.trayItem.userPk isEqual:[IGSession sharedSession].dsUserId]) [self showStoryViewers];
    else [self composeReply:@""];
}
- (void)showStoryViewers {
    if (!self.items.count || self.replying || ![self.trayItem.userPk isEqual:[IGSession sharedSession].dsUserId]) return;
    if (self.presentedViewController) return;
    IGStoryAudienceController *audience = [IGStoryAudienceController new];
    audience.stories = self.items;
    audience.selected = self.index;
    __weak typeof(self) weakSelf = self;
    audience.selectionChanged = ^(NSInteger index) { weakSelf.index = index; };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:audience];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    self.returningFromComments = YES;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)react {
    if (self.secondary.hidden || !self.items.count || !self.secondary.enabled) return;
    IGStoryItem *story = self.items[self.index];
    BOOL liked = !story.liked;
    [self.pendingLikes addObject:story.pk];
    [self updateButtons];
    [[IGAPIClient sharedClient] likeStory:story.pk author:self.trayItem.userPk liked:liked completion:^(NSError *error) {
        [self.pendingLikes removeObject:story.pk];
        if (!error) story.liked = liked;
        if (self.items.count && self.items[self.index] == story) {
            [self updateButtons];
            [self reportError:error];
        }
    }];
}

- (void)composeReply:(NSString *)text {
    if (self.replying || !self.items.count) return;
    self.replying = YES;
    [self.moviePlayer pause];
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:self.trayItem.username message:@"Ответ на историю в Direct"
        delegate:self cancelButtonTitle:@"Отмена" otherButtonTitles:@"Отправить", nil];
    alert.alertViewStyle = UIAlertViewStylePlainTextInput;
    [alert textFieldAtIndex:0].text = text;
    alert.tag = self.generation;
    [alert show];
}

- (void)alertView:(UIAlertView *)alert didDismissWithButtonIndex:(NSInteger)index {
    self.replying = NO;
    if (!self.held) [self.moviePlayer play];
    NSString *text = [[alert textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (index != 1 || !text.length || alert.tag != (NSInteger)self.generation) return;
    IGStoryItem *story = self.items[self.index];
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] replyToStory:story.pk author:self.trayItem.userPk text:text completion:^(NSError *error) {
        [weakSelf reportError:error];
    }];
}

- (void)stopPlayback {
    self.fast = NO;
    self.seek.value = 0;
    self.seek.enabled = NO;
    self.generation++;
    self.held = NO;
    self.photoElapsed = 0;
    self.fill = nil;
    for (UIView *bar in self.segments.subviews) [bar removeFromSuperview];
    [self.advanceTimer invalidate];
    self.advanceTimer = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:MPMoviePlayerPlaybackDidFinishNotification object:nil];
    [self.moviePlayer stop];
    [self.moviePlayer.view removeFromSuperview];
    self.moviePlayer = nil;
    if (self.playingFile) [[NSFileManager defaultManager] removeItemAtURL:self.playingFile error:nil];
    self.playingFile = nil;
    self.imageView.image = nil;
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self cancelPrefetch];
    [self stopPlayback];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.returningFromComments) {
        self.returningFromComments = NO;
        [self showCurrentItem];
    }
}

- (void)loadAuthor:(NSInteger)author backwards:(BOOL)backwards {
    if (author < 0) return;
    if (author >= (NSInteger)self.authors.count) { [self closeTapped]; return; }
    [self stopPlayback];
    self.author = author;
    self.trayItem = self.authors[author];
    self.titleLabel.text = self.trayItem.username;
    self.statusLabel.hidden = NO;
    self.statusLabel.text = @"Загружаю сторис…";
    self.items = @[];
    [self updateButtons];
    self.index = 0;
    NSUInteger generation = self.generation;
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] fetchReelItemsForTrayId:self.trayItem.trayId completion:^(NSArray *items, NSError *error) {
        if (!weakSelf || weakSelf.generation != generation) return;
        if (error) {
            weakSelf.statusLabel.text = IGLocalizedErrorText(error);
            return;
        }
        weakSelf.items = items ?: @[];
        weakSelf.statusLabel.hidden = [weakSelf.items count] > 0;
        if ([weakSelf.items count] == 0) {
            weakSelf.statusLabel.text = @"Сторис больше нет";
            return;
        }
        weakSelf.index = backwards ? (NSInteger)items.count - 1 : 0;
        [weakSelf showCurrentItem];
    }];
}

- (void)showCurrentItem {
    if (self.index < 0 || self.index >= (NSInteger)[self.items count]) {
        [self closeTapped];
        return;
    }
    [self stopPlayback];
    [self updateButtons];
    self.statusLabel.hidden = YES;
    if (self.clips) {
        IGMedia *clip = self.items[self.index];
        self.titleLabel.text = clip.username;
        [self.authorButton setImage:nil forState:UIControlStateNormal];
        self.authorButton.accessibilityLabel = clip.username;
        if (clip.profilePicURL.length) {
            NSUInteger generation = self.generation;
            [[IGImageLoader sharedLoader] loadImageForURL:clip.profilePicURL maxPixel:96 completion:^(UIImage *image) {
                if (generation == self.generation) [self.authorButton setImage:image forState:UIControlStateNormal];
            }];
        }
        [self playVideoURL:clip.videoURL];
        return;
    }
    IGStoryItem *item = self.items[self.index];
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        UIView *bar = [[UIView alloc] init];
        bar.backgroundColor = [UIColor colorWithWhite:1 alpha:i < self.index ? 1 : 0.35];
        [self.segments addSubview:bar];
        if (i == self.index) {
            self.fill = [[UIView alloc] init];
            self.fill.backgroundColor = [UIColor whiteColor];
            [bar addSubview:self.fill];
        }
    }
    [self.view setNeedsLayout];
    NSString *counter = [NSString stringWithFormat:@"%@ \u00b7 %ld/%ld", self.trayItem.username ?: @"",
                         (long)(self.index + 1), (long)[self.items count]];
    BOOL close = item.closeFriends;
    self.titleLabel.text = close ? [@"★ Близкие друзья · " stringByAppendingString:counter] : counter;
    self.titleLabel.backgroundColor = close ? [UIColor colorWithRed:0.05 green:0.51 blue:0.20 alpha:0.95] : [UIColor clearColor];
    self.titleLabel.adjustsFontSizeToFitWidth = YES;
    if (item.isVideo && [item.videoURL length] > 0) {
        [self playVideoURL:item.videoURL];
        return;
    }
    if ([item.imageURL length] > 0) {
        NSUInteger generation = self.generation;
        __weak typeof(self) weakSelf = self;
        [[IGImageLoader sharedLoader] loadImageForURL:item.imageURL maxPixel:1080 completion:^(UIImage *image) {
            if (!weakSelf || weakSelf.generation != generation) return;
            weakSelf.imageView.image = image;
            if (!image) [weakSelf showFailure];
            else [weakSelf startClock];
        }];
    } else [self showFailure];
}

- (void)showFailure {
    self.statusLabel.hidden = NO;
    self.statusLabel.text = @"Не удалось открыть. Листайте дальше.";
}

- (void)didReceiveMemoryWarning {
    [super didReceiveMemoryWarning];
    [self cancelPrefetch];
}

- (void)cancelPrefetch {
    if (self.secondFile) [[NSFileManager defaultManager] removeItemAtURL:self.secondFile error:nil];
    self.secondFile = nil;
    self.secondURL = nil;
    [self.prefetch cancel];
    self.prefetch = nil;
    self.buffer = nil;
    self.cachedURL = nil;
    if (self.cachedFile) [[NSFileManager defaultManager] removeItemAtURL:self.cachedFile error:nil];
    self.cachedFile = nil;
}

- (void)prefetchNext {
    if (self.cachedFile) [self prefetchOffset:2];
    else [self prefetchOffset:1];
}
- (void)prefetchOffset:(NSInteger)offset {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"IGDataSaver"] ||
        self.index + offset >= (NSInteger)self.items.count) return;
    IGMedia *next = self.items[self.index + offset];
    NSURL *url = next.videoURL.length ? IGWarpMediaURL([NSURL URLWithString:next.videoURL]) : nil;
    if (![url.scheme.lowercaseString isEqualToString:@"https"] ||
        ![url.pathExtension.lowercaseString isEqualToString:@"mp4"]) return;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:10];
    request.HTTPShouldHandleCookies = NO;
    if (offset == 1) self.cachedURL = next.videoURL;
    else self.secondURL = next.videoURL;
    self.prefetch = [[NSURLConnection alloc] initWithRequest:request delegate:self];
}

- (NSCachedURLResponse *)connection:(NSURLConnection *)connection willCacheResponse:(NSCachedURLResponse *)response {
    return nil;
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if (connection != self.prefetch) return;
    long long length = response.expectedContentLength;
    if (![response isKindOfClass:[NSHTTPURLResponse class]] || [(NSHTTPURLResponse *)response statusCode] != 200 ||
        length <= 0 || length > IGPrefetchLimit || ![response.MIMEType isEqualToString:@"video/mp4"]) {
        [self discardPendingPrefetch];
        return;
    }
    self.expected = (NSUInteger)length;
    self.buffer = [NSMutableData dataWithCapacity:self.expected];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    if (connection != self.prefetch) return;
    if (!self.buffer || data.length > self.expected - self.buffer.length) { [self discardPendingPrefetch]; return; }
    [self.buffer appendData:data];
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    if (connection == self.prefetch) [self discardPendingPrefetch];
}
- (void)discardPendingPrefetch {
    [self.prefetch cancel];
    self.prefetch = nil;
    self.buffer = nil;
    self.secondURL = nil;
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    if (connection != self.prefetch) return;
    NSString *name = [[[NSUUID UUID] UUIDString] stringByAppendingPathExtension:@"mp4"];
    NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    BOOL second = self.secondURL.length > 0;
    if (self.buffer.length == self.expected && [self.buffer writeToURL:file atomically:YES]) {
        if (second) self.secondFile = file;
        else self.cachedFile = file;
    }
    self.buffer = nil;
    self.prefetch = nil;
    if (!second && self.cachedFile) [self prefetchOffset:2];
}

- (void)playVideoURL:(NSString *)urlString {
    NSURL *url = urlString.length ? IGWarpMediaURL([NSURL URLWithString:urlString]) : nil;
    if (!url) { [self showFailure]; return; }
    NSURL *promote = nil;
    NSString *promotedURL = nil;
    if ([urlString isEqualToString:self.cachedURL] && self.cachedFile) {
        self.playingFile = self.cachedFile;
        self.cachedFile = nil;
        url = self.playingFile;
        if (self.secondFile && self.index+1 < (NSInteger)self.items.count &&
            [self.secondURL isEqual:[(IGMedia *)self.items[self.index+1] videoURL]]) {
            promote = self.secondFile;
            promotedURL = self.secondURL;
            self.secondFile = nil;
        }
    }
    [self cancelPrefetch];
    self.cachedFile = promote;
    self.cachedURL = promotedURL;
    MPMoviePlayerController *player = [[MPMoviePlayerController alloc] initWithContentURL:url];
    self.moviePlayer = player;
    player.controlStyle = MPMovieControlStyleNone;
    player.scalingMode = MPMovieScalingModeAspectFit;
    CGRect videoBounds = self.imageView.bounds;
    if (self.clips) videoBounds.size.height = MAX(1,videoBounds.size.height-72);
    player.view.frame = videoBounds;
    player.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    player.view.userInteractionEnabled = NO;
    [self.imageView addSubview:player.view];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(movieDidFinish:)
                                                 name:MPMoviePlayerPlaybackDidFinishNotification object:player];
    player.shouldAutoplay = NO;
    [player prepareToPlay];
    if (!self.held && !self.replying) [player play];
    if (self.clips) [self prefetchNext];
    [self startClock];
}

- (void)movieDidFinish:(NSNotification *)notification {
    if (notification.object != self.moviePlayer) return;
    if ([notification.userInfo[MPMoviePlayerPlaybackDidFinishReasonUserInfoKey] integerValue] != MPMovieFinishReasonPlaybackEnded) {
        BOOL retryRemote = self.playingFile != nil;
        [self stopPlayback];
        if (retryRemote) {
            IGMedia *clip = self.items[self.index];
            [self playVideoURL:clip.videoURL];
            return;
        }
        [self showFailure];
        return;
    }
    if (self.clips) {
        self.moviePlayer.currentPlaybackTime = 0;
        [self.moviePlayer play];
    } else [self advance];
}

- (void)startClock {
    self.lastTick = [NSDate timeIntervalSinceReferenceDate];
    self.advanceTimer = [NSTimer scheduledTimerWithTimeInterval:0.1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}

- (void)tick:(NSTimer *)timer {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSTimeInterval delta = now - self.lastTick;
    self.lastTick = now;
    if (self.held || self.replying || [UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    if (self.clips) {
        double duration = self.moviePlayer.duration;
        self.seek.enabled = isfinite(duration) && duration > 0;
        if (!self.seek.tracking && self.seek.enabled) self.seek.value = MAX(0,self.moviePlayer.currentPlaybackTime/duration);
        return;
    }
    double progress = 0;
    if (self.moviePlayer) {
        if (self.moviePlayer.duration > 0) progress = self.moviePlayer.currentPlaybackTime / self.moviePlayer.duration;
    } else {
        self.photoElapsed += MAX(0, MIN(delta, 0.25));
        progress = self.photoElapsed / 5.0;
        if (progress >= 1) { [self advance]; return; }
    }
    self.fill.frame = CGRectMake(0, 0, self.fill.superview.bounds.size.width * MAX(0, MIN(progress, 1)), 3);
}

- (void)seekStart {
    self.resumeSeek = self.moviePlayer.playbackState == MPMoviePlaybackStatePlaying;
    [self.moviePlayer pause];
}
- (void)seekMove {
    if (self.moviePlayer.duration > 0 && isfinite(self.moviePlayer.duration))
        self.moviePlayer.currentPlaybackTime = self.seek.value * MAX(0,self.moviePlayer.duration-0.1);
}
- (void)seekEnd {
    [self seekMove];
    if (self.resumeSeek) [self.moviePlayer play];
    self.resumeSeek = NO;
}
- (void)holdStory:(UILongPressGestureRecognizer *)gesture {
    if (self.clips) {
        if (gesture.state == UIGestureRecognizerStateBegan && self.moviePlayer.playbackState == MPMoviePlaybackStatePlaying) {
            self.fast = YES;
            self.moviePlayer.currentPlaybackRate = 2.0;
            self.stateLabel.text = @"×2";
        } else if (self.fast && (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled)) {
            self.moviePlayer.currentPlaybackRate = 1.0;
            self.fast = NO;
            [self updateButtons];
        }
        return;
    }
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.held = YES;
        [self.moviePlayer pause];
    } else if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        self.held = NO;
        if (!self.replying) [self.moviePlayer play];
    }
}

- (void)tapStory:(UITapGestureRecognizer *)gesture {
    if (self.clips) {
        if (!self.statusLabel.hidden) [self advance];
        else if (self.moviePlayer.playbackState == MPMoviePlaybackStatePlaying) [self.moviePlayer pause];
        else [self.moviePlayer play];
        return;
    }
    CGPoint point = [gesture locationInView:self.imageView];
    if (point.x < self.imageView.bounds.size.width / 3.0) {
        [self prevStory];
    } else {
        [self advance];
    }
}
- (void)swipeStoryVertical:(UISwipeGestureRecognizer *)gesture {
    if (self.replying) return;
    if (gesture.direction == UISwipeGestureRecognizerDirectionDown) [self closeTapped];
    else [self reply];
}
- (void)swipeNext {
    if (self.replying) return;
    if (!self.clips && self.authors.count > 1) [self loadAuthor:self.author+1 backwards:NO];
    else [self advance];
}
- (void)swipePrev {
    if (self.replying) return;
    if (!self.clips && self.authors.count > 1 && self.author > 0) [self loadAuthor:self.author-1 backwards:NO];
    else [self prevStory];
}
- (void)prevStory {
    if (self.loading) return;
    if (self.index > 0) {
        self.index -= 1;
        [self showCurrentItem];
    } else if (!self.clips) [self loadAuthor:self.author - 1 backwards:YES];
}

- (void)advance {
    if (self.loading) return;
    if (self.index + 1 >= (NSInteger)self.items.count) {
        if (!self.clips) [self loadAuthor:self.author + 1 backwards:NO];
        else [self loadMoreClips];
        return;
    }
    self.index += 1;
    [self showCurrentItem];
}

- (void)loadMoreClips {
    NSString *cursor = self.cursor ?: @"";
    self.loading = YES;
    self.statusLabel.hidden = NO;
    self.statusLabel.text = @"Загружаю Reels…";
    NSUInteger generation = self.generation;
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] fetchReelsWithMaxId:cursor completion:^(NSArray *clips, NSString *next, NSError *error) {
        IGStoryViewerViewController *viewer = weakSelf;
        if (!viewer) return;
        viewer.loading = NO;
        if (viewer.generation != generation) return;
        if (error) {
            viewer.statusLabel.text = @"Ошибка загрузки. Коснитесь, чтобы повторить.";
            return;
        }
        NSMutableSet *seen = [NSMutableSet setWithArray:[viewer.items valueForKey:@"pk"]];
        [seen addObjectsFromArray:viewer.hiddenReels ?: @[]];
        NSMutableArray *merged = [viewer.items mutableCopy];
        for (IGMedia *clip in clips) {
            if (!clip.videoURL.length || !clip.pk.length || [seen containsObject:clip.pk]) continue;
            [seen addObject:clip.pk];
            [merged addObject:clip];
        }
        if (!cursor.length) [viewer.usedCursors removeAllObjects];
        else [viewer.usedCursors addObject:cursor];
        viewer.cursor = [viewer.usedCursors containsObject:next] ? @"" : next;
        if (merged.count == viewer.items.count) {
            viewer.statusLabel.text = @"Нет новых роликов. Коснитесь для следующей подборки.";
            return;
        }
        viewer.items = merged;
        [viewer advance];
    }];
}

- (void)closeTapped {
    [self cancelPrefetch];
    [self stopPlayback];
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
