#import <UIKit/UIKit.h>

extern NSString *const IGThemeDidChangeNotification;

typedef NS_ENUM(NSInteger, IGThemeMode) {
    IGThemeModeLight, IGThemeModeDark, IGThemeModeClassic
};

/// insta9 visual theme: warm paper neutrals, one brand accent
/// (Instagram gradient reserved for the primary action, avatar rings
/// and selection). All colors are iOS 6-safe UIColor literals.
@interface IGTheme : NSObject

+ (UIColor *)backgroundColor;    // warm paper
+ (UIColor *)surfaceColor;       // cards
+ (UIColor *)borderColor;        // hairlines
+ (UIColor *)textPrimaryColor;
+ (UIColor *)textSecondaryColor;
+ (UIColor *)textMutedColor;
+ (UIColor *)accentColor;        // magenta-red brand accent, text-safe
+ (UIColor *)navigationBarTintColor; // warm graphite bar tint (not accent)
+ (UIColor *)errorColor;

+ (UIColor *)navigationBarBackgroundColor;
+ (UIColor *)tabBarBackgroundColor;
+ (UIColor *)barButtonTintColor;
+ (void)configureTextField:(UITextField *)field;
+ (void)applyThemeToViewHierarchy:(UIView *)rootView;
+ (void)reloadTablesInViewHierarchy:(UIView *)rootView;
+ (CGSize)aspectFitSize:(CGSize)size maxWidth:(CGFloat)maxWidth maxHeight:(CGFloat)maxHeight;

+ (UIFont *)wordmarkFont;
+ (UIFont *)titleFont;
+ (UIFont *)bodyFont;
+ (UIFont *)secondaryFont;
+ (UIFont *)smallFont;

/// Dark mode (persisted in user defaults; default off).
+ (IGThemeMode)themeMode;
+ (void)setThemeMode:(IGThemeMode)mode;
+ (BOOL)isDarkMode;
+ (void)setDarkMode:(BOOL)dark;

/// Installs navigation/tab bar appearance (call once at launch).
+ (void)installAppearance;

/// Diagonal Instagram-brand gradient (purple -> red -> orange) as a layer
/// filling the view's bounds. Used only for the primary button and the
/// small signature bar under the wordmark.
+ (CAGradientLayer *)brandGradientLayerForView:(UIView *)view;

/// Circular avatar with a 2pt accent ring painted by a container view.
+ (UIView *)avatarRingViewWithSize:(CGFloat)size;
+ (UILabel *)titleViewWithText:(NSString *)text;
+ (void)configureAvatarImageView:(UIImageView *)imageView;

@end
