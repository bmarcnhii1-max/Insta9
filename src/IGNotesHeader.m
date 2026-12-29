#import "IGNotesHeader.h"
#import "IGModels.h"
#import "IGSession.h"
#import "IGAPIClient.h"
#import "IGTheme.h"
#import "IGImageLoader.h"
#import <QuartzCore/QuartzCore.h>

@interface IGNotesHeader () <UISearchBarDelegate, UIAlertViewDelegate>
@end
@implementation IGNotesHeader {
    UIScrollView *_strip;
    UISearchBar *_search;
    NSArray *_notes;
    NSString *_draft;
    NSUInteger _account;
    NSUInteger _timerGeneration;
    NSInteger _audience;
    NSDate *_last;
    BOOL _loading, _posting;
    UIAlertView *_dialog;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _account = [IGSession sharedSession].accountGeneration;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(expireNotes:) name:UIApplicationDidBecomeActiveNotification object:nil];
        _search = [[UISearchBar alloc] initWithFrame:CGRectMake(0,0,frame.size.width,44)];
        _search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _search.placeholder = @"Поиск по загруженным чатам";
        _search.delegate = self;
        [self addSubview:_search];
        _strip = [[UIScrollView alloc] initWithFrame:CGRectMake(0,44,frame.size.width,122)];
        _strip.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _strip.showsHorizontalScrollIndicator = NO;
        [self addSubview:_strip];
        [self render:@"Загрузка заметок…"];
    }
    return self;
}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    if (self.filter) self.filter(text);
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar { [bar resignFirstResponder]; }
- (BOOL)current { return _account == [IGSession sharedSession].accountGeneration; }
- (void)refreshIfNeeded {
    if (!_last || _last.timeIntervalSinceNow < -300) [self refresh];
    else for (IGNote *note in _notes) {
        if (note.expires <= [[NSDate date] timeIntervalSince1970]) { [self refresh]; break; }
    }
}
- (void)refresh {
    if (_loading || _posting || ![self current]) return;
    _loading = YES;
    _last = [NSDate date];
    [[IGAPIClient sharedClient] fetchNotes:^(NSArray *notes,NSError *error) {
        self->_loading = NO;
        if (![self current]) return;
        self->_notes = error ? nil : notes;
        [self render:error ? @"Заметки недоступны · повторить" : @"Пока нет заметок"];
    }];
}
- (UILabel *)label:(NSString *)text frame:(CGRect)frame size:(CGFloat)size {
    UILabel *label = [[UILabel alloc] initWithFrame:frame];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size];
    label.textColor = [IGTheme textPrimaryColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.backgroundColor = [UIColor clearColor];
    return label;
}
- (void)expireNotes:(NSNotification *)notification {
    if (!_notes.count || ![self current]) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSMutableArray *remaining = [NSMutableArray array];
    for (IGNote *note in _notes) if (note.expires > now) [remaining addObject:note];
    if (notification && remaining.count == _notes.count) return;
    _notes = remaining;
    [self render:@"Пока нет заметок"];
}
- (void)render:(NSString *)status {
    NSUInteger generation = ++_timerGeneration;
    if (_notes.count) {
        NSTimeInterval next = [[NSDate date] timeIntervalSince1970]+86400;
        for (IGNote *note in _notes) next = MIN(next,note.expires);
        NSTimeInterval delay = MAX(0,next-[[NSDate date] timeIntervalSince1970])+0.1;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            IGNotesHeader *header = weakSelf;
            if (header && generation == header->_timerGeneration) [header expireNotes:nil];
        });
    }
    for (UIView *v in _strip.subviews) if ([v isKindOfClass:[UIButton class]]) [v removeFromSuperview];
    CGFloat x = 4;
    for (NSUInteger i=0; i<=_notes.count; i++) {
        IGNote *note = i ? _notes[i-1] : nil;
        UIButton *card = [UIButton buttonWithType:UIButtonTypeCustom];
        card.frame = CGRectMake(x,0,98,120);
        card.tag = i;
        [card addTarget:self action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
        [_strip addSubview:card];
        UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(22,40,54,54)];
        avatar.backgroundColor = [IGTheme borderColor];
        avatar.layer.cornerRadius = 27;
        avatar.clipsToBounds = YES;
        [card addSubview:avatar];
        if (note.author.profilePicURL.length) {
            [[IGImageLoader sharedLoader] loadImageForURL:note.author.profilePicURL maxPixel:108 completion:^(UIImage *image) {
                avatar.image = image;
            }];
        } else [card addSubview:[self label:i ? @"•" : @"+" frame:avatar.frame size:28]];
        UILabel *bubble = [self label:i ? note.text : @"Написать…" frame:CGRectMake(2,5,94,40) size:12];
        bubble.numberOfLines = 2;
        bubble.layer.cornerRadius = 14;
        bubble.clipsToBounds = YES;
        bubble.backgroundColor = [IGTheme surfaceColor];
        bubble.layer.borderWidth = 1;
        bubble.layer.borderColor = [IGTheme borderColor].CGColor;
        [card addSubview:bubble];
        NSString *name = note.author.username.length ? note.author.username : @"Заметка";
        [card addSubview:[self label:i ? name : @"Моя заметка" frame:CGRectMake(0,96,98,20) size:12]];
        x += 100;
    }
    if (!_notes.count) {
        UIButton *retry = [UIButton buttonWithType:UIButtonTypeCustom];
        retry.frame = CGRectMake(x,20,200,72);
        retry.titleLabel.font = [UIFont systemFontOfSize:13];
        retry.titleLabel.numberOfLines = 2;
        [retry setTitle:status forState:UIControlStateNormal];
        [retry setTitleColor:[IGTheme textSecondaryColor] forState:UIControlStateNormal];
        [retry addTarget:self action:@selector(refresh) forControlEvents:UIControlEventTouchUpInside];
        [_strip addSubview:retry];
        x += 200;
    }
    _strip.contentSize = CGSizeMake(x,120);
}
- (void)tap:(UIButton *)card {
    if (![self current] || _posting || _dialog) return;
    [_search resignFirstResponder];
    if (card.tag) {
        IGNote *note = _notes[card.tag-1];
        if (note.expires <= [[NSDate date] timeIntervalSince1970]) { [self refresh]; return; }
        [[[UIAlertView alloc] initWithTitle:note.author.username message:note.text delegate:nil cancelButtonTitle:@"Закрыть" otherButtonTitles:nil] show];
        return;
    }
    if (_loading) return;
    [self edit];
}
- (void)edit {
    _dialog = [[UIAlertView alloc] initWithTitle:@"Новая заметка" message:@"До 60 символов · на 24 часа" delegate:self cancelButtonTitle:@"Отмена" otherButtonTitles:@"Взаимные подписчики",@"Близкие друзья",nil];
    _dialog.alertViewStyle = UIAlertViewStylePlainTextInput;
    [_dialog textFieldAtIndex:0].text = _draft;
    _dialog.tag = 1;
    [_dialog show];
}
- (void)alertView:(UIAlertView *)alert didDismissWithButtonIndex:(NSInteger)index {
    if (alert != _dialog) return;
    _dialog = nil;
    if (![self current] || !self.window || index < 1 || _posting) { _draft = nil; return; }
    if (alert.tag == 1) {
        _draft = [[alert textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!_draft.length || _draft.length > 60) { [self edit]; return; }
        _audience = index-1;
        _dialog = [[UIAlertView alloc] initWithTitle:[alert buttonTitleAtIndex:index] message:_draft delegate:self cancelButtonTitle:@"Отмена" otherButtonTitles:@"Опубликовать",nil];
        _dialog.tag = 2;
        [_dialog show];
    } else if (alert.tag == 2 && index == 1) {
        _posting = YES;
        [[IGAPIClient sharedClient] publishNote:_draft audience:_audience completion:^(NSError *error) {
            self->_posting = NO;
            if (![self current]) return;
            if (!error) {
                self->_draft = nil;
                [self refresh];
            } else if (self.window) {
                [[[UIAlertView alloc] initWithTitle:@"Публикация не подтверждена" message:@"Обновите заметки перед повтором." delegate:nil cancelButtonTitle:@"ОК" otherButtonTitles:nil] show];
            }
        }];
    }
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _dialog.delegate = nil;
}
@end
