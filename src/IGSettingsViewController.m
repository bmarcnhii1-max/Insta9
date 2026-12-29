#import "IGSettingsViewController.h"
#import "IGWarp.h"
#import "IGAPIClient.h"
#import "IGImageLoader.h"
#import "IGSession.h"
#import "IGTheme.h"

@interface IGSettingsViewController () <UITableViewDataSource, UITableViewDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, copy) NSString *cacheSize;
@property (nonatomic) BOOL clearing;
@end

@implementation IGSettingsViewController

- (instancetype)init {
    self = [super init];
    if (self) {
        if ([self respondsToSelector:@selector(setHidesBottomBarWhenPushed:)]) self.hidesBottomBarWhenPushed = YES;
    }
    return self;
}

- (void)warp { IGWarpSettings(self); }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"WARP" style:UIBarButtonItemStylePlain target:self action:@selector(warp)];
    self.title = @"Настройки";
    self.navigationItem.titleView = [IGTheme titleViewWithText:@"Настройки"];
    self.view.backgroundColor = [IGTheme backgroundColor];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleGrouped];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [IGTheme backgroundColor];
    self.tableView.backgroundView = nil;
    [self.view addSubview:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshSize];
}

- (void)refreshSize {
    [[IGImageLoader sharedLoader] measureDiskCache:^(NSUInteger bytes) {
        self.cacheSize = [NSString stringWithFormat:@"%.1f / 64 МБ", bytes / 1048576.0];
        [self.tableView reloadData];
    }];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 3 : section == 1 ? 4 : 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 1 ? @"Средняя скорость загрузки изображений с запуска приложения. Данные остаются на устройстве." : nil;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, 28)];
    container.backgroundColor = [IGTheme backgroundColor];
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(16, 4, MAX(10, tableView.bounds.size.width - 32), 20)];
    label.text = @[@"Внешний вид", @"Данные", @"Аккаунт"][section];
    label.font = [UIFont boldSystemFontOfSize:12];
    label.textColor = [IGTheme textMutedColor];
    label.backgroundColor = [UIColor clearColor];
    [container addSubview:label];
    return container;
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return 28;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseId = @"IGSettingsCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:reuseId];
        cell.backgroundColor = [IGTheme surfaceColor];
        cell.contentView.backgroundColor = [IGTheme surfaceColor];
        cell.textLabel.textColor = [IGTheme textPrimaryColor];
        cell.detailTextLabel.textColor = [IGTheme textSecondaryColor];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    }
    cell.backgroundColor = [IGTheme surfaceColor];
    cell.contentView.backgroundColor = [IGTheme surfaceColor];
    cell.textLabel.textColor = [IGTheme textPrimaryColor];
    cell.textLabel.backgroundColor = [UIColor clearColor];
    cell.detailTextLabel.textColor = [IGTheme textSecondaryColor];
    cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.detailTextLabel.text = nil;
    cell.textLabel.font = [IGTheme bodyFont];
    cell.detailTextLabel.font = [IGTheme secondaryFont];
    cell.selectionStyle = UITableViewCellSelectionStyleBlue;
    if (indexPath.section == 0) {
        cell.textLabel.text = @[@"Светлая тема", @"Тёмная тема", @"Классика 2013"][indexPath.row];
        if (indexPath.row == [IGTheme themeMode]) cell.accessoryType = UITableViewCellAccessoryCheckmark;
    } else if (indexPath.section == 1) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"Экономия трафика";
            UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
            toggle.on = [[NSUserDefaults standardUserDefaults] boolForKey:@"IGDataSaver"];
            [toggle addTarget:self action:@selector(dataSaverChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"Скорость";
            double speed = [IGImageLoader sharedLoader].downloadSpeed;
            cell.detailTextLabel.text = speed > 0 ? [NSString stringWithFormat:@"%.1f КБ/с", speed / 1024] : @"Нет данных";
        } else if (indexPath.row == 2) {
            cell.textLabel.text = @"Кэш картинок";
            cell.detailTextLabel.text = self.cacheSize ?: @"…";
        } else {
            cell.selectionStyle = UITableViewCellSelectionStyleBlue;
            cell.textLabel.textColor = [IGTheme accentColor];
            cell.textLabel.text = self.clearing ? @"Очистка…" : @"Очистить кэш картинок и ленты";
        }
    } else if (indexPath.row == 0) {
        cell.textLabel.text = @"Аккаунты";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.detailTextLabel.text = [IGSession sharedSession].lastUsername ?: @"";
    } else {
        cell.textLabel.text = @"Выйти из аккаунта";
        cell.textLabel.textColor = [IGTheme errorColor];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        [IGTheme setThemeMode:(IGThemeMode)indexPath.row];
        [tableView reloadData];
    } else if (indexPath.section == 1 && indexPath.row == 3 && !self.clearing) {
        self.clearing = YES;
        [tableView reloadData];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"IGClearFeedCache" object:nil];
        [[IGImageLoader sharedLoader] clearCachesWithCompletion:^{
            self.clearing = NO;
            [self refreshSize];
        }];
    } else if (indexPath.section == 2 && indexPath.row == 0) {
        [[NSNotificationCenter defaultCenter] postNotificationName:@"IGShowAccounts" object:nil];
    } else if (indexPath.section == 2 && indexPath.row == 1) {
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Выйти из аккаунта?"
                                                        message:@"Сессия на этом устройстве будет завершена."
                                                       delegate:self
                                              cancelButtonTitle:@"Отмена"
                                              otherButtonTitles:@"Выйти", nil];
        [alert show];
    }
}

- (void)dataSaverChanged:(UISwitch *)sender {
    [[NSUserDefaults standardUserDefaults] setBool:sender.on forKey:@"IGDataSaver"];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex == 0) return;
    [[IGAPIClient sharedClient] logoutWithCompletion:^(NSError *error) {
        if ([error.userInfo[IGErrorKindKey] isEqualToString:@"keychain"])
            [[[UIAlertView alloc] initWithTitle:@"Ошибка выхода" message:error.localizedDescription delegate:nil cancelButtonTitle:@"ОК" otherButtonTitles:nil] show];
    }];
}

@end
