#import "IGStoryEditor.h"
#import "IGProfileAPI.h"
#import "IGTheme.h"

@interface IGStoryEditor () <UIActionSheetDelegate>
@end
@implementation IGStoryEditor {
    UIImageView *_preview;
    UISegmentedControl *_filters;
    UIButton *_music;
    NSArray *_songs;
    NSString *_credit;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.story ? @"История" : @"Фото";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Далее" style:UIBarButtonItemStyleDone target:self action:@selector(finish)];
    self.view.backgroundColor = [UIColor blackColor];
    _preview = [[UIImageView alloc] initWithImage:self.original];
    _preview.contentMode = UIViewContentModeScaleAspectFit;
    [self.view addSubview:_preview];
    _filters = [[UISegmentedControl alloc] initWithItems:@[@"Оригинал",@"Ч/Б",@"Тепло",@"Холод"]];
    _filters.selectedSegmentIndex = 0;
    _filters.tintColor = [UIColor whiteColor];
    [_filters addTarget:self action:@selector(render) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_filters];
    if (self.story) {
        _music = [UIButton buttonWithType:UIButtonTypeCustom];
        _music.titleLabel.font = [UIFont systemFontOfSize:14];
        [_music setTitle:@"Тренды музыки · подпись без звука" forState:UIControlStateNormal];
        [_music addTarget:self action:@selector(trends) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:_music];
    }
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    _preview.frame = CGRectMake(0,0,w,MAX(1,h-(self.story ? 98 : 54)));
    _filters.frame = CGRectMake(8,h-46,w-16,34);
    _music.frame = CGRectMake(12,h-96,w-24,44);
}
- (void)render {
    NSInteger mode = _filters.selectedSegmentIndex;
    if (!mode && !_credit.length) { _preview.image = self.original; return; }
    CGSize size = self.original.size;
    CGRect bounds = (CGRect){CGPointZero,size};
    UIGraphicsBeginImageContextWithOptions(size,YES,1);
    [self.original drawInRect:bounds];
    if (mode) {
        UIColor *tint = mode == 1 ? [UIColor grayColor] : (mode == 2 ?
            [UIColor colorWithRed:1 green:0.61 blue:0.23 alpha:0.30] : [UIColor colorWithRed:0.18 green:0.57 blue:1 alpha:0.30]);
        [tint setFill];
        UIRectFillUsingBlendMode(bounds,mode == 1 ? kCGBlendModeColor : kCGBlendModeSoftLight);
    }
    if (_credit.length) {
        [[UIColor colorWithWhite:0 alpha:0.72] setFill];
        UIRectFill(CGRectMake(32,size.height-164,size.width-64,88));
        [[UIColor whiteColor] setFill];
        [_credit drawInRect:CGRectMake(42,size.height-139,size.width-84,42) withFont:[UIFont boldSystemFontOfSize:26] lineBreakMode:NSLineBreakByTruncatingTail alignment:NSTextAlignmentCenter];
    }
    _preview.image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
}
- (void)trends {
    if (_songs.count) { [self chooseTrack]; return; }
    _music.enabled = NO;
    [_music setTitle:@"Загрузка…" forState:UIControlStateNormal];
    [[IGAPIClient sharedClient] storyTrackTitles:^(NSArray *titles,NSError *error) {
        self->_music.enabled = YES;
        self->_songs = titles;
        [self->_music setTitle:titles.count ? @"Тренды музыки · подпись без звука" : @"Тренды недоступны · повторить" forState:UIControlStateNormal];
        if (self.view.window && titles.count && !self.isBeingDismissed) [self chooseTrack];
    }];
}
- (void)chooseTrack {
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:@"Название песни на фото · без звука" delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:@"Без подписи",nil];
    for (NSString *song in _songs) [sheet addButtonWithTitle:song];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:@"Отмена"];
    [sheet showInView:self.view];
}
- (void)actionSheet:(UIActionSheet *)sheet didDismissWithButtonIndex:(NSInteger)index {
    if (index < 0 || index == sheet.cancelButtonIndex) return;
    _credit = index ? _songs[index-1] : nil;
    [self render];
}
- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)finish {
    UIImage *image = _preview.image;
    void (^done)(UIImage *) = self.finished;
    [self dismissViewControllerAnimated:YES completion:^{ if (done) done(image); }];
}
@end
