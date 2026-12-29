#import <UIKit/UIKit.h>
#import "IGWarp.h"

@interface IGWarpPanel : UIViewController <UIAlertViewDelegate>
@property(nonatomic,strong) UILabel *state;
@property(nonatomic,strong) UISwitch *toggle;
@end
@implementation IGWarpPanel
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Shiro WARP";
    self.view.backgroundColor = [UIColor whiteColor];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    self.state = [[UILabel alloc] initWithFrame:CGRectMake(18,90,205,40)];
    self.toggle = [UISwitch new];
    self.toggle.frame = CGRectMake(self.view.bounds.size.width-100,93,80,32);
    self.toggle.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    self.toggle.on = IGWarpEnabled();
    [self.toggle addTarget:self action:@selector(change) forControlEvents:UIControlEventValueChanged];
    UILabel *info = [[UILabel alloc] initWithFrame:CGRectMake(18,140,self.view.bounds.size.width-36,218)];
    info.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    info.numberOfLines = 0;
    info.font = [UIFont systemFontOfSize:15];
    info.text = @"Только новые запросы Insta9. DNS остаётся системным. При сбое выключите и включите WARP заново.\n\nПри первом подключении создаётся профиль Cloudflare. Ключ хранится в связке ключей устройства.";
    [self.view addSubview:self.state];
    [self.view addSubview:self.toggle];
    [self.view addSubview:info];
}
- (void)viewDidAppear:(BOOL)animated { [super viewDidAppear:animated]; [self refresh]; }
- (void)refresh {
    self.state.text = IGWarpStatus();
    [self performSelector:@selector(refresh) withObject:nil afterDelay:1];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}
- (void)done { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)change {
    if (!self.toggle.on) { IGWarpSetEnabled(NO); return; }
    self.toggle.on = NO;
    [[[UIAlertView alloc] initWithTitle:@"Включить Cloudflare WARP?" message:@"При первом запуске вы соглашаетесь с условиями Cloudflare WARP (https://www.cloudflare.com/application/terms/) и регистрируете устройство. Запрос регистрации идёт напрямую." delegate:self cancelButtonTitle:@"Отмена" otherButtonTitles:@"Согласен",nil] show];
}
- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)i {
    if (i == 1) { self.toggle.on = YES; IGWarpSetEnabled(YES); }
}
@end
void IGWarpSettings(UIViewController *owner) {
    [owner presentViewController:[[UINavigationController alloc] initWithRootViewController:[IGWarpPanel new]] animated:YES completion:nil];
}
