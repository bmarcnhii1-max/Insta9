#import "IGSharePanel.h"
#import "IGDirectExtras.h"
#import "IGImageLoader.h"
#import "IGSession.h"
#import "IGTheme.h"
#import <QuartzCore/QuartzCore.h>

@interface IGSharePanel () <UICollectionViewDataSource,UICollectionViewDelegate,UISearchBarDelegate>
@end
@implementation IGSharePanel {
    __weak UIViewController *_owner;
    IGMedia *_media;
    UIView *_sheet;
    UISearchBar *_search;
    UICollectionView *_grid;
    UICollectionViewFlowLayout *_layout;
    UIButton *_send, *_copy, *_external, *_more;
    NSMutableArray *_threads;
    NSArray *_filtered;
    NSMutableArray *_chosen, *_queue;
    NSString *_cursor;
    NSURL *_link;
    NSUInteger _account;
    BOOL _loading, _sending;
    CGFloat _keyboard;
    UIPopoverController *_popover;
    void (^_closed)(void);
}
+ (void)showMedia:(IGMedia *)media on:(UIViewController *)owner closed:(void (^)(void))closed {
    IGSharePanel *panel = [[self alloc] initWithFrame:owner.view.bounds];
    panel->_owner = owner;
    panel->_media = media;
    panel->_closed = [closed copy];
    panel->_account = [IGSession sharedSession].accountGeneration;
    panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [owner.view addSubview:panel];
    [panel build];
    [panel loadPage];
}
- (UIButton *)button:(NSString *)title selector:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.layer.cornerRadius = 18;
    button.backgroundColor = [IGTheme surfaceColor];
    [button setTitleColor:[IGTheme textPrimaryColor] forState:UIControlStateNormal];
    [button setTitle:title forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_sheet addSubview:button];
    return button;
}
- (void)build {
    _threads = [NSMutableArray array];
    _chosen = [NSMutableArray array];
    self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.54];
    UIButton *outside = [UIButton buttonWithType:UIButtonTypeCustom];
    outside.frame = self.bounds;
    outside.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [outside addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:outside];
    _sheet = [UIView new];
    _sheet.backgroundColor = [IGTheme backgroundColor];
    _sheet.layer.cornerRadius = 22;
    [self addSubview:_sheet];
    _search = [UISearchBar new];
    _search.delegate = self;
    _search.placeholder = @"Поиск по чатам";
    if ([_search respondsToSelector:@selector(setSearchBarStyle:)]) _search.searchBarStyle = UISearchBarStyleMinimal;
    [_sheet addSubview:_search];
    [self button:@"×" selector:@selector(close)].tag = 901;
    _layout = [UICollectionViewFlowLayout new];
    _layout.minimumLineSpacing = 4;
    _layout.minimumInteritemSpacing = 0;
    _grid = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_layout];
    _grid.backgroundColor = [UIColor clearColor];
    _grid.dataSource = self;
    _grid.delegate = self;
    [_grid registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"chat"];
    [_sheet addSubview:_grid];
    _more = [self button:@"Загрузка…" selector:@selector(loadPage)];
    _copy = [self button:@"Копировать ссылку" selector:@selector(copyURL)];
    _external = [self button:@"Поделиться…" selector:@selector(systemShare)];
    _send = [self button:@"Отправить" selector:@selector(sendSelected)];
    _send.backgroundColor = [IGTheme accentColor];
    [_send setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _send.hidden = YES;
    NSString *code = _media.code;
    NSCharacterSet *alphabet = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"];
    if (code.length && [code rangeOfCharacterFromSet:alphabet.invertedSet].location == NSNotFound)
        _link = [NSURL URLWithString:[NSString stringWithFormat:@"https://www.instagram.com/%@/%@/",_media.isVideo ? @"reel" : @"p",code]];
    _copy.enabled = _external.enabled = _link != nil;
    _copy.alpha = _external.alpha = _link ? 1 : 0.4;
    for (NSString *name in @[UIKeyboardWillShowNotification,UIKeyboardWillHideNotification])
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboard:) name:name object:nil];
    [self setNeedsLayout];
}
- (void)keyboard:(NSNotification *)note {
    CGRect frame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    _keyboard = [note.name isEqual:UIKeyboardWillHideNotification] ? 0 :
        CGRectIntersection(self.bounds,[self convertRect:frame fromView:nil]).size.height;
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = MIN(self.bounds.size.width,600), available = self.bounds.size.height-_keyboard;
    CGFloat h = _keyboard ? available : MIN(530,MAX(300,available*0.72));
    h = MIN(h,available);
    _sheet.frame = CGRectMake((self.bounds.size.width-w)/2,available-h,w,h+22);
    _search.frame = CGRectMake(6,6,w-58,44);
    [_sheet viewWithTag:901].frame = CGRectMake(w-48,10,36,36);
    CGFloat bottom = _keyboard ? 0 : 58;
    CGFloat extra = _more.hidden ? 0 : 32;
    _layout.itemSize = CGSizeMake(floor((w-16)/3),105);
    _grid.frame = CGRectMake(8,52,w-16,MAX(1,h-52-bottom-extra));
    _more.frame = CGRectMake(16,h-bottom-extra,w-32,extra);
    _copy.frame = CGRectMake(10,h-50,w/2-14,42);
    _external.frame = CGRectMake(w/2+4,h-50,w/2-14,42);
    _send.frame = CGRectMake(12,h-50,w-24,42);
    _copy.hidden = _external.hidden = _keyboard || _chosen.count;
    _send.hidden = _keyboard || !_chosen.count;
}
- (void)loadPage {
    if (_loading || _sending || _account != [IGSession sharedSession].accountGeneration) return;
    _loading = YES;
    [_more setTitle:@"Загрузка…" forState:UIControlStateNormal];
    [[IGAPIClient sharedClient] directInboxCursor:_cursor completion:^(NSArray *threads, NSSet *unread, NSString *next, NSError *error) {
        self->_loading = NO;
        if (!self.superview || self->_account != [IGSession sharedSession].accountGeneration) return;
        if (error) { [self->_more setTitle:@"Повторить загрузку" forState:UIControlStateNormal]; return; }
        NSMutableSet *ids = [NSMutableSet setWithArray:[self->_threads valueForKey:@"threadId"]];
        for (IGDirectThread *thread in threads) {
            if ([ids containsObject:thread.threadId]) continue;
            [self->_threads addObject:thread];
            [ids addObject:thread.threadId];
        }
        self->_cursor = next;
        self->_more.hidden = !next.length && self->_threads.count > 0;
        [self->_more setTitle:next.length ? @"Ещё чаты" : @"Нет чатов · обновить" forState:UIControlStateNormal];
        [self searchBar:self->_search textDidChange:self->_search.text];
        [self setNeedsLayout];
    }];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar { [bar resignFirstResponder]; }
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    NSMutableArray *result = [NSMutableArray array];
    for (IGDirectThread *t in _threads) {
        NSString *names = [[t.participants valueForKey:@"username"] componentsJoinedByString:@" "];
        NSString *haystack = [NSString stringWithFormat:@"%@ %@",t.title,names];
        if (!text.length || [haystack rangeOfString:text options:NSCaseInsensitiveSearch].location != NSNotFound) [result addObject:t];
    }
    _filtered = result;
    [_grid reloadData];
}
- (NSInteger)collectionView:(UICollectionView *)grid numberOfItemsInSection:(NSInteger)section { return _filtered.count; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)grid cellForItemAtIndexPath:(NSIndexPath *)path {
    UICollectionViewCell *cell = [grid dequeueReusableCellWithReuseIdentifier:@"chat" forIndexPath:path];
    IGDirectThread *t = _filtered[path.item];
    UIImageView *avatar = (UIImageView *)[cell.contentView viewWithTag:10];
    UILabel *label = (UILabel *)[cell.contentView viewWithTag:11];
    if (!avatar) {
        avatar = [UIImageView new];
        avatar.tag = 10;
        avatar.layer.cornerRadius = 31;
        avatar.layer.borderColor = [IGTheme accentColor].CGColor;
        avatar.clipsToBounds = YES;
        avatar.contentMode = UIViewContentModeScaleAspectFill;
        avatar.backgroundColor = [IGTheme borderColor];
        [cell.contentView addSubview:avatar];
        label = [UILabel new];
        label.tag = 11;
        label.font = [UIFont systemFontOfSize:13];
        label.numberOfLines = 2;
        label.backgroundColor = [UIColor clearColor];
        label.textAlignment = NSTextAlignmentCenter;
        [cell.contentView addSubview:label];
    }
    CGFloat w = _layout.itemSize.width;
    avatar.frame = CGRectMake((w-62)/2,3,62,62);
    BOOL selected = [_chosen containsObject:t];
    avatar.layer.borderWidth = selected ? 3 : 0;
    label.frame = CGRectMake(3,67,w-6,36);
    label.text = [NSString stringWithFormat:@"%@%@",selected ? @"✓ " : @"",t.title.length ? t.title : @"Диалог"];
    label.textColor = selected ? [IGTheme accentColor] : [IGTheme textPrimaryColor];
    avatar.image = nil;
    avatar.accessibilityIdentifier = t.threadId;
    for (IGUser *user in t.participants) {
        if (!user.profilePicURL.length || [user.pk isEqual:[IGSession sharedSession].dsUserId]) continue;
        [[IGImageLoader sharedLoader] loadImageForURL:user.profilePicURL maxPixel:128 completion:^(UIImage *image) {
            if ([avatar.accessibilityIdentifier isEqual:t.threadId]) avatar.image = image;
        }];
        break;
    }
    return cell;
}
- (void)collectionView:(UICollectionView *)grid didSelectItemAtIndexPath:(NSIndexPath *)path {
    if (_sending || (NSUInteger)path.item >= _filtered.count) return;
    [_search resignFirstResponder];
    IGDirectThread *thread = _filtered[path.item];
    if ([_chosen containsObject:thread]) [_chosen removeObject:thread];
    else [_chosen addObject:thread];
    [_send setTitle:[NSString stringWithFormat:@"Отправить (%lu)",(unsigned long)_chosen.count] forState:UIControlStateNormal];
    [grid reloadData];
    [self setNeedsLayout];
}
- (void)sendSelected {
    if (_sending || !_chosen.count || !_media.mediaId.length ||
        _account != [IGSession sharedSession].accountGeneration || !self.window) return;
    _queue = [[IGDirectThread shareRecipients:_chosen] mutableCopy];
    if (!_queue.count || _queue.count != _chosen.count) {
        [_send setTitle:@"Проверьте выбранные чаты" forState:UIControlStateNormal];
        return;
    }
    _sending = YES;
    _send.enabled = NO;
    [self sendNext];
}
- (void)sendNext {
    if (!self.window || !_sending || _account != [IGSession sharedSession].accountGeneration) return;
    if (!_queue.count) { [self close]; return; }
    IGDirectThread *next = _queue[0];
    NSUInteger sent = _chosen.count - _queue.count;
    [_send setTitle:[NSString stringWithFormat:@"Отправка %lu из %lu",(unsigned long)sent+1,(unsigned long)_chosen.count] forState:UIControlStateNormal];
    [[IGAPIClient sharedClient] shareMediaId:_media.mediaId isVideo:_media.isVideo threadId:next.threadId completion:^(NSError *error) {
        if (!self.window || !self->_sending || self->_account != [IGSession sharedSession].accountGeneration) return;
        if (error) {
            [self->_send setTitle:[NSString stringWithFormat:@"Отправлено: %lu · остановлено на %@",(unsigned long)sent,next.title ?: @"чате"] forState:UIControlStateNormal];
            return;
        }
        [self->_queue removeObjectAtIndex:0];
        [self sendNext];
    }];
}
- (void)copyURL {
    if (!_link) return;
    [UIPasteboard generalPasteboard].string = _link.absoluteString;
    [_copy setTitle:@"Скопировано" forState:UIControlStateNormal];
}
- (void)systemShare {
    if (!_link || _owner.presentedViewController) return;
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[_link] applicationActivities:nil];
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
        _popover = [[UIPopoverController alloc] initWithContentViewController:activity];
        [_popover presentPopoverFromRect:_external.bounds inView:_external permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
    } else [_owner presentViewController:activity animated:YES completion:nil];
}
- (void)close {
    _sending = NO;
    [self endEditing:YES];
    [self removeFromSuperview];
    if (_closed) _closed();
    _closed = nil;
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
@end
