#import "IGStoryAudienceController.h"
#import "IGStoryActions.h"
#import "IGTheme.h"
#import "IGImageLoader.h"
#import "IGProfileViewController.h"
#import "IGErrorText.h"
#import <QuartzCore/QuartzCore.h>

@interface IGStoryAudienceController () <UITableViewDelegate, UITableViewDataSource>
@end
@implementation IGStoryAudienceController {
    UIScrollView *_strip;
    UITableView *_table;
    UILabel *_count;
    UIButton *_more;
    NSMutableArray *_rows;
    NSMutableSet *_seen;
    NSString *_cursor;
    NSUInteger _generation;
    BOOL _loading;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Мои истории";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    self.view.backgroundColor = [IGTheme backgroundColor];
    _strip = [UIScrollView new];
    _strip.delegate = self;
    _strip.showsHorizontalScrollIndicator = NO;
    _strip.backgroundColor = [IGTheme surfaceColor];
    [self.view addSubview:_strip];
    for (NSInteger i=0; i<(NSInteger)self.stories.count; i++) {
        IGStoryItem *story = self.stories[i];
        UIButton *card = [UIButton buttonWithType:UIButtonTypeCustom];
        card.tag = 100+i;
        card.backgroundColor = [UIColor blackColor];
        card.layer.cornerRadius = 9;
        card.layer.borderColor = [IGTheme accentColor].CGColor;
        card.clipsToBounds = YES;
        card.imageView.contentMode = UIViewContentModeScaleAspectFill;
        [card addTarget:self action:@selector(selectCard:) forControlEvents:UIControlEventTouchUpInside];
        [_strip addSubview:card];
        if (story.imageURL.length) {
            [[IGImageLoader sharedLoader] loadImageForURL:story.imageURL maxPixel:180 completion:^(UIImage *image) {
                [card setImage:image forState:UIControlStateNormal];
            }];
        }
        UILabel *caption = [[UILabel alloc] initWithFrame:CGRectMake(0,0,64,20)];
        caption.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
        caption.textColor = [UIColor whiteColor];
        caption.font = [UIFont boldSystemFontOfSize:12];
        caption.textAlignment = NSTextAlignmentCenter;
        caption.text = story.viewerCount ? [NSString stringWithFormat:@"%ld",(long)story.viewerCount] : [NSString stringWithFormat:@"№ %ld",(long)i+1];
        caption.userInteractionEnabled = NO;
        caption.tag = 1;
        [card addSubview:caption];
    }
    _count = [UILabel new];
    _count.backgroundColor = [UIColor clearColor];
    _count.textColor = [IGTheme accentColor];
    _count.font = [UIFont boldSystemFontOfSize:16];
    [self.view addSubview:_count];
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.backgroundColor = [IGTheme backgroundColor];
    _table.rowHeight = 60;
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.delegate = self;
    _table.dataSource = self;
    [self.view addSubview:_table];
    _more = [UIButton buttonWithType:UIButtonTypeCustom];
    _more.frame = CGRectMake(0,0,300,48);
    [_more setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
    [_more addTarget:self action:@selector(loadPage) forControlEvents:UIControlEventTouchUpInside];
    [self selectCard:(UIButton *)[_strip viewWithTag:100+self.selected]];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    CGFloat height = h < 340 ? 76 : MIN(200,floor(h*0.30));
    _strip.frame = CGRectMake(0,0,w,height);
    CGFloat cw = floor((height-16)*0.5625);
    _strip.contentSize = CGSizeMake(w+MAX(0,(NSInteger)self.stories.count-1)*(cw+10),height);
    for (NSInteger i=0;i<(NSInteger)self.stories.count;i++) {
        UIView *card = [_strip viewWithTag:100+i];
        card.frame = CGRectMake((w-cw)/2+i*(cw+10),8,cw,height-16);
        [card viewWithTag:1].frame = CGRectMake(0,height-36,cw,20);
        card.layer.borderWidth = i == self.selected ? 2 : 0;
        card.alpha = i == self.selected ? 1 : 0.65;
    }
    if (!_strip.dragging && !_strip.decelerating) _strip.contentOffset = CGPointMake(self.selected*(cw+10),0);
    _count.frame = CGRectMake(16,height,w-32,40);
    _table.frame = CGRectMake(0,height+40,w,MAX(1,h-height-40));
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)decelerate {
    if (!decelerate) [self scrollViewDidEndDecelerating:scroll];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
    if (scroll != _strip || !self.stories.count) return;
    CGFloat step = [_strip viewWithTag:100].bounds.size.width + 10;
    NSInteger idx = MAX(0,MIN((NSInteger)self.stories.count-1,(NSInteger)round(scroll.contentOffset.x/step)));
    if (idx != self.selected) [self selectCard:(UIButton *)[_strip viewWithTag:100+idx]];
    else [scroll setContentOffset:CGPointMake(idx*step,0) animated:YES];
}
- (void)selectCard:(UIButton *)card {
    if (!card) return;
    self.selected = card.tag-100;
    if (self.selectionChanged) self.selectionChanged(self.selected);
    _generation++;
    _rows = [NSMutableArray array];
    _seen = [NSMutableSet set];
    _cursor = nil;
    _loading = NO;
    _table.tableFooterView = nil;
    _count.text = @"Загрузка зрителей…";
    [_table reloadData];
    _table.contentOffset = CGPointZero;
    [self.view setNeedsLayout];
    [self loadPage];
}
- (void)loadPage {
    if (_loading) return;
    _loading = YES;
    _table.tableFooterView = _more;
    [_more setTitle:@"Загрузка…" forState:UIControlStateNormal];
    IGStoryItem *story = self.stories[self.selected];
    NSUInteger generation = _generation;
    [[IGAPIClient sharedClient] storyViewers:story.pk cursor:_cursor completion:^(NSArray *page, NSString *next, NSError *error) {
        if (generation != self->_generation) return;
        self->_loading = NO;
        if (error) {
            self->_count.text = IGLocalizedErrorText(error);
            self->_table.tableFooterView = self->_more;
            [self->_more setTitle:@"Повторить" forState:UIControlStateNormal];
            return;
        }
        for (IGStoryViewerRow *row in page) {
            NSString *key = row.user.pk.length ? row.user.pk : row.user.username;
            if ([self->_seen containsObject:key]) continue;
            [self->_seen addObject:key];
            [self->_rows addObject:row];
        }
        self->_cursor = next;
        NSInteger total = MAX(story.viewerCount,(NSInteger)self->_rows.count);
        self->_count.text = total ? [NSString stringWithFormat:@"Зрители · %ld%@",(long)total, next.length && !story.viewerCount ? @"+" : @""] : @"Пока нет просмотров";
        [self->_more setTitle:@"Ещё зрители" forState:UIControlStateNormal];
        self->_table.tableFooterView = next.length ? self->_more : nil;
        [self->_table reloadData];
    }];
}
- (NSArray *)comments { return [(IGStoryItem *)self.stories[self.selected] publicComments]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 2; }
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    if (!section) return self.comments.count ? @"Комментарии" : nil;
    return @"Кто посмотрел историю";
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return section ? _rows.count : self.comments.count; }
- (IGUser *)userAt:(NSIndexPath *)path {
    if (path.section) return [(IGStoryViewerRow *)_rows[path.row] user];
    IGComment *comment = self.comments[path.row];
    IGUser *user = [IGUser new];
    user.username = comment.username;
    user.pk = comment.userPk;
    user.profilePicURL = comment.profilePicURL;
    user.fullName = comment.text;
    return user;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"viewer"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"viewer"];
        cell.backgroundColor = [IGTheme backgroundColor];
        UIImageView *photo = [[UIImageView alloc] initWithFrame:CGRectMake(14,8,44,44)];
        photo.layer.cornerRadius = 22;
        photo.clipsToBounds = YES;
        photo.contentMode = UIViewContentModeScaleAspectFill;
        photo.backgroundColor = [IGTheme borderColor];
        photo.tag = 1;
        [cell.contentView addSubview:photo];
        UILabel *heart = [[UILabel alloc] initWithFrame:CGRectMake(42,34,20,20)];
        heart.backgroundColor = [UIColor redColor];
        heart.layer.cornerRadius = 10;
        heart.clipsToBounds = YES;
        heart.textColor = [UIColor whiteColor];
        heart.textAlignment = NSTextAlignmentCenter;
        heart.text = @"♥";
        heart.tag = 2;
        [cell.contentView addSubview:heart];
        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(74,0,cell.contentView.bounds.size.width-90,60)];
        name.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        name.backgroundColor = [UIColor clearColor];
        name.textColor = [IGTheme textPrimaryColor];
        name.font = [UIFont boldSystemFontOfSize:15];
        name.tag = 3;
        [cell.contentView addSubview:name];
    }
    IGUser *user = [self userAt:path];
    [cell.contentView viewWithTag:2].hidden = !path.section || ![(IGStoryViewerRow *)_rows[path.row] liked];
    UILabel *name = (UILabel *)[cell.contentView viewWithTag:3];
    name.numberOfLines = 2;
    name.text = user.fullName.length ? [NSString stringWithFormat:@"%@\n%@",user.username,user.fullName] : user.username;
    if (user.fullName.length) {
        NSMutableAttributedString *label = [[NSMutableAttributedString alloc] initWithString:name.text];
        [label addAttributes:@{NSFontAttributeName:[UIFont systemFontOfSize:14],NSForegroundColorAttributeName:[IGTheme textSecondaryColor]}
                      range:NSMakeRange(user.username.length+1,user.fullName.length)];
        name.attributedText = label;
    }
    UIImageView *photo = (UIImageView *)[cell.contentView viewWithTag:1];
    photo.image = nil;
    NSString *url = user.profilePicURL;
    photo.accessibilityIdentifier = url;
    if (url.length) [[IGImageLoader sharedLoader] loadImageForURL:url maxPixel:96 completion:^(UIImage *image) {
        if ([photo.accessibilityIdentifier isEqual:url]) photo.image = image;
    }];
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    IGUser *user = [self userAt:path];
    if (!user.pk.length) return;
    [self.navigationController pushViewController:[[IGProfileViewController alloc] initWithUserId:user.pk username:user.username] animated:YES];
}
@end
