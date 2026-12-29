#import "IGLoginViewController.h"
#import "IGAPIClient.h"
#import "IGErrorText.h"
#import "IGSession.h"
#import "IGTheme.h"

@interface IGLoginViewController () <UITextFieldDelegate>
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UITextField *usernameField;
@property (nonatomic, strong) UITextField *passwordField;
@property (nonatomic, strong) UITextField *codeField;
@property (nonatomic, strong) UIButton *loginButton;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *errorLabel;
@property (nonatomic, strong) UITextField *sessionField;
@property (nonatomic, strong) UIButton *sessionButton;
@property (nonatomic, assign) BOOL awaitingCode;
@property (nonatomic, strong) UIButton *approvalButton;
@end

@implementation IGLoginViewController

#import "IGWarp.h"
- (void)warp { IGWarpSettings(self); }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [IGTheme backgroundColor];
    self.title = @"Вход";

    self.scrollView = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    self.scrollView.backgroundColor = [IGTheme backgroundColor];
    self.scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.scrollView];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillShow:)
                                                 name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillHide:)
                                                 name:UIKeyboardWillHideNotification object:nil];

    CGFloat margin = 24;
    CGFloat width = self.view.bounds.size.width - margin * 2;
    if (width < 10) width = 270;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(margin, 36, width, 34)];
    title.text = @"Insta9";
    title.font = [IGTheme wordmarkFont];
    title.textColor = [IGTheme textPrimaryColor];
    title.textAlignment = NSTextAlignmentCenter;
    title.backgroundColor = [UIColor clearColor];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.scrollView addSubview:title];

    UIView *signatureBar = [[UIView alloc] initWithFrame:CGRectMake((self.view.bounds.size.width - 48) / 2, 74, 48, 4)];
    signatureBar.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    signatureBar.layer.cornerRadius = 2;
    signatureBar.clipsToBounds = YES;
    [signatureBar.layer addSublayer:[IGTheme brandGradientLayerForView:signatureBar]];
    [self.scrollView addSubview:signatureBar];

    self.usernameField = [self makeFieldY:126 placeholder:@"Логин" secure:NO];
    [self.usernameField addTarget:self action:@selector(resetChallenge) forControlEvents:UIControlEventEditingChanged];
    self.passwordField = [self makeFieldY:182 placeholder:@"Пароль" secure:YES];
    self.codeField = [self makeFieldY:238 placeholder:@"Код подтверждения" secure:NO];
    self.codeField.keyboardType = UIKeyboardTypeNumberPad;
    self.codeField.hidden = YES;

    self.loginButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.loginButton.frame = CGRectMake(margin, 296, width, 48);
    self.loginButton.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.loginButton setTitle:@"Войти" forState:UIControlStateNormal];
    self.loginButton.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [self.loginButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.loginButton.layer.cornerRadius = 10;
    self.loginButton.layer.masksToBounds = YES;
    [self.loginButton.layer insertSublayer:[IGTheme brandGradientLayerForView:self.loginButton] atIndex:0];
    [self.loginButton addTarget:self action:@selector(loginTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.scrollView addSubview:self.loginButton];
    self.approvalButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.approvalButton.frame = CGRectMake(margin,80,width,42);
    self.approvalButton.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.approvalButton setTitle:@"Проверить вход с iPhone" forState:UIControlStateNormal];
    [self.approvalButton setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
    self.approvalButton.hidden = YES;
    [self.approvalButton addTarget:self action:@selector(checkPhoneApproval) forControlEvents:UIControlEventTouchUpInside];
    [self.scrollView addSubview:self.approvalButton];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    self.spinner.frame = CGRectMake(margin, 356, 24, 24);
    [self.scrollView addSubview:self.spinner];

    self.sessionField = [self makeFieldY:404 placeholder:@"sessionid или JSON сессии" secure:NO];
    self.sessionButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.sessionButton.frame = CGRectMake(margin, 456, width, 40);
    self.sessionButton.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.sessionButton setTitle:@"Войти по sessionid" forState:UIControlStateNormal];
    [self.sessionButton setTitleColor:[IGTheme textPrimaryColor] forState:UIControlStateNormal];
    self.sessionButton.titleLabel.font = [UIFont systemFontOfSize:15];
    self.sessionButton.layer.borderWidth = 1;
    self.sessionButton.layer.borderColor = [IGTheme borderColor].CGColor;
    self.sessionButton.layer.cornerRadius = 10;
    self.sessionButton.backgroundColor = [IGTheme surfaceColor];
    [self.sessionButton addTarget:self action:@selector(sessionLoginTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.scrollView addSubview:self.sessionButton];
    UIButton *warp = [UIButton buttonWithType:UIButtonTypeCustom];
    warp.frame = CGRectMake(margin,492,width,44);
    [warp setTitle:@"Shiro WARP" forState:UIControlStateNormal];
    [warp setTitleColor:[UIColor colorWithRed:0 green:.48 blue:.9 alpha:1] forState:UIControlStateNormal];
    [warp addTarget:self action:@selector(warp) forControlEvents:UIControlEventTouchUpInside];
    [self.scrollView addSubview:warp];
    self.scrollView.contentSize = CGSizeMake(width + margin * 2, 540);

    self.errorLabel = [[UILabel alloc] initWithFrame:CGRectMake(margin + 32, 352, width - 32, 44)];
    self.errorLabel.backgroundColor = [UIColor clearColor];
    self.errorLabel.numberOfLines = 0;
    self.errorLabel.font = [IGTheme secondaryFont];
    self.errorLabel.textColor = [IGTheme errorColor];
    self.errorLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.scrollView addSubview:self.errorLabel];
}

- (UITextField *)makeFieldY:(CGFloat)y placeholder:(NSString *)placeholder secure:(BOOL)secure {
    CGFloat margin = 24;
    CGFloat width = self.view.bounds.size.width - margin * 2;
    if (width < 10) width = 270;
    UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(margin, y, width, 44)];
    field.placeholder = placeholder;
    field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder
        attributes:@{NSForegroundColorAttributeName: [IGTheme textMutedColor]}];
    field.borderStyle = UITextBorderStyleNone;
    field.backgroundColor = [IGTheme surfaceColor];
    field.textColor = [IGTheme textPrimaryColor];
    field.font = [UIFont systemFontOfSize:15];
    field.layer.borderWidth = 1;
    field.layer.borderColor = [IGTheme borderColor].CGColor;
    field.layer.cornerRadius = 10;
    UIView *leftPadding = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 44)];
    field.leftView = leftPadding;
    field.leftViewMode = UITextFieldViewModeAlways;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.secureTextEntry = secure;
    [IGTheme configureTextField:field];
    field.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    field.returnKeyType = UIReturnKeyDone;
    field.delegate = self;
    [self.scrollView addSubview:field];
    return field;
}

- (void)beginSessionImport {
    [self view];
    [self setBusy:YES];
    [self.loginButton setTitle:@"Проверяю сессию…" forState:UIControlStateNormal];
}
- (void)finishSessionImport:(NSError *)error {
    [self setBusy:NO];
    [self.loginButton setTitle:@"Войти" forState:UIControlStateNormal];
    if (!error) return;
    NSString *kind = error.userInfo[IGErrorKindKey] ?: @"";
    NSString *message = @"Instagram не подтвердил вход. Проверьте соединение и действительность сессии.";
    if ([kind isEqual:@"keychain"]) {
        message = [NSString stringWithFormat:@"Не удалось сохранить вход в Keychain (код %ld).",(long)[IGSession sharedSession].lastKeychainStatus];
    } else if ([kind isEqual:@"import_file"]) {
        message = @"Не удалось прочитать файл сессии.";
    } else if ([@[@"network",@"rate_limited",@"checkpoint",@"challenge",@"login_required",@"two_factor"] containsObject:kind]) {
        message = IGLocalizedErrorText(error);
    } else if ([error.domain isEqual:NSURLErrorDomain]) {
        message = [NSString stringWithFormat:@"Ошибка подключения (код %ld). Проверьте сеть и дату на телефоне.",(long)error.code];
    }
    self.errorLabel.text = message;
    [[[UIAlertView alloc] initWithTitle:@"Вход по сессии" message:message delegate:nil cancelButtonTitle:@"ОК" otherButtonTitles:nil] show];
}
- (void)setBusy:(BOOL)busy {
    self.sessionField.enabled = !busy;
    self.approvalButton.enabled = self.sessionButton.enabled = !busy;
    self.usernameField.enabled = self.passwordField.enabled = self.codeField.enabled = !busy;
    self.navigationItem.leftBarButtonItem.enabled = !busy;
    self.loginButton.enabled = !busy;
    self.loginButton.alpha = busy ? 0.5 : 1.0;
    if (busy) [self.spinner startAnimating]; else [self.spinner stopAnimating];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == self.usernameField) {
        [self.passwordField becomeFirstResponder];
    } else if (textField == self.sessionField) {
        [self sessionLoginTapped];
    } else if (textField == self.codeField) {
        [self loginTapped];
    } else {
        [textField resignFirstResponder];
    }
    return NO;
}

- (void)sessionLoginTapped {
    NSString *value = [self.sessionField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([value length] == 0) {
        self.errorLabel.text = @"Вставь sessionid или JSON сессии";
        return;
    }
    self.errorLabel.text = @"";
    [self setBusy:YES];
    [[IGAPIClient sharedClient] loginWithSessionValue:value completion:^(NSError *error) {
        [self setBusy:NO];
        if (!error) {
            [[NSNotificationCenter defaultCenter] postNotificationName:IGSessionDidLoginNotification object:nil];
            return;
        }
        self.errorLabel.text = IGLocalizedErrorText(error);
    }];
}

- (void)resetChallenge {
    self.awaitingCode = NO;
    self.codeField.hidden = self.approvalButton.hidden = YES;
    self.codeField.text = @"";
}
- (void)checkPhoneApproval {
    if (!self.awaitingCode || !self.loginButton.enabled) return;
    [self.view endEditing:YES];
    [self setBusy:YES];
    NSString *name = [self.usernameField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    [[IGAPIClient sharedClient] checkPhoneApproval:name completion:^(NSError *error) {
        [self setBusy:NO];
        if (error) { self.errorLabel.text = IGLocalizedErrorText(error); return; }
        self.passwordField.text = @"";
        [[NSNotificationCenter defaultCenter] postNotificationName:IGSessionDidLoginNotification object:nil];
    }];
}
- (void)loginTapped {
    NSString *username = [self.usernameField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *password = self.passwordField.text ?: @"";
    NSString *code = self.awaitingCode ? (self.codeField.text ?: @"") : @"";
    if (self.awaitingCode && !code.length) { [self checkPhoneApproval]; return; }
    if ([username length] == 0 || [password length] == 0) {
        self.errorLabel.text = @"Введи логин и пароль";
        return;
    }
    // On the 2FA retry the password field still holds the password typed above.
    self.errorLabel.text = @"";
    [self setBusy:YES];
    [[IGAPIClient sharedClient] loginWithUsername:username password:password verificationCode:code
                                       completion:^(NSError *error) {
        [self setBusy:NO];
        if (!error) {
            self.passwordField.text = @"";
            [[NSNotificationCenter defaultCenter] postNotificationName:IGSessionDidLoginNotification object:nil];
            return;
        }
        NSString *kind = error.userInfo[IGErrorKindKey] ?: @"";
        if ([kind isEqualToString:@"two_factor"]) {
            self.awaitingCode = YES;
            self.approvalButton.hidden = NO;
            self.codeField.hidden = NO;
            [self.codeField becomeFirstResponder];
        }
        self.errorLabel.text = IGLocalizedErrorText(error);
    }];
}

- (void)keyboardWillShow:(NSNotification *)notification {
    NSDictionary *info = notification.userInfo;
    CGRect frame = [[info objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGFloat offset = MAX(0, frame.size.height - 70);
    [self.scrollView setContentOffset:CGPointMake(0, offset) animated:YES];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    [self.scrollView setContentOffset:CGPointMake(0, 0) animated:YES];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
