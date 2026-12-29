#import "IGSession.h"
#import "IGProtocol.h"
#import <Security/Security.h>
#include <stdlib.h>

NSString *const IGSessionDidLoginNotification = @"IGSessionDidLoginNotification";
NSString *const IGSessionDidLogoutNotification = @"IGSessionDidLogoutNotification";

static NSString *const IGKeychainService = @"local.insta9.session";
static NSString *const IGKeychainAccount = @"authorization_data";
static NSString *const IGSelectedAccount = @"insta9.selectedAccount";

@interface IGSession ()
@property (atomic, readwrite) NSUInteger accountGeneration;
@property (nonatomic, copy) NSString *phoneId;
@property (nonatomic, copy) NSString *uuid;
@property (nonatomic, copy) NSString *clientSessionId;
@property (nonatomic, copy) NSString *advertisingId;
@property (nonatomic, copy) NSString *androidDeviceId;
@property (nonatomic, copy) NSString *appVersion;
@property (nonatomic, copy) NSString *versionCode;
@property (nonatomic, copy) NSString *bloksVersionId;
@property (nonatomic, copy) NSString *appId;
@end

static NSString *IGImportedString(id v) {
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return nil;
}

@implementation IGSession {
    NSDictionary *_authorizationData;
    NSInteger _lastKeychainStatus;
    NSString *_importedUserAgent;
    NSString *_countryCodeOverride;
    NSString *_timezoneOffsetOverride;
    NSString *_timezoneNameOverride;
    NSString *_mid;
    NSString *_igURur;
    NSString *_igWWWClaim;
    NSString *_usdidUuid;
    NSString *_usdidPrivateKeyPem;
    BOOL _usdidRegistered;
    NSString *_locale;
    NSString *_pigeonSessionId;
    NSString *_activeAccount;
    NSDictionary *_baseProfile;
}

+ (instancetype)sharedSession {
    static IGSession *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[self alloc] init]; });
    return shared;
}

+ (BOOL)randomBytes:(void *)buffer length:(NSUInteger)length {
    // arc4random() exists on iOS 6 too, unlike SecRandomCopyBytes (iOS 7+).
    unsigned char *bytes = (unsigned char *)buffer;
    for (NSUInteger i = 0; i < length; i += 4) {
        uint32_t r = (uint32_t)arc4random();
        memcpy(bytes + i, &r, MIN(4, length - i));
    }
    return YES;
}

+ (NSUInteger)randomBelow:(NSUInteger)bound {
    if (bound == 0) return 0;
    // Rejection sampling to avoid modulo bias; replaces arc4random_uniform (iOS 7+).
    uint32_t limit = (uint32_t)(0xFFFFFFFFu - (0xFFFFFFFFu % bound));
    uint32_t r;
    do { r = (uint32_t)arc4random(); } while (r > limit);
    return r % bound;
}

+ (NSString *)lowerUUID {
    return [[NSUUID UUID] UUIDString].lowercaseString;
}

+ (NSString *)storedOrGenerated:(NSString *)key {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *value = [defaults stringForKey:key];
    if ([value length] == 0) {
        value = [self lowerUUID];
        [defaults setObject:value forKey:key];
        [defaults synchronize];
    }
    return value;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        _phoneId = [[self class] storedOrGenerated:@"insta9.session.phone_id"];
        _uuid = [[self class] storedOrGenerated:@"insta9.session.uuid"];
        _clientSessionId = [[self class] storedOrGenerated:@"insta9.session.client_session_id"];
        _advertisingId = [[self class] storedOrGenerated:@"insta9.session.advertising_id"];
        NSString *androidId = [defaults stringForKey:@"insta9.session.android_device_id"];
        if ([androidId length] == 0) {
            unsigned char bytes[8];
            [[self class] randomBytes:bytes length:sizeof(bytes)];
            NSMutableString *hex = [NSMutableString stringWithString:@"android-"];
            for (int i = 0; i < 8; i++) [hex appendFormat:@"%02x", bytes[i]];
            androidId = [NSString stringWithString:hex];
            [defaults setObject:androidId forKey:@"insta9.session.android_device_id"];
            [defaults synchronize];
        }
        _androidDeviceId = androidId;

        // Current instagrapi default app profile (config.py, Instagram 449),
        // unless an imported session pinned a different profile.
        _appVersion = [defaults stringForKey:@"insta9.session.app_version"] ?: @"449.0.0.52.84";
        _versionCode = [defaults stringForKey:@"insta9.session.version_code"] ?: @"1079242191";
        _bloksVersionId = [defaults stringForKey:@"insta9.session.bloks_version_id"] ?: @"799db3e387d7a21a19c72918b8698b6cd28a1516ade363792c100ed45a0f9f0b";
        _importedUserAgent = [defaults stringForKey:@"insta9.session.user_agent"];
        _countryCodeOverride = [defaults stringForKey:@"insta9.session.country_code"];
        _timezoneOffsetOverride = [defaults stringForKey:@"insta9.session.timezone_offset"];
        _timezoneNameOverride = [defaults stringForKey:@"insta9.session.timezone_name"];
        _appId = @"567067343352427";
        _locale = [defaults stringForKey:@"insta9.session.locale"] ?: @"en_US";
        _pigeonSessionId = [[self class] storedOrGenerated:@"insta9.session.pigeon_session_id"];
        _lastUsername = @"";
        _baseProfile = [self profile];
        [self resetAccount];
        [self restoreSavedSession];
    }
    return self;
}

- (NSString *)userAgent {
    if ([_importedUserAgent length] > 0) return _importedUserAgent;
    // USER_AGENT_BASE from instagrapi config.py with its default device profile.
    return [NSString stringWithFormat:
            @"Instagram %@ Android (34/14; 480dpi; 1344x2992; Google/google; Pixel 8 Pro; husky; husky; en_US; %@)",
            _appVersion, _versionCode];
}

- (NSString *)countryCode {
    return [_countryCodeOverride length] > 0 ? _countryCodeOverride : @"1";
}

- (NSString *)timezoneOffsetString {
    if ([_timezoneOffsetOverride length] > 0) return _timezoneOffsetOverride;
    // Static profile offset paired with en_US / America/New_York below:
    // one internally consistent device profile (spike variable: if the
    // server checkpoints, match profile country/offset to the egress IP).
    return @"-14400";
}

- (NSString *)timezoneName {
    return [_timezoneNameOverride length] > 0 ? _timezoneNameOverride : @"America/New_York";
}

- (void)applyImportedSettings:(NSDictionary *)settings {
    if (![settings isKindOfClass:[NSDictionary class]]) return;
    if (_activeAccount) [self beginAddingAccount];
    NSDictionary *uuids = [settings[@"uuids"] isKindOfClass:[NSDictionary class]] ? settings[@"uuids"] : @{};
    NSDictionary *deviceSettings = [settings[@"device_settings"] isKindOfClass:[NSDictionary class]] ? settings[@"device_settings"] : @{};

    NSString *value;
    value = IGImportedString(uuids[@"phone_id"]);
    if (value) _phoneId = value;
    value = IGImportedString(uuids[@"uuid"]);
    if (value) _uuid = value;
    value = IGImportedString(uuids[@"client_session_id"]);
    if (value) _clientSessionId = value;
    value = IGImportedString(uuids[@"advertising_id"]);
    if (value) _advertisingId = value;
    value = IGImportedString(uuids[@"device_id"]);
    if (value) _androidDeviceId = value;

    value = IGImportedString(deviceSettings[@"app_version"]);
    if (value) _appVersion = value;
    value = IGImportedString(deviceSettings[@"version_code"]);
    if (value) _versionCode = value;
    value = IGImportedString(deviceSettings[@"bloks_versioning_id"]);
    if (value) _bloksVersionId = value;

    value = IGImportedString(settings[@"user_agent"]);
    if (value) _importedUserAgent = value;
    value = IGImportedString(settings[@"timezone_offset"]);
    if (value) _timezoneOffsetOverride = value;
    value = IGImportedString(settings[@"timezone_name"]);
    if (value) _timezoneNameOverride = value;
    value = IGImportedString(settings[@"mid"]);
    if (value) _mid = value;
    value = IGImportedString(settings[@"ig_u_rur"]);
    if (value) _igURur = value;
    value = IGImportedString(settings[@"ig_www_claim"]);
    if (value) _igWWWClaim = value;
    NSDictionary *usdid = [settings[@"usdid"] isKindOfClass:[NSDictionary class]] ? settings[@"usdid"] : nil;
    if (usdid) {
        value = IGImportedString(usdid[@"usdid"]);
        if (value) _usdidUuid = value;
        value = IGImportedString(usdid[@"private_key"]);
        if (value) _usdidPrivateKeyPem = value;
    }
    value = IGImportedString(settings[@"locale"]);
    if (value) _locale = value;
    if (usdid) _usdidRegistered = [IGImportedString(usdid[@"registered"]) boolValue];
    value = IGImportedString(settings[@"country_code"]);
    if (value) _countryCodeOverride = value;
}

- (NSDictionary *)authorizationData {
    @synchronized (self) { return _authorizationData; }
}

- (void)setAuthorizationData:(NSDictionary *)authorizationData {
    @synchronized (self) {
        if (_activeAccount) [self resetAccount];
        _authorizationData = [authorizationData copy];
    }
}

- (NSInteger)lastKeychainStatus {
    @synchronized (self) { return _lastKeychainStatus; }
}

- (NSString *)dsUserId {
    @synchronized (self) { return _activeAccount ?: IGImportedString(_authorizationData[@"ds_user_id"]) ?: @""; }
}

- (BOOL)isLoggedIn {
    @synchronized (self) { return _activeAccount.length > 0; }
}

- (NSString *)authorizationHeader {
    return [IGProtocol authorizationHeaderForData:[self authorizationData] ?: @{}];
}

- (void)setLastUsername:(NSString *)lastUsername {
    _lastUsername = [lastUsername copy];
}

#pragma mark - Keychain persistence

- (NSDictionary *)profile {
    return @{
        @"uuids": @{@"phone_id": _phoneId, @"uuid": _uuid, @"client_session_id": _clientSessionId,
                    @"advertising_id": _advertisingId, @"device_id": _androidDeviceId},
        @"device_settings": @{@"app_version": _appVersion, @"version_code": _versionCode,
                              @"bloks_versioning_id": _bloksVersionId},
        @"user_agent": _importedUserAgent ?: @"", @"locale": _locale,
        @"timezone_offset": self.timezoneOffsetString, @"timezone_name": self.timezoneName,
        @"country_code": self.countryCode, @"mid": _mid ?: @"",
        @"ig_www_claim": _igWWWClaim ?: @"", @"ig_u_rur": _igURur ?: @"",
        @"usdid": @{@"usdid": _usdidUuid ?: @"", @"private_key": _usdidPrivateKeyPem ?: @"",
                    @"registered": @(_usdidRegistered)}
    };
}

- (NSMutableDictionary *)queryForAccount:(NSString *)account {
    NSMutableDictionary *query = [@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: IGKeychainService,
    } mutableCopy];
    if (account) query[(__bridge id)kSecAttrAccount] = account;
    return query;
}

- (NSDictionary *)readAccount:(NSString *)account {
    if (!account.length) return nil;
    NSMutableDictionary *query = [self queryForAccount:account];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    _lastKeychainStatus = status;
    if (status != errSecSuccess || !result) return nil;
    NSData *data = (__bridge_transfer NSData *)result;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if ([obj isKindOfClass:[NSDictionary class]]) return obj;
    _lastKeychainStatus = errSecDecode;
    return nil;
}

- (NSString *)accountForData:(NSDictionary *)data {
    if (![data isKindOfClass:[NSDictionary class]]) return nil;
    NSString *token = data[@"sessionid"];
    if (![token isKindOfClass:[NSString class]] || !token.length) return nil;
    NSString *uid = IGImportedString(data[@"ds_user_id"]);
    if (!uid.length) {
        NSString *decoded = [token stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
        NSArray *parts = [decoded componentsSeparatedByString:@":"];
        if (parts.count > 1) uid = parts[0];
    }
    if (!uid.length || uid.length > 20) return nil;
    for (NSUInteger i = 0; i < uid.length; ++i) {
        unichar c = [uid characterAtIndex:i];
        if (c < '0' || c > '9') return nil;
    }
    return uid;
}

- (BOOL)writeData:(NSDictionary *)data username:(NSString *)name migrating:(BOOL)migrating {
    NSString *uid = [self accountForData:data];
    if (!uid || ![NSJSONSerialization isValidJSONObject:data]) {
        _lastKeychainStatus = errSecParam;
        return NO;
    }
    NSDictionary *record = @{@"auth": data, @"username": name ?: @"", @"profile": [self profile]};
    NSData *json = [NSJSONSerialization dataWithJSONObject:record options:0 error:nil];
    if (!json) { _lastKeychainStatus = errSecParam; return NO; }
    NSMutableDictionary *query = [self queryForAccount:migrating ? IGKeychainAccount : uid];
    NSDictionary *changes = @{
        (__bridge id)kSecAttrAccount: uid,
        (__bridge id)kSecValueData: json,
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    };
    // Rename the legacy item and replace its payload atomically.
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)changes);
    if (!migrating && status == errSecItemNotFound) {
        [query addEntriesFromDictionary:changes];
        status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
    }
    _lastKeychainStatus = status;
    return status == errSecSuccess;
}

- (void)activateData:(NSDictionary *)data username:(NSString *)name {
    _activeAccount = [[self accountForData:data] copy];
    _authorizationData = [data copy];
    _lastUsername = [name copy] ?: @"";
    self.pendingTwoFactorIdentifier = nil;
    self.accountGeneration++;
    [[NSUserDefaults standardUserDefaults] setObject:_activeAccount forKey:IGSelectedAccount];
}

- (BOOL)saveAuthorizationData:(NSDictionary *)data username:(NSString *)username {
    @synchronized (self) {
        if (![self writeData:data username:username migrating:NO]) {
            if (!_activeAccount) [self resetAccount];
            return NO;
        }
        [self activateData:data username:username];
        return YES;
    }
}

- (NSArray *)savedAccounts {
    @synchronized (self) {
        NSMutableDictionary *query = [self queryForAccount:nil];
        query[(__bridge id)kSecReturnAttributes] = @YES;
        query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitAll;
        CFTypeRef result = NULL;
        _lastKeychainStatus = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
        NSArray *items = (__bridge_transfer NSArray *)result;
        NSMutableArray *accounts = [NSMutableArray array];
        for (NSDictionary *item in items) {
            NSString *uid = item[(__bridge id)kSecAttrAccount];
            if ([uid isEqualToString:IGKeychainAccount]) continue;
            NSDictionary *record = [self readAccount:uid];
            if (![[self accountForData:record[@"auth"]] isEqualToString:uid]) continue;
            [accounts addObject:@{@"id": uid, @"username": IGImportedString(record[@"username"]) ?: @""}];
        }
        return [accounts sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"id" ascending:YES]]];
    }
}

- (BOOL)switchToAccount:(NSString *)userId {
    @synchronized (self) {
        NSDictionary *record = [self readAccount:userId];
        if (![[self accountForData:record[@"auth"]] isEqualToString:userId] ||
            ![record[@"profile"] isKindOfClass:[NSDictionary class]]) return NO;
        [self resetAccount];
        [self applyImportedSettings:record[@"profile"]];
        [self activateData:record[@"auth"] username:IGImportedString(record[@"username"])];
        for (NSString *key in @[@"sessionid", @"ds_user_id", @"csrftoken", @"mid", @"rur", @"ig_did"]) {
            NSString *value = IGImportedString(_authorizationData[key]);
            if (!value.length) continue;
            NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:@{
                NSHTTPCookieName: key, NSHTTPCookieValue: value,
                NSHTTPCookieDomain: @".instagram.com", NSHTTPCookiePath: @"/",
                NSHTTPCookieSecure: @"TRUE", NSHTTPCookieDiscard: @"TRUE"
            }];
            if (cookie && cookie.isSessionOnly) [[NSHTTPCookieStorage sharedHTTPCookieStorage] setCookie:cookie];
        }
        return YES;
    }
}

- (BOOL)restoreSavedSession {
    @synchronized (self) {
        if (_activeAccount) return YES;
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        NSDictionary *legacy = [self readAccount:IGKeychainAccount];
        if (!legacy && _lastKeychainStatus != errSecItemNotFound && _lastKeychainStatus != errSecDecode) return NO;
        NSString *legacyId = [self accountForData:legacy];
        if (legacyId) {
            // A sign-in after an interrupted migration can already have saved
            // a newer record. Never replace it with the old credentials.
            NSDictionary *existing = [self readAccount:legacyId];
            if ([[self accountForData:existing[@"auth"]] isEqualToString:legacyId] &&
                [existing[@"profile"] isKindOfClass:[NSDictionary class]]) {
                NSDictionary *query = [self queryForAccount:IGKeychainAccount];
                _lastKeychainStatus = SecItemDelete((__bridge CFDictionaryRef)query);
                if (_lastKeychainStatus != errSecSuccess && _lastKeychainStatus != errSecItemNotFound) return NO;
                legacy = nil;
            } else if (_lastKeychainStatus != errSecItemNotFound) {
                return NO;
            }
        }
        if (legacy && legacyId) {
            _mid = [defaults stringForKey:@"insta9.session.mid"];
            _igURur = [defaults stringForKey:@"insta9.session.ig_u_rur"];
            _igWWWClaim = [defaults stringForKey:@"insta9.session.ig_www_claim"];
            _usdidUuid = [defaults stringForKey:@"insta9.session.usdid_uuid"];
            _usdidPrivateKeyPem = [defaults stringForKey:@"insta9.session.usdid_private_key"];
            _usdidRegistered = [defaults boolForKey:@"insta9.session.usdid_registered"];
            NSString *name = [defaults stringForKey:@"insta9.session.last_username"];
            if (![self writeData:legacy username:name migrating:YES]) {
                [self resetAccount];
                return NO;
            }
            [defaults setObject:legacyId forKey:IGSelectedAccount];
        }
        for (NSString *key in @[@"mid", @"ig_u_rur", @"ig_www_claim", @"usdid_uuid",
                                @"usdid_private_key", @"usdid_registered", @"last_username"]) {
            [defaults removeObjectForKey:[@"insta9.session." stringByAppendingString:key]];
        }
        [defaults synchronize];
        NSString *preferred = [defaults stringForKey:IGSelectedAccount];
        if (preferred.length && [self switchToAccount:preferred]) return YES;
        for (NSDictionary *account in [self savedAccounts]) {
            if ([self switchToAccount:account[@"id"]]) return YES;
        }
        return NO;
    }
}

- (void)storeUsdidUuid:(NSString *)uuid privateKeyPem:(NSString *)pem registered:(BOOL)registered {
    @synchronized (self) {
        if (uuid) _usdidUuid = [uuid copy];
        if (pem) _usdidPrivateKeyPem = [pem copy];
        _usdidRegistered = registered;
        if (_activeAccount) [self writeData:_authorizationData username:_lastUsername migrating:NO];
    }
}

- (void)resetAccount {
    self.accountGeneration++;
    _activeAccount = nil;
    _authorizationData = nil;
    _lastUsername = @"";
    self.pendingTwoFactorIdentifier = nil;
    [self applyImportedSettings:_baseProfile];
    for (NSHTTPCookie *cookie in [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookies]) {
        NSString *domain = cookie.domain.lowercaseString;
        if ([domain isEqualToString:@"instagram.com"] || [domain hasSuffix:@".instagram.com"]) {
            [[NSHTTPCookieStorage sharedHTTPCookieStorage] deleteCookie:cookie];
        }
    }
}

- (NSString *)localPath:(NSString *)key {
    NSString *uid = self.dsUserId;
    if (!uid.length || [uid rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet].invertedSet].location != NSNotFound) return nil;
    NSString *library = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory,NSUserDomainMask,YES) firstObject];
    return [library stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@.json",key,uid]];
}
- (NSArray *)localIDs:(NSString *)key {
    NSString *path = [self localPath:key];
    NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
    id list = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [list isKindOfClass:[NSArray class]] ? list : @[];
}
- (BOOL)saveLocalIDs:(NSArray *)ids key:(NSString *)key {
    NSString *path = [self localPath:key];
    NSData *data = [NSJSONSerialization dataWithJSONObject:ids options:0 error:nil];
    return path && [data writeToFile:path options:NSDataWritingAtomic|NSDataWritingFileProtectionComplete error:nil];
}
- (void)beginAddingAccount {
    @synchronized (self) { [self resetAccount]; }
}

- (void)clearAuthorization {
    @synchronized (self) {
        if (!_activeAccount) {
            // An unverified import is memory-only. Leave the login screen active.
            [self resetAccount];
            return;
        } else {
            NSDictionary *query = [self queryForAccount:_activeAccount];
            _lastKeychainStatus = SecItemDelete((__bridge CFDictionaryRef)query);
            if (_lastKeychainStatus != errSecSuccess && _lastKeychainStatus != errSecItemNotFound) return;
            for (NSString *key in @[@"IGHiddenReels",@"IGPinnedThreads"]) {
                NSString *path = [self localPath:key];
                if (path) [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
            }
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:IGSelectedAccount];
        }
        [self resetAccount];
        [self restoreSavedSession];
    }
}

- (void)updateMid:(NSString *)mid igWWWClaim:(NSString *)claim igURur:(NSString *)rur {
    @synchronized (self) {
        if ((!mid || [_mid isEqualToString:mid]) &&
            (!claim || [_igWWWClaim isEqualToString:claim]) &&
            (!rur || [_igURur isEqualToString:rur])) return;
        if (mid != nil) _mid = [mid copy];
        if (claim != nil) _igWWWClaim = [claim copy];
        if (rur != nil) _igURur = [rur copy];
        if (_activeAccount) [self writeData:_authorizationData username:_lastUsername migrating:NO];
    }
}

@end
