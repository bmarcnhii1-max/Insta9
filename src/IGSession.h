#import <Foundation/Foundation.h>

extern NSString *const IGSessionDidLoginNotification;
extern NSString *const IGSessionDidLogoutNotification;

/// Stable per-install device profile plus persisted authorization.
/// Mirrors instagrapi "settings": uuids, device settings, authorization_data.
/// The authorization blob lives in the Keychain, never in plain defaults/logs.
@interface IGSession : NSObject

+ (instancetype)sharedSession;
- (NSArray *)localIDs:(NSString *)key;
- (BOOL)saveLocalIDs:(NSArray *)ids key:(NSString *)key;

@property (nonatomic, copy, readonly) NSString *phoneId;
@property (nonatomic, copy, readonly) NSString *uuid;
@property (nonatomic, copy, readonly) NSString *clientSessionId;
@property (nonatomic, copy, readonly) NSString *advertisingId;
@property (nonatomic, copy, readonly) NSString *androidDeviceId;
@property (nonatomic, copy, readonly) NSString *appVersion;
@property (nonatomic, copy, readonly) NSString *versionCode;
@property (nonatomic, copy, readonly) NSString *bloksVersionId;
/// X-IG-App-ID header value (Instagram Android app id; verify at the M1 spike).
@property (nonatomic, copy, readonly) NSString *appId;
@property (nonatomic, copy, readonly) NSString *userAgent;
@property (nonatomic, copy, readonly) NSString *countryCode;
@property (nonatomic, copy) NSString *lastUsername;
@property (nonatomic, copy, readonly) NSString *timezoneName;
@property (nonatomic, copy, readonly) NSString *mid;
@property (nonatomic, copy, readonly) NSString *igURur;
@property (nonatomic, copy, readonly) NSString *igWWWClaim;
@property (nonatomic, copy, readonly) NSString *usdidUuid;
@property (nonatomic, copy, readonly) NSString *locale;
@property (nonatomic, copy, readonly) NSString *pigeonSessionId;
@property (nonatomic, copy, readonly) NSString *usdidPrivateKeyPem;
@property (nonatomic, assign, readonly) BOOL usdidRegistered;
- (void)storeUsdidUuid:(NSString *)uuid privateKeyPem:(NSString *)pem registered:(BOOL)registered;
/// Set from a two_factor response body; memory-only, never persisted.
@property (nonatomic, copy) NSString *pendingTwoFactorIdentifier;

@property (nonatomic, strong) NSDictionary *authorizationData; // nil when logged out
@property (nonatomic, copy, readonly) NSString *dsUserId;
@property (nonatomic, assign, readonly) BOOL isLoggedIn;
/// Last Keychain OSStatus from load/save, for surfacing persistence failures.
@property (nonatomic, assign, readonly) NSInteger lastKeychainStatus;

- (NSString *)authorizationHeader;
- (NSString *)timezoneOffsetString;
- (BOOL)saveAuthorizationData:(NSDictionary *)data username:(NSString *)username;
- (void)clearAuthorization;
/// Public account summaries contain only id and username.
- (NSArray *)savedAccounts;
- (BOOL)switchToAccount:(NSString *)userId;
- (void)beginAddingAccount;
- (BOOL)restoreSavedSession;
@property (atomic, readonly) NSUInteger accountGeneration;
/// Applies an instagrapi settings dict (uuids, device_settings, user_agent,
/// timezone) so an imported session keeps the exact profile it was created
/// with. Server rejects sessions presented from a different device profile.
- (void)applyImportedSettings:(NSDictionary *)settings;

- (void)updateMid:(NSString *)mid igWWWClaim:(NSString *)claim igURur:(NSString *)rur;
+ (BOOL)randomBytes:(void *)buffer length:(NSUInteger)length;
+ (NSUInteger)randomBelow:(NSUInteger)bound;

@end
