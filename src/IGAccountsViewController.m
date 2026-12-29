#import "IGAccountsViewController.h"
#import "IGSession.h"
#import "IGTheme.h"

@implementation IGAccountsViewController {
    NSArray *_accounts;
}

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Аккаунты";
    self.navigationItem.titleView = [IGTheme titleViewWithText:self.title];
    self.tableView.backgroundView = nil;
    self.tableView.backgroundColor = [IGTheme backgroundColor];
    self.tableView.separatorColor = [IGTheme borderColor];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _accounts = [[IGSession sharedSession] savedAccounts];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _accounts.count + 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"account"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"account"];
    cell.backgroundColor = [IGTheme surfaceColor];
    cell.accessoryType = UITableViewCellAccessoryNone;
    if ((NSUInteger)path.row == _accounts.count) {
        cell.textLabel.text = @"Добавить аккаунт";
        cell.textLabel.textColor = [IGTheme accentColor];
    } else {
        NSDictionary *account = _accounts[path.row];
        cell.textLabel.text = [account[@"username"] length] ? account[@"username"] : account[@"id"];
        cell.textLabel.textColor = [IGTheme textPrimaryColor];
        if ([account[@"id"] isEqualToString:[IGSession sharedSession].dsUserId])
            cell.accessoryType = UITableViewCellAccessoryCheckmark;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    IGSession *session = [IGSession sharedSession];
    if ((NSUInteger)path.row == _accounts.count) {
        [session beginAddingAccount];
        [[NSNotificationCenter defaultCenter] postNotificationName:IGSessionDidLogoutNotification object:nil];
        return;
    }
    NSString *uid = _accounts[path.row][@"id"];
    if ([uid isEqualToString:session.dsUserId]) return;
    if ([session switchToAccount:uid]) {
        [[NSNotificationCenter defaultCenter] postNotificationName:IGSessionDidLoginNotification object:nil];
    } else {
        [[[UIAlertView alloc] initWithTitle:@"Не удалось открыть аккаунт"
                                   message:@"Проверьте доступ к связке ключей и повторите попытку."
                                  delegate:nil cancelButtonTitle:@"ОК" otherButtonTitles:nil] show];
    }
}

@end
