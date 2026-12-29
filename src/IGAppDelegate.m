#import "IGAppDelegate.h"
#import "IGAPIClient.h"
#import "IGDirectViewControllers.h"
#import "IGNotificationsViewController.h"
#import "IGFeedViewController.h"
#import "IGReelsViewController.h"
#import "IGLoginViewController.h"
#import "IGProfileViewController.h"
#import "IGSearchViewController.h"
#import "IGSession.h"
#import "IGTheme.h"
#import "IGSettingsViewController.h"
#import "IGAccountsViewController.h"
#import "IGFeedCache.h"

@interface IGAppDelegate ()
@property (nonatomic, strong) NSTimer *notificationsTimer;
@property (nonatomic, weak) UINavigationController *activityNav;
@property (nonatomic, weak) UINavigationController *homeNav;
@end

@implementation IGAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    [IGTheme installAppearance];
    _window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    _window.backgroundColor = [IGTheme backgroundColor];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionDidChange)
                                                 name:IGSessionDidLoginNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionDidChange)
                                                 name:IGSessionDidLogoutNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeDidChange)
                                                 name:IGThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(showAccounts)
                                                 name:@"IGShowAccounts" object:nil];
    [IGFeedCache sharedCache];

    if ([IGSession sharedSession].isLoggedIn) {
        [self showMainInterface];
    } else {
        [self showLoginInterface];
    }

    [_window makeKeyAndVisible];
    if (![IGSession sharedSession].isLoggedIn && ![IGSession sharedSession].savedAccounts.count)
        [self importSessionFileIfPresent];
    return YES;
}

/// One-time initial import. Never replace an existing account on launch.
- (void)importSessionFileIfPresent {
    NSString *documents = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *path = [documents stringByAppendingPathComponent:@"insta9-session.json"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return;
    UINavigationController *nav = (UINavigationController *)_window.rootViewController;
    if (![nav isKindOfClass:[UINavigationController class]] || ![nav.topViewController isKindOfClass:[IGLoginViewController class]]) return;
    IGLoginViewController *login = (IGLoginViewController *)nav.topViewController;
    [login beginSessionImport];
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSString *value = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!value.length) {
        [login finishSessionImport:[NSError errorWithDomain:IGAPIDomain code:1 userInfo:@{IGErrorKindKey:@"import_file"}]];
        return;
    }
    [[IGAPIClient sharedClient] loginWithSessionValue:value completion:^(NSError *error) {
        [login finishSessionImport:error];
        if (!error) {
            [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
            [self sessionDidChange];
        }
    }];
}

- (void)themeDidChange {
    _window.backgroundColor = [IGTheme backgroundColor];
    [IGTheme installAppearance];
    [IGTheme applyThemeToViewHierarchy:_window];
    [self updateDetachedScreens:_window.rootViewController];
    [IGTheme reloadTablesInViewHierarchy:_window];
}

- (void)updateDetachedScreens:(UIViewController *)controller {
    if (!controller) return;
    if (controller.isViewLoaded && !controller.view.window) {
        UIViewController *parent = controller.parentViewController;
        if (!parent.isViewLoaded || ![controller.view isDescendantOfView:parent.view]) {
            [IGTheme applyThemeToViewHierarchy:controller.view];
        }
    }
    for (UIViewController *child in controller.childViewControllers) [self updateDetachedScreens:child];
    UIViewController *presented = controller.presentedViewController;
    if (presented.presentingViewController == controller) [self updateDetachedScreens:presented];
}

- (void)sessionDidChange {
    [[IGAPIClient sharedClient] sessionDidChange];
    if ([IGSession sharedSession].isLoggedIn) {
        [self showMainInterface];
    } else {
        [self showLoginInterface];
    }
}

- (void)showAccounts {
    UIViewController *root = _window.rootViewController;
    if ([root isKindOfClass:[UITabBarController class]]) root = [(UITabBarController *)root selectedViewController];
    if ([root isKindOfClass:[UINavigationController class]]) {
        [(UINavigationController *)root pushViewController:[IGAccountsViewController new] animated:YES];
    }
}

- (void)showLoginInterface {
    IGLoginViewController *login = [[IGLoginViewController alloc] init];
    login.navigationItem.titleView = [self makeTitleView:@"Вход"];
    if ([IGSession sharedSession].savedAccounts.count)
        login.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Аккаунты" style:UIBarButtonItemStylePlain target:self action:@selector(showAccounts)];
    UINavigationController *loginNav = [[UINavigationController alloc] initWithRootViewController:login];
    loginNav.navigationBar.tintColor = [IGTheme barButtonTintColor];
    if ([loginNav.navigationBar respondsToSelector:@selector(setBarTintColor:)]) loginNav.navigationBar.barTintColor = [IGTheme navigationBarBackgroundColor];
    if ([loginNav.navigationBar respondsToSelector:@selector(setTranslucent:)]) loginNav.navigationBar.translucent = NO;
    loginNav.navigationBar.titleTextAttributes = @{
        NSForegroundColorAttributeName: [UIColor whiteColor],
        NSFontAttributeName: [UIFont boldSystemFontOfSize:16],
    };
    [self stopNotificationsPolling];
    _window.rootViewController = loginNav;
}

- (UILabel *)makeTitleView:(NSString *)text {
    return [IGTheme titleViewWithText:text];
}

- (UINavigationController *)navigationWithViewController:(UIViewController *)viewController title:(NSString *)title imageTitle:(NSString *)imageTitle {
    viewController.navigationItem.titleView = [self makeTitleView:title];
    viewController.title = title;
    NSString *baseName = [imageTitle stringByReplacingOccurrencesOfString:@".png" withString:@""];
    UIImage *icon = baseName.length > 0 ? [UIImage imageNamed:[baseName stringByAppendingString:@"Off.png"]] : nil;
    UIImage *selectedIcon = baseName.length > 0 ? [UIImage imageNamed:[baseName stringByAppendingString:@"On.png"]] : nil;
    viewController.tabBarItem = [[UITabBarItem alloc] initWithTitle:title image:icon tag:0];
    if ([viewController.tabBarItem respondsToSelector:@selector(setSelectedImage:)])
        viewController.tabBarItem.selectedImage = selectedIcon;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:viewController];
    nav.navigationBar.tintColor = [IGTheme barButtonTintColor];
    if ([nav.navigationBar respondsToSelector:@selector(setBarTintColor:)]) nav.navigationBar.barTintColor = [IGTheme navigationBarBackgroundColor];
    if ([nav.navigationBar respondsToSelector:@selector(setTranslucent:)]) nav.navigationBar.translucent = NO;
    nav.navigationBar.titleTextAttributes = @{
        NSForegroundColorAttributeName: [UIColor whiteColor],
        NSFontAttributeName: [UIFont boldSystemFontOfSize:16],
    };
    return nav;
}

- (void)showMainInterface {
    IGFeedViewController *feed = [[IGFeedViewController alloc] init];
    IGSearchViewController *search = [[IGSearchViewController alloc] init];
    IGNotificationsViewController *activity = [[IGNotificationsViewController alloc] init];
    IGDirectListViewController *direct = [[IGDirectListViewController alloc] init];

    IGSession *session = [IGSession sharedSession];
    IGProfileViewController *profile = [[IGProfileViewController alloc] initWithUserId:session.dsUserId
                                                                             username:session.lastUsername];

    IGReelsViewController *reels = [[IGReelsViewController alloc] init];
    UITabBarController *tabs = [[UITabBarController alloc] init];
    UINavigationController *homeNav = [self navigationWithViewController:feed title:@"Лента" imageTitle:@"TabHome.png"];
    UINavigationController *searchNav = [self navigationWithViewController:search title:@"Поиск" imageTitle:@"TabSearch.png"];
    UINavigationController *directNav = [self navigationWithViewController:direct title:@"Direct" imageTitle:@"TabDirect.png"];
    UINavigationController *reelsNav = [self navigationWithViewController:reels title:@"Reels" imageTitle:@"TabReels.png"];
    UINavigationController *profileNav = [self navigationWithViewController:profile title:@"Профиль" imageTitle:@"TabPerson.png"];
    self.homeNav = homeNav;
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPhone) {
        feed.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"🔔" style:UIBarButtonItemStylePlain target:self action:@selector(openActivity)];
        feed.navigationItem.rightBarButtonItem.accessibilityLabel = @"Активность";
        tabs.viewControllers = @[homeNav, searchNav, reelsNav, directNav, profileNav];
    } else {
        UINavigationController *activityNav = [self navigationWithViewController:activity title:@"Активность" imageTitle:@"TabActivity.png"];
        self.activityNav = activityNav;
        tabs.viewControllers = @[homeNav, searchNav, activityNav, directNav, reelsNav, profileNav];
    }
    if ([tabs.tabBar respondsToSelector:@selector(setTranslucent:)]) tabs.tabBar.translucent = NO;
    _window.rootViewController = tabs;
    [self startNotificationsPolling];
}


- (void)openActivity {
    if (self.homeNav.viewControllers.count != 1) return;
    self.homeNav.topViewController.navigationItem.rightBarButtonItem.title = @"🔔";
    IGNotificationsViewController *activity = [IGNotificationsViewController new];
    activity.title = @"Активность";
    [self.homeNav pushViewController:activity animated:YES];
}

- (void)startNotificationsPolling {
    [self stopNotificationsPolling];
    [self pollNotifications];
    self.notificationsTimer = [NSTimer scheduledTimerWithTimeInterval:60 target:self selector:@selector(pollNotifications) userInfo:nil repeats:YES];
}

- (void)stopNotificationsPolling {
    [self.notificationsTimer invalidate];
    self.notificationsTimer = nil;
}

- (void)pollNotifications {
    if (![IGSession sharedSession].isLoggedIn) return;
    [[IGAPIClient sharedClient] fetchNotificationsWithMaxId:@"" completion:^(NSArray *items, NSString *nextMaxId, NSError *error) {
        if (error) return;
        UITabBarController *tabs = (UITabBarController *)_window.rootViewController;
        if (![tabs isKindOfClass:[UITabBarController class]] || [tabs.viewControllers count] < 3) return;
        UIViewController *activityNav = self.activityNav;
        if (!activityNav) {
            UIViewController *feed = self.homeNav.viewControllers.firstObject;
            BOOL viewing = tabs.selectedViewController == self.homeNav && [self.homeNav.topViewController isKindOfClass:[IGNotificationsViewController class]];
            feed.navigationItem.rightBarButtonItem.title = !viewing && items.count ? [NSString stringWithFormat:@"🔔 %lu",(unsigned long)items.count] : @"🔔";
            return;
        }
        if (tabs.selectedViewController == activityNav) {
            activityNav.tabBarItem.badgeValue = nil;
            return;
        }
        activityNav.tabBarItem.badgeValue = [items count] > 0 ? [NSString stringWithFormat:@"%lu", (unsigned long)[items count]] : nil;
    }];
}


@end
