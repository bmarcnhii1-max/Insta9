#import "IGTheme.h"
#import <QuartzCore/QuartzCore.h>


static BOOL IGThemeColorEqual(UIColor *a, UIColor *b) {
    if (!a || !b) return NO;
    CGFloat r1 = 0, g1 = 0, b1 = 0, a1 = 0, r2 = 0, g2 = 0, b2 = 0, a2 = 0;
    if (![a getRed:&r1 green:&g1 blue:&b1 alpha:&a1]) return NO;
    if (![b getRed:&r2 green:&g2 blue:&b2 alpha:&a2]) return NO;
    return fabs(r1 - r2) < 0.02 && fabs(g1 - g2) < 0.02 && fabs(b1 - b2) < 0.02 && fabs(a1 - a2) < 0.02;
}
static UIColor *IGThemeMappedColor(UIColor *color, NSArray *fromColors, NSArray *toColors) {
    if (!color) return nil;
    for (NSUInteger i = 0; i < [fromColors count]; i++) {
        if (IGThemeColorEqual(color, fromColors[i])) return toColors[i];
    }
    return nil;
}
static NSAttributedString *IGThemeRemapAttributedText(NSAttributedString *attributed, NSArray *fromColors, NSArray *toColors) {
    if (!attributed || [attributed length] == 0) return attributed;
    NSMutableAttributedString *copy = [attributed mutableCopy];
    NSMutableArray *changes = [NSMutableArray array];
    [attributed enumerateAttributesInRange:NSMakeRange(0, [attributed length]) options:0 usingBlock:^(NSDictionary *attrs, NSRange range, BOOL *stop) {
        id color = attrs[NSForegroundColorAttributeName];
        if ([color isKindOfClass:[UIColor class]]) {
            UIColor *mapped = IGThemeMappedColor(color, fromColors, toColors);
            if (mapped) [changes addObject:@{@"range": [NSValue valueWithRange:range], @"color": mapped}];
        }
    }];
    for (NSDictionary *change in changes) {
        [copy addAttribute:NSForegroundColorAttributeName value:change[@"color"] range:[change[@"range"] rangeValue]];
    }
    return copy;
}
static void IGThemeApplyToView(UIView *view, NSArray *source, NSArray *target, BOOL insideSearchBar) {
    NSArray *surfaceSource = [source subarrayWithRange:NSMakeRange(0, 3)];
    NSArray *surfaceTarget = [target subarrayWithRange:NSMakeRange(0, 3)];
    NSArray *textSource = [source subarrayWithRange:NSMakeRange(3, 5)];
    NSArray *textTarget = [target subarrayWithRange:NSMakeRange(3, 5)];
    if ([view isKindOfClass:[UINavigationBar class]]) {
        UINavigationBar *bar = (UINavigationBar *)view;
        if ([bar respondsToSelector:@selector(setBarTintColor:)]) bar.barTintColor = [IGTheme navigationBarBackgroundColor];
        bar.tintColor = [IGTheme barButtonTintColor];
    } else if ([view isKindOfClass:[UITabBar class]]) {
        UITabBar *bar = (UITabBar *)view;
        if ([bar respondsToSelector:@selector(setBarTintColor:)]) bar.barTintColor = [IGTheme tabBarBackgroundColor];
        bar.tintColor = [IGTheme themeMode] == IGThemeModeClassic ? target[7] : target[3];
    } else if ([view isKindOfClass:[UISearchBar class]]) {
        UISearchBar *bar = (UISearchBar *)view;
        if ([bar respondsToSelector:@selector(setBarTintColor:)]) bar.barTintColor = target[0];
        bar.tintColor = target[4];
    } else if ([view isKindOfClass:[UISegmentedControl class]]) {
        [(UISegmentedControl *)view setTintColor:[IGTheme accentColor]];
    } else if ([view isKindOfClass:[UIActivityIndicatorView class]]) {
        [(UIActivityIndicatorView *)view setColor:target[4]];
    }
    BOOL childInsideSearchBar = insideSearchBar || [view isKindOfClass:[UISearchBar class]];
    if ([view isKindOfClass:[UITextField class]] && childInsideSearchBar) {
        UITextField *field = (UITextField *)view;
        field.backgroundColor = target[1];
        field.textColor = target[3];
    } else {
        UIColor *mappedBackground = IGThemeColorEqual(view.backgroundColor, source[7]) ? target[7] :
            IGThemeMappedColor(view.backgroundColor, surfaceSource, surfaceTarget);
        if (mappedBackground) view.backgroundColor = mappedBackground;
    }
    if ([view isKindOfClass:[UITextField class]]) {
        UITextField *field = (UITextField *)view;
        [IGTheme configureTextField:field];
        if (!childInsideSearchBar) {
            UIColor *mapped = IGThemeMappedColor(field.textColor, textSource, textTarget);
            if (mapped) field.textColor = mapped;
        }
        if (field.attributedPlaceholder) {
            field.attributedPlaceholder = (NSAttributedString *)IGThemeRemapAttributedText(field.attributedPlaceholder, textSource, textTarget);
        }
    }
    if ([view isKindOfClass:[UITextView class]]) {
        UITextView *textView = (UITextView *)view;
        UIColor *mapped = IGThemeMappedColor(textView.textColor, textSource, textTarget);
        if (mapped) textView.textColor = mapped;
    }
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        UIColor *mapped = IGThemeMappedColor(label.textColor, textSource, textTarget);
        if (mapped) label.textColor = mapped;
        if (label.attributedText) {
            label.attributedText = (NSAttributedString *)IGThemeRemapAttributedText(label.attributedText, textSource, textTarget);
        }
    }
    if ([view isKindOfClass:[UIButton class]]) {
        UIButton *button = (UIButton *)view;
        NSArray *states = @[@(UIControlStateNormal), @(UIControlStateHighlighted), @(UIControlStateSelected), @(UIControlStateDisabled)];
        for (NSNumber *stateNumber in states) {
            UIControlState state = [stateNumber unsignedIntegerValue];
            UIColor *mapped = IGThemeMappedColor([button titleColorForState:state], textSource, textTarget);
            if (mapped) [button setTitleColor:mapped forState:state];
        }
    }
    if ([view isKindOfClass:[UITableView class]]) {
        [(UITableView *)view setSeparatorColor:target[2]];
    }
    if (view.layer.borderColor) {
        UIColor *borderColor = [UIColor colorWithCGColor:view.layer.borderColor];
        UIColor *mapped = IGThemeMappedColor(borderColor, surfaceSource, surfaceTarget);
        if (mapped) view.layer.borderColor = mapped.CGColor;
    }
    for (UIView *subview in view.subviews) {
        IGThemeApplyToView(subview, source, target, childInsideSearchBar);
    }
}
static void IGReloadTablesInView(UIView *view) {
    if ([view isKindOfClass:[UITableView class]]) [(UITableView *)view reloadData];
    else if ([view isKindOfClass:[UICollectionView class]]) [(UICollectionView *)view reloadData];
    for (UIView *subview in view.subviews) IGReloadTablesInView(subview);
}

@implementation IGTheme

NSString *const IGThemeDidChangeNotification = @"IGThemeDidChangeNotification";
static NSString *const IGDarkModeDefaultsKey = @"insta9.darkMode";
static NSString *const IGClassicKey = @"insta9.classic";
static NSArray *previousPalette;

+ (NSArray *)palette {
    return @[[self backgroundColor], [self surfaceColor], [self borderColor],
             [self textPrimaryColor], [self textSecondaryColor], [self textMutedColor],
             [self errorColor], [self accentColor]];
}

+ (IGThemeMode)themeMode {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:IGClassicKey]) return IGThemeModeClassic;
    return [self isDarkMode] ? IGThemeModeDark : IGThemeModeLight;
}

+ (BOOL)isDarkMode {
    return [[NSUserDefaults standardUserDefaults] boolForKey:IGDarkModeDefaultsKey];
}

+ (void)setDarkMode:(BOOL)dark {
    [self setThemeMode:dark ? IGThemeModeDark : IGThemeModeLight];
}

+ (void)setThemeMode:(IGThemeMode)mode {
    if ([self themeMode] == mode) return;
    previousPalette = [self palette];
    [[NSUserDefaults standardUserDefaults] setBool:mode == IGThemeModeClassic forKey:IGClassicKey];
    [[NSUserDefaults standardUserDefaults] setBool:mode == IGThemeModeDark forKey:IGDarkModeDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:IGThemeDidChangeNotification object:nil];
}

+ (UIColor *)backgroundColor {
    if ([self themeMode] == IGThemeModeClassic) return [UIColor colorWithRed:.93 green:.94 blue:.95 alpha:1];
    return [self isDarkMode]
        ? [UIColor colorWithWhite:0.045 alpha:1]
        : [UIColor colorWithRed:0.980 green:0.969 blue:0.949 alpha:1.0];
}
+ (UIColor *)surfaceColor {
    return [self isDarkMode] ? [UIColor colorWithWhite:0.15 alpha:1] : [UIColor whiteColor];
}
+ (UIColor *)borderColor {
    if ([self themeMode] == IGThemeModeClassic) return [UIColor colorWithRed:.78 green:.81 blue:.84 alpha:1];
    return [self isDarkMode]
        ? [UIColor colorWithWhite:0.24 alpha:1]
        : [UIColor colorWithRed:0.906 green:0.878 blue:0.843 alpha:1.0];
}
+ (UIColor *)textPrimaryColor {
    if ([self themeMode] == IGThemeModeClassic) return [UIColor colorWithRed:.15 green:.18 blue:.21 alpha:1];
    return [self isDarkMode]
        ? [UIColor colorWithWhite:0.96 alpha:1]
        : [UIColor colorWithRed:0.149 green:0.129 blue:0.110 alpha:1.0];
}
+ (UIColor *)textSecondaryColor {
    if ([self themeMode] == IGThemeModeClassic) return [UIColor colorWithRed:.34 green:.39 blue:.44 alpha:1];
    return [self isDarkMode]
        ? [UIColor colorWithWhite:0.72 alpha:1]
        : [UIColor colorWithRed:0.541 green:0.490 blue:0.431 alpha:1.0];
}
+ (UIColor *)textMutedColor {
    if ([self themeMode] == IGThemeModeClassic) return [UIColor colorWithRed:.42 green:.47 blue:.52 alpha:1];
    return [self isDarkMode]
        ? [UIColor colorWithWhite:0.59 alpha:1]
        : [UIColor colorWithRed:0.722 green:0.671 blue:0.608 alpha:1.0];
}
+ (UIColor *)accentColor {
    if ([self themeMode] == IGThemeModeClassic) return [UIColor colorWithRed:.19 green:.37 blue:.51 alpha:1];
    return [UIColor colorWithRed:0.769 green:0.208 blue:0.518 alpha:1.0];
}
+ (UIColor *)navigationBarTintColor {
    if ([self themeMode] == IGThemeModeClassic) return [UIColor colorWithRed:.22 green:.41 blue:.56 alpha:1];
    return [UIColor colorWithRed:0.300 green:0.260 blue:0.230 alpha:1.0];
}
+ (UIColor *)errorColor {
    return [self isDarkMode]
        ? [UIColor colorWithRed:0.950 green:0.380 blue:0.320 alpha:1.0]
        : [UIColor colorWithRed:0.702 green:0.149 blue:0.122 alpha:1.0];
}

+ (UIColor *)navigationBarBackgroundColor {
    if ([self themeMode] == IGThemeModeClassic) return [self navigationBarTintColor];
    return [self isDarkMode]
        ? [self backgroundColor]
        : [UIColor colorWithRed:0.300 green:0.260 blue:0.230 alpha:1.0];
}
+ (UIColor *)tabBarBackgroundColor {
    return [self isDarkMode]
        ? [self backgroundColor]
        : [UIColor whiteColor];
}
+ (UIColor *)barButtonTintColor {
    return [UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)] ? [UIColor whiteColor] : [self navigationBarBackgroundColor];
}
+ (void)configureTextField:(UITextField *)field {
    field.keyboardAppearance = [self isDarkMode] ? UIKeyboardAppearanceDark : UIKeyboardAppearanceLight;
}
+ (CGSize)aspectFitSize:(CGSize)size maxWidth:(CGFloat)maxWidth maxHeight:(CGFloat)maxHeight {
    if (size.width <= 0 || size.height <= 0 || maxWidth <= 0 || maxHeight <= 0) {
        return CGSizeMake(maxWidth, maxHeight);
    }
    CGFloat scale = MIN(maxWidth / size.width, maxHeight / size.height);
    return CGSizeMake(size.width * scale, size.height * scale);
}

+ (UIFont *)wordmarkFont { return [UIFont boldSystemFontOfSize:30]; }
+ (UIFont *)titleFont { return [UIFont boldSystemFontOfSize:17]; }
+ (UIFont *)bodyFont { return [UIFont systemFontOfSize:14]; }
+ (UIFont *)secondaryFont { return [UIFont systemFontOfSize:13]; }
+ (UIFont *)smallFont { return [UIFont systemFontOfSize:11]; }

+ (void)installAppearance {
    [[UINavigationBar appearance] setTintColor:[self barButtonTintColor]];
    if ([UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)]) [[UINavigationBar appearance] setBarTintColor:[self navigationBarBackgroundColor]];
    [[UINavigationBar appearance] setTitleTextAttributes:@{
        NSForegroundColorAttributeName: [UIColor whiteColor],
        NSFontAttributeName: [UIFont boldSystemFontOfSize:16],
    }];
    [[UITabBar appearance] setTintColor:[self themeMode] == IGThemeModeClassic ? [self accentColor] : [self isDarkMode]
        ? [self textPrimaryColor]
        : [UIColor colorWithRed:0.169 green:0.129 blue:0.106 alpha:1.0]];
    if ([UITabBar instancesRespondToSelector:@selector(setBarTintColor:)]) [[UITabBar appearance] setBarTintColor:[self tabBarBackgroundColor]];
    [[UISegmentedControl appearance] setTintColor:[self accentColor]];
    if ([UISearchBar instancesRespondToSelector:@selector(setBarTintColor:)]) [[UISearchBar appearance] setBarTintColor:[self backgroundColor]];
    if ([UINavigationBar instancesRespondToSelector:@selector(setTranslucent:)]) {
        [[UINavigationBar appearance] setTranslucent:NO];
    }
    if ([UITabBar instancesRespondToSelector:@selector(setTranslucent:)]) {
        [[UITabBar appearance] setTranslucent:NO];
    }
    [[UIApplication sharedApplication] setStatusBarStyle:UIStatusBarStyleLightContent animated:YES];
}

+ (CAGradientLayer *)brandGradientLayerForView:(UIView *)view {
    CAGradientLayer *layer = [CAGradientLayer layer];
    layer.frame = view.bounds;
    layer.colors = [self themeMode] == IGThemeModeClassic ? @[
        (id)[UIColor colorWithRed:.32 green:.52 blue:.68 alpha:1].CGColor,
        (id)[self accentColor].CGColor
    ] : @[
        (id)[UIColor colorWithRed:0.514 green:0.227 blue:0.706 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.988 green:0.114 blue:0.114 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.988 green:0.690 blue:0.243 alpha:1.0].CGColor,
    ];
    layer.startPoint = CGPointMake(0.0, 1.0);
    layer.endPoint = CGPointMake(1.0, 0.0);
    layer.cornerRadius = view.layer.cornerRadius;
    return layer;
}

+ (UIView *)avatarRingViewWithSize:(CGFloat)size {
    UIView *ring = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size, size)];
    ring.backgroundColor = [self accentColor];
    ring.layer.cornerRadius = size / 2.0;
    ring.clipsToBounds = YES;
    return ring;
}

+ (void)configureAvatarImageView:(UIImageView *)imageView {
    imageView.contentMode = UIViewContentModeScaleAspectFill;
    imageView.clipsToBounds = YES;
    imageView.backgroundColor = [self borderColor];
    imageView.layer.cornerRadius = imageView.frame.size.width / 2.0;
    if (imageView.frame.size.width > 4) {
        imageView.layer.borderWidth = 2.0;
        imageView.layer.borderColor = [self surfaceColor].CGColor;
    }
    imageView.clipsToBounds = YES;
}

+ (UILabel *)titleViewWithText:(NSString *)text {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 220, 44)];
    label.text = text;
    label.font = [UIFont boldSystemFontOfSize:16];
    label.textColor = [UIColor whiteColor];
    label.backgroundColor = [UIColor clearColor];
    label.textAlignment = NSTextAlignmentCenter;
    [label sizeToFit];
    return label;
}


+ (void)applyThemeToViewHierarchy:(UIView *)rootView {
    if (!rootView) return;
    NSArray *target = [self palette];
    IGThemeApplyToView(rootView, previousPalette ?: target, target, NO);
}
+ (void)reloadTablesInViewHierarchy:(UIView *)rootView {
    if (!rootView) return;
    IGReloadTablesInView(rootView);
}

@end
