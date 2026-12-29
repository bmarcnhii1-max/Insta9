#import "IGGroupComposer.h"
#import "IGDirectExtras.h"
#import "IGSession.h"
#import "IGTheme.h"
#import "IGErrorText.h"

@interface IGGroupComposer () <UISearchBarDelegate,UIAlertViewDelegate>
@end
@implementation IGGroupComposer {
    UITextField *_name;
    UISearchBar *_search;
    NSMutableArray *_chosen;
    NSArray *_results;
    NSUInteger _generation, _account;
    BOOL _creating;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    _account = [IGSession sharedSession].accountGeneration;
    _chosen = [NSMutableArray array];
    self.title = @"Новая группа";
    self.tableView.backgroundColor = [IGTheme backgroundColor];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Создать" style:UIBarButtonItemStyleDone target:self action:@selector(confirm)];
    self.navigationItem.rightBarButtonItem.enabled = NO;
    CGFloat w = self.view.bounds.size.width;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0,0,w,100)];
    _name = [[UITextField alloc] initWithFrame:CGRectMake(14,8,w-28,40)];
    _name.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _name.placeholder = @"Название группы";
    [IGTheme configureTextField:_name];
    [header addSubview:_name];
    _search = [[UISearchBar alloc] initWithFrame:CGRectMake(0,52,w,44)];
    _search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _search.placeholder = @"Найти участников";
    _search.delegate = self;
    [header addSubview:_search];
    self.tableView.tableHeaderView = header;
}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    _generation++;
    _results = nil;
    [self.tableView reloadData];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    NSString *query = [bar.text stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" @\n"]];
    if (_creating || !query.length || _account != [IGSession sharedSession].accountGeneration) return;
    [bar resignFirstResponder];
    NSUInteger generation = ++_generation;
    self.title = @"Поиск…";
    [[IGAPIClient sharedClient] searchUsersForQuery:query completion:^(NSArray *users, NSError *error) {
        if (generation != self->_generation || self->_creating) return;
        NSMutableArray *matches = [NSMutableArray array];
        for (IGUser *user in users) if (user.pk.length && user.username.length && ![user.pk isEqual:[IGSession sharedSession].dsUserId])
            [matches addObject:user];
        self->_results = matches;
        self.title = error ? IGLocalizedErrorText(error) : (matches.count ? @"Новая группа" : @"Никого не найдено");
        [self.tableView reloadData];
    }];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 2; }
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return section ? @"Результаты" : [NSString stringWithFormat:@"Выбрано: %lu · минимум 2",(unsigned long)_chosen.count];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return section ? _results.count : _chosen.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"member"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"member"];
    IGUser *user = path.section ? _results[path.row] : _chosen[path.row];
    cell.textLabel.text = user.username;
    cell.backgroundColor = [IGTheme surfaceColor];
    cell.textLabel.textColor = [IGTheme textPrimaryColor];
    cell.accessoryType = [[_chosen valueForKey:@"pk"] containsObject:user.pk] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    if (_creating) return;
    IGUser *user = path.section ? _results[path.row] : _chosen[path.row];
    NSUInteger index = [[_chosen valueForKey:@"pk"] indexOfObject:user.pk];
    if (index == NSNotFound) [_chosen addObject:user]; else [_chosen removeObjectAtIndex:index];
    self.navigationItem.rightBarButtonItem.enabled = _chosen.count >= 2;
    [table reloadData];
}
- (void)confirm {
    if (_creating || _chosen.count < 2) return;
    [self.view endEditing:YES];
    NSString *names = [[_chosen valueForKey:@"username"] componentsJoinedByString:@", "];
    [[[UIAlertView alloc] initWithTitle:@"Создать группу и пригласить участников?" message:names delegate:self cancelButtonTitle:@"Отмена" otherButtonTitles:@"Создать",nil] show];
}
- (void)alertView:(UIAlertView *)alert didDismissWithButtonIndex:(NSInteger)index {
    if (index != 1 || _creating || _account != [IGSession sharedSession].accountGeneration || !self.view.window) return;
    _creating = YES;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    [[IGAPIClient sharedClient] createGroup:_chosen title:_name.text completion:^(NSString *thread,NSError *error) {
        self->_creating = NO;
        if (self.navigationController.topViewController != self) return;
        if (!error) [self.navigationController popViewControllerAnimated:YES];
        else {
            self.navigationItem.rightBarButtonItem.enabled = YES;
            self.title = @"Проверьте Direct";
            [[[UIAlertView alloc] initWithTitle:@"Создание не подтверждено" message:@"Перед повтором проверьте, появилась ли группа." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        }
    }];
}
@end
