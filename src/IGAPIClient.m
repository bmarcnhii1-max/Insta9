#import "IGAPIClient.h"
#import "IGTLSClient.h"
#import "IGWarp.h"
#import <UIKit/UIKit.h>
#import "IGProtocol.h"
#import "IGSession.h"
#import "IGTheme.h"
#import "IGFeedCache.h"
#import "igcrypto.h"
#import <CommonCrypto/CommonDigest.h>
#import <CommonCrypto/CommonCrypto.h>

NSString *const IGErrorKindKey = @"IGErrorKind";
NSString *const IGAPIDomain = @"local.insta9.api";

typedef void (^IGRawCompletion)(NSDictionary *json, NSHTTPURLResponse *response, NSError *error);

static NSArray *IGArrayValue(id v) { return [v isKindOfClass:[NSArray class]] ? v : @[]; }
static NSString *IGStringValue(id v) {
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}
static NSString *IGPathSegment(id v) { return [IGProtocol queryEncode:IGStringValue(v)]; }

@interface IGAPIClient ()
- (void)setInstagramCookiesWithAuthData:(NSDictionary *)authData;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSDate *lastRequestAt;
@property (nonatomic, copy) NSString *cachedUsdidHeader;
@property (nonatomic, copy) NSString *cachedUsdidUuid;
@property (nonatomic, strong) NSDate *usdidHeaderExpiresAt;
@property (nonatomic, copy) NSString *caaAac;
@property (nonatomic, copy) NSString *caaWaterfallId;
@property (nonatomic, copy) NSString *caaPigeonSessionId;
@property (nonatomic, copy) NSString *caaAttestParams;
@property (nonatomic, copy) NSString *caaTwoStepContext;
@property (nonatomic, strong) NSDictionary *caaTwoStepSendJSON;
@property (nonatomic, copy) NSString *pendingApprovalUser;
@property (nonatomic, copy) NSString *approvalContext;
@property (nonatomic, strong) NSMutableArray *timelineSeenPosts;
@property (nonatomic, readonly) NSUInteger sessionGeneration;
@end

@implementation IGAPIClient

+ (instancetype)sharedClient {
    static IGAPIClient *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[self alloc] init]; });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("local.insta9.api", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

#pragma mark - helpers

- (NSUInteger)sessionGeneration { return [IGSession sharedSession].accountGeneration; }

- (void)sessionDidChange {
    self.timelineSeenPosts = nil;
    self.connectedReels = NO;
    self.caaTwoStepContext = nil;
    self.caaTwoStepSendJSON = nil;
    self.pendingApprovalUser = nil;
    self.approvalContext = nil;
    self.caaAac = nil;
    self.cachedUsdidHeader = nil;
    [UIApplication sharedApplication].idleTimerDisabled = NO;
}

+ (NSError *)errorWithKind:(NSString *)kind message:(NSString *)message {
    NSString *text = [message length] > 0 ? message : kind;
    return [NSError errorWithDomain:IGAPIDomain code:0
                           userInfo:@{IGErrorKindKey: kind, NSLocalizedDescriptionKey: text}];
}

+ (NSString *)headerValue:(NSDictionary *)headers name:(NSString *)name {
    NSString *want = name.lowercaseString;
    for (NSString *key in headers) {
        if ([key.lowercaseString isEqualToString:want]) {
            id v = headers[key];
            return [v isKindOfClass:[NSString class]] ? v : [v description];
        }
    }
    return nil;
}

- (NSString *)queryStringForParams:(NSDictionary *)params {
    if ([params count] == 0) return @"";
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *key in [params.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        id value = params[key];
        NSString *valueString = [value isKindOfClass:[NSString class]] ? value : [value description];
        [parts addObject:[NSString stringWithFormat:@"%@=%@", [IGProtocol queryEncode:key], [IGProtocol queryEncode:valueString]]];
    }
    return [parts componentsJoinedByString:@"&"];
}

- (NSString *)formBodyForData:(NSDictionary *)data {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *key in [data.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        id value = data[key];
        NSString *valueString = [value isKindOfClass:[NSString class]] ? value : [value description];
        [parts addObject:[NSString stringWithFormat:@"%@=%@", [IGProtocol quotePlus:key], [IGProtocol quotePlus:valueString]]];
    }
    return [parts componentsJoinedByString:@"&"];
}


+ (NSData *)dataFromPEMString:(NSString *)pem {
    NSMutableString *b64 = [NSMutableString string];
    for (NSString *line in [pem componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([trimmed length] > 0 && ![trimmed hasPrefix:@"-----"]) [b64 appendString:trimmed];
    }
    return [IGProtocol dataFromBase64String:b64];
}

- (NSString *)usdidHeader {
    IGSession *session = [IGSession sharedSession];
    if ([session.usdidUuid length] == 0 || [session.usdidPrivateKeyPem length] == 0) return @"";
    NSDate *now = [NSDate date];
    if ([self.cachedUsdidHeader length] > 0 &&
        [self.cachedUsdidUuid isEqualToString:session.usdidUuid] &&
        [self.usdidHeaderExpiresAt timeIntervalSinceDate:now] > 300) {
        return self.cachedUsdidHeader;
    }
    NSData *der = [[self class] dataFromPEMString:session.usdidPrivateKeyPem];
    if ([der length] == 0) return @"";
    long long expires = (long long)([now timeIntervalSince1970] + 3600);
    NSString *signedPart = [NSString stringWithFormat:@"%@.%lld", session.usdidUuid, expires];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(signedPart.UTF8String, (CC_LONG)strlen(signedPart.UTF8String), hash);
    for (int attempt = 0; attempt < 8; attempt++) {
        unsigned char k32[32];
        if (![IGSession randomBytes:k32 length:sizeof(k32)]) return @"";
        unsigned char sig[160];
        size_t sigLen = 0;
        int rc = ig_ecdsa_p256_sign_der(hash, (const unsigned char *)der.bytes, der.length,
                                        k32, sig, sizeof(sig), &sigLen);
        if (rc == 0) {
            NSData *sigData = [NSData dataWithBytes:sig length:sigLen];
            NSString *b64 = [IGProtocol base64EncodedStringForData:sigData];
            b64 = [b64 stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
            b64 = [b64 stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
            b64 = [b64 stringByReplacingOccurrencesOfString:@"=" withString:@""];
            self.cachedUsdidHeader = [NSString stringWithFormat:@"%@.%@", signedPart, b64];
            self.cachedUsdidUuid = session.usdidUuid;
            self.usdidHeaderExpiresAt = [NSDate dateWithTimeIntervalSince1970:expires];
            return self.cachedUsdidHeader;
        }
        if (rc != -2) return @"";
    }
    return @"";
}

- (void)captureResponseSessionHeaders:(NSDictionary *)headers {
    if (![headers isKindOfClass:[NSDictionary class]] || [headers count] == 0) return;
    NSString *mid = [[self class] headerValue:headers name:@"ig-set-x-mid"];
    NSString *claim = [[self class] headerValue:headers name:@"x-ig-set-www-claim"];
    NSString *rur = [[self class] headerValue:headers name:@"ig-set-ig-u-rur"];
    if (mid || claim || rur) {
        [[IGSession sharedSession] updateMid:mid igWWWClaim:claim igURur:rur];
    }
}

- (NSDictionary *)baseHeaders {
    IGSession *session = [IGSession sharedSession];
    NSMutableDictionary *headers = [NSMutableDictionary dictionaryWithDictionary:@{
        @"User-Agent": session.userAgent,
        @"X-IG-App-ID": session.appId,
        @"X-IG-Device-ID": session.uuid,
        @"X-IG-Family-Device-ID": session.phoneId,
        @"X-IG-Android-ID": session.androidDeviceId,
        @"X-IG-Timezone-Offset": [session timezoneOffsetString],
        @"X-IG-Connection-Type": @"WIFI",
        @"X-IG-Capabilities": @"3brTv10=",
        @"X-Bloks-Version-Id": session.bloksVersionId,
        @"X-IG-App-Startup-Country": @"US",
        @"Accept-Language": @"en-US,en;q=0.9",
    }];
    NSString *locale = [session.locale length] > 0 ? session.locale : @"en_US";
    headers[@"X-IG-App-Locale"] = locale;
    headers[@"X-IG-Device-Locale"] = locale;
    headers[@"X-IG-Mapped-Locale"] = locale;
    headers[@"X-Pigeon-Session-Id"] = session.pigeonSessionId;
    headers[@"X-Pigeon-Rawclienttime"] = [NSString stringWithFormat:@"%.3f", [[NSDate date] timeIntervalSince1970]];
    headers[@"X-IG-Bandwidth-Speed-KBPS"] = @"-1.000";
    headers[@"X-IG-Bandwidth-TotalBytes-B"] = @"0";
    headers[@"X-IG-Bandwidth-TotalTime-MS"] = @"0";
    headers[@"X-Bloks-Is-Layout-RTL"] = @"false";
    headers[@"X-Bloks-Is-Panorama-Enabled"] = @"true";
    headers[@"Priority"] = @"u=3";
    headers[@"X-FB-HTTP-Engine"] = @"Tigon/MNS/TCP";
    headers[@"X-Tigon-Is-Retry"] = @"False";
    headers[@"X-Zero-Balance"] = @"INIT";
    headers[@"X-Zero-Eh"] = @"";
    headers[@"X-Zero-State"] = @"unknown";
    headers[@"Zero-HTTP-Network-Interface"] = @"wifi";
    headers[@"X-FB-Client-IP"] = @"True";
    headers[@"X-FB-Server-Cluster"] = @"True";
    headers[@"IG-INTENDED-USER-ID"] = [session.dsUserId length] > 0 ? session.dsUserId : @"0";
    if ([session.dsUserId length] > 0) headers[@"IG-U-DS-USER-ID"] = session.dsUserId;
    if ([session.mid length] > 0) headers[@"X-MID"] = session.mid;
    if ([session.igURur length] > 0) headers[@"IG-U-RUR"] = session.igURur;
    if ([session.igWWWClaim length] > 0) headers[@"X-IG-WWW-Claim"] = session.igWWWClaim;
    NSString *usdid = [self usdidHeader];
    if ([usdid length] > 0) headers[@"X-Meta-Usdid"] = usdid;
    NSString *authorization = [session authorizationHeader];
    if ([authorization length] > 0) headers[@"Authorization"] = authorization;
    return headers;
}

#pragma mark - core request

- (void)performMethod:(NSString *)method
             endpoint:(NSString *)endpoint
               params:(NSDictionary *)params
                 data:(NSDictionary *)data
               signed:(BOOL)isSigned
      extraHeaders:(NSDictionary *)extraHeaders
        completion:(IGRawCompletion)completion {
    [self performMethod:method endpoint:endpoint params:params data:data signed:isSigned
           extraHeaders:extraHeaders bodyOverride:nil host:nil completion:completion];
}

- (void)performMethod:(NSString *)method
             endpoint:(NSString *)endpoint
               params:(NSDictionary *)params
                 data:(NSDictionary *)data
               signed:(BOOL)isSigned
      extraHeaders:(NSDictionary *)extraHeaders
        bodyOverride:(NSString *)bodyOverride
        completion:(IGRawCompletion)completion {
    [self performMethod:method endpoint:endpoint params:params data:data signed:isSigned
           extraHeaders:extraHeaders bodyOverride:bodyOverride bodyData:nil host:nil useTLS:NO completion:completion];
}

- (void)performMethod:(NSString *)method
             endpoint:(NSString *)endpoint
               params:(NSDictionary *)params
                 data:(NSDictionary *)data
               signed:(BOOL)isSigned
      extraHeaders:(NSDictionary *)extraHeaders
        bodyOverride:(NSString *)bodyOverride
        host:(NSString *)host
        completion:(IGRawCompletion)completion {
    [self performMethod:method endpoint:endpoint params:params data:data signed:isSigned
           extraHeaders:extraHeaders bodyOverride:bodyOverride bodyData:nil host:host useTLS:NO completion:completion];
}

- (void)performMethod:(NSString *)method
             endpoint:(NSString *)endpoint
               params:(NSDictionary *)params
                 data:(NSDictionary *)data
               signed:(BOOL)isSigned
      extraHeaders:(NSDictionary *)extraHeaders
        bodyOverride:(NSString *)bodyOverride
        bodyData:(NSData *)bodyData
        host:(NSString *)host
        useTLS:(BOOL)useTLS
        completion:(IGRawCompletion)completion {
    NSUInteger generation = self.sessionGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.queue, ^{
        typeof(self) selfStrong = weakSelf;
        if (!selfStrong) return;
        NSDate *last = selfStrong.lastRequestAt;
        NSTimeInterval elapsed = last ? [[NSDate date] timeIntervalSinceDate:last] : 1.0;
        NSTimeInterval delay = MAX(0.0, 1.0 - elapsed);
        dispatch_block_t execute = ^{
            if (generation != selfStrong.sessionGeneration) return;
            [selfStrong executeMethod:method endpoint:endpoint params:params data:data
                              signed:isSigned extraHeaders:extraHeaders bodyOverride:bodyOverride bodyData:bodyData host:host useTLS:useTLS generation:generation attempt:0 completion:completion];
        };
        if (delay > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                           selfStrong.queue, execute);
        } else {
            execute();
        }
    });
}

- (void)executeMethod:(NSString *)method
             endpoint:(NSString *)endpoint
               params:(NSDictionary *)params
                 data:(NSDictionary *)data
               signed:(BOOL)isSigned
      extraHeaders:(NSDictionary *)extraHeaders
        bodyOverride:(NSString *)bodyOverride
        bodyData:(NSData *)bodyDataOverride
        host:(NSString *)host
        useTLS:(BOOL)useTLS
        generation:(NSUInteger)generation
        attempt:(NSInteger)attempt
        completion:(IGRawCompletion)completion {
    if (generation != self.sessionGeneration) return;
    self.lastRequestAt = [NSDate date];
    NSString *query = [self queryStringForParams:params];
    NSString *basePath = [endpoint hasPrefix:@"/"] ? endpoint : [NSString stringWithFormat:@"/api/v1/%@", endpoint];
    NSString *urlString = [NSString stringWithFormat:@"https://%@%@%@", host.length ? host : @"i.instagram.com", basePath, query.length ? [@"?" stringByAppendingString:query] : @""];
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        completion(@{}, nil, [[self class] errorWithKind:@"api_error" message:@"Некорректный адрес запроса"]);
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    request.HTTPMethod = method;
    NSMutableDictionary *headers = [[self baseHeaders] mutableCopy];
    for (NSString *key in extraHeaders ?: @{}) {
        id value = extraHeaders[key];
        if (value == [NSNull null]) [headers removeObjectForKey:key];
        else headers[key] = value;
    }
    for (NSString *key in headers) [request setValue:headers[key] forHTTPHeaderField:key];
    // Authenticated requests must not let a late Set-Cookie replace another account's cookies.
    if ([IGSession sharedSession].isLoggedIn && [url.host hasSuffix:@".instagram.com"]) {
        request.HTTPShouldHandleCookies = NO;
        NSArray *cookies = [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:url];
        if (cookies.count && ![request valueForHTTPHeaderField:@"Cookie"]) {
            NSString *cookie = [NSHTTPCookie requestHeaderFieldsWithCookies:cookies][@"Cookie"];
            if (cookie.length) [request setValue:cookie forHTTPHeaderField:@"Cookie"];
        }
    }
    if (generation != self.sessionGeneration) return;

    NSData *httpBody = nil;
    BOOL isFormContent = NO;
    if ([method isEqualToString:@"POST"] && (data || bodyOverride || bodyDataOverride)) {
        if (bodyDataOverride) {
            httpBody = bodyDataOverride;
        } else {
            NSString *body = bodyOverride;
            if (!body && isSigned) {
                NSData *jsonData = [NSJSONSerialization dataWithJSONObject:data options:0 error:nil];
                NSString *json = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
                body = [IGProtocol signedBodyForJSON:json ?: @"{}"];
            } else if (!body) {
                body = [self formBodyForData:data];
            }
            httpBody = [body dataUsingEncoding:NSUTF8StringEncoding];
            isFormContent = YES;
        }
    }
    if (useTLS || IGWarpEnabled()) {
        NSMutableDictionary *tlsHeaders = [headers mutableCopy];
        if (isFormContent) tlsHeaders[@"Content-Type"] = @"application/x-www-form-urlencoded; charset=UTF-8";
        [IGTLSClient sendWithMethod:method URLString:urlString headers:tlsHeaders body:httpBody
                         completion:^(NSInteger tlsStatus, NSDictionary *tlsRespHeaders, NSData *tlsData, NSError *tlsError) {
            if (generation != self.sessionGeneration) return;
            [self captureResponseSessionHeaders:tlsRespHeaders];
            if (tlsError) {
                if (attempt == 0 && [method isEqualToString:@"GET"]) {
                    __weak typeof(self) weakSelf = self;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [weakSelf executeMethod:method endpoint:endpoint params:params data:data signed:isSigned extraHeaders:extraHeaders bodyOverride:bodyOverride bodyData:bodyDataOverride host:host useTLS:useTLS generation:generation attempt:1 completion:completion];
                    });
                    return;
                }
                completion(@{}, nil, [[self class] errorWithKind:@"network" message:tlsError.localizedDescription]);
                return;
            }
            NSHTTPURLResponse *http = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:tlsStatus HTTPVersion:@"HTTP/1.1" headerFields:tlsRespHeaders ?: @{}];
            NSDictionary *json = @{};
            if ([tlsData length] > 0) {
                id parsed = [NSJSONSerialization JSONObjectWithData:tlsData options:0 error:nil];
                if ([parsed isKindOfClass:[NSDictionary class]]) json = parsed;
            }
            BOOL failed = tlsStatus < 200 || tlsStatus >= 300 ||
                          ([json[@"status"] isKindOfClass:[NSString class]] && [json[@"status"] isEqualToString:@"fail"]);
            if (failed) {
                NSString *kind = [IGProtocol classifyErrorJSON:json httpStatus:tlsStatus];
                NSString *message = nil;
                if ([json[@"message"] isKindOfClass:[NSString class]]) message = json[@"message"];
                if (attempt == 0 && [method isEqualToString:@"GET"] && tlsStatus >= 500) {
                    __weak typeof(self) weakSelf = self;
                    NSTimeInterval retryDelay = 2;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(retryDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [weakSelf executeMethod:method endpoint:endpoint params:params data:data signed:isSigned extraHeaders:extraHeaders bodyOverride:bodyOverride bodyData:bodyDataOverride host:host useTLS:useTLS generation:generation attempt:1 completion:completion];
                    });
                    return;
                }
                completion(json, http, [[self class] errorWithKind:kind message:message]);
            } else {
                completion(json, http, nil);
            }
        }];
        return;
    }
    if (httpBody) request.HTTPBody = httpBody;
    if (isFormContent) [request setValue:@"application/x-www-form-urlencoded; charset=utf-8" forHTTPHeaderField:@"Content-Type"];

    // NSURLConnection (not NSURLSession) so the same code runs on iOS 6..9.
    [NSURLConnection sendAsynchronousRequest:request queue:[NSOperationQueue mainQueue]
        completionHandler:^(NSURLResponse *response, NSData *responseData, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != self.sessionGeneration) return;
                [self captureResponseSessionHeaders:([response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response allHeaderFields] : nil)];
                if (error) {
                    if (attempt == 0 && [method isEqualToString:@"GET"]) {
                        __weak typeof(self) weakSelf = self;
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            [weakSelf executeMethod:method endpoint:endpoint params:params data:data signed:isSigned extraHeaders:extraHeaders bodyOverride:bodyOverride bodyData:bodyDataOverride host:host useTLS:useTLS generation:generation attempt:1 completion:completion];
                        });
                        return;
                    }
                    completion(@{}, (NSHTTPURLResponse *)response,
                               [[self class] errorWithKind:@"network" message:error.localizedFailureReason ?: error.localizedDescription]);
                    return;
                }
                NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
                NSDictionary *json = @{};
                if (responseData.length > 0) {
                    id parsed = [NSJSONSerialization JSONObjectWithData:responseData options:0 error:nil];
                    if ([parsed isKindOfClass:[NSDictionary class]]) json = parsed;
                }
                BOOL failed = http.statusCode < 200 || http.statusCode >= 300 ||
                              ([json[@"status"] isKindOfClass:[NSString class]] && [json[@"status"] isEqualToString:@"fail"]);
                if (failed) {
                    NSString *kind = [IGProtocol classifyErrorJSON:json httpStatus:http.statusCode];
                    NSString *message = nil;
                    if ([json[@"message"] isKindOfClass:[NSString class]]) message = json[@"message"];
                    if (attempt == 0 && [method isEqualToString:@"GET"] && http.statusCode >= 500) {
                        __weak typeof(self) weakSelf = self;
                        NSTimeInterval retryDelay = 2;
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(retryDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            [weakSelf executeMethod:method endpoint:endpoint params:params data:data signed:isSigned extraHeaders:extraHeaders bodyOverride:bodyOverride bodyData:bodyDataOverride host:host useTLS:useTLS generation:generation attempt:1 completion:completion];
                        });
                        return;
                    }
                    completion(json, http, [[self class] errorWithKind:kind message:message]);
                } else {
                    completion(json, http, nil);
                }
            });
        }];
}

#pragma mark - login

- (void)fetchPasswordEncryptionKeyWithCompletion:(void (^)(unsigned int keyId, NSData *publicKeyDER, NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSDictionary *data = @{@"id": session.uuid, @"server_config_retrieval": @"1"};
    [self performMethod:@"POST" endpoint:@"launcher/sync/" params:nil data:data signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(0, nil, error); return; }
        NSDictionary *headers = response.allHeaderFields ?: @{};
        NSString *keyIdString = [[self class] headerValue:headers name:@"ig-set-password-encryption-key-id"];
        NSString *pubKeyString = [[self class] headerValue:headers name:@"ig-set-password-encryption-pub-key"];
        NSData *der = [IGProtocol dataFromBase64String:pubKeyString ?: @""];
        // The server sends base64(PEM(SPKI)): unwrap the armor to DER.
        NSString *pemText = [[NSString alloc] initWithData:der encoding:NSUTF8StringEncoding];
        if ([pemText hasPrefix:@"-----BEGIN"]) {
            NSMutableString *b64 = [NSMutableString string];
            for (NSString *line in [pemText componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
                NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if ([trimmed length] > 0 && ![trimmed hasPrefix:@"-----"]) [b64 appendString:trimmed];
            }
            NSData *unwrapped = [IGProtocol dataFromBase64String:b64];
            if (unwrapped.length > 0) der = unwrapped;
        }
        if (([keyIdString intValue] == 0 && [keyIdString length] == 0) || der.length == 0) {
            completion(0, nil, [[self class] errorWithKind:@"api_error" message:@"Сервер не отдал ключ шифрования пароля"]);
            return;
        }
        completion((unsigned int)[keyIdString intValue], der, nil);
    }];
}


- (void)finishLoginWithResponse:(NSHTTPURLResponse *)response
                       username:(NSString *)username
                     completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSDictionary *headers = response.allHeaderFields ?: @{};
    NSString *authHeader = [[self class] headerValue:headers name:@"ig-set-authorization"];
    NSDictionary *authData = [IGProtocol parseAuthorizationHeader:authHeader];
    if ([authData count] == 0) {
        NSMutableDictionary *fromCookies = [NSMutableDictionary dictionary];
        NSURL *base = [NSURL URLWithString:@"https://i.instagram.com/"];
        for (NSHTTPCookie *cookie in [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:base]) {
            if ([cookie.name isEqualToString:@"ds_user_id"] || [cookie.name isEqualToString:@"sessionid"]) {
                fromCookies[cookie.name] = cookie.value;
            }
        }
        authData = fromCookies;
    }
    if ([authData count] == 0) {
        completion([[self class] errorWithKind:@"login_required" message:@"Сервер не вернул сессию входа"]);
        return;
    }
    if (![session saveAuthorizationData:authData username:username]) {
        completion([[self class] errorWithKind:@"api_error"
                                       message:[NSString stringWithFormat:@"Сессия не сохранилась в Keychain (код %ld)", (long)session.lastKeychainStatus]]);
        return;
    }
    session.pendingTwoFactorIdentifier = nil;
    completion(nil);
}

- (void)twoFactorLoginWithCode:(NSString *)code
                      username:(NSString *)username
                    completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSString *csrf = @"";
    NSURL *base = [NSURL URLWithString:@"https://i.instagram.com/"];
    for (NSHTTPCookie *cookie in [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:base]) {
        if ([cookie.name isEqualToString:@"csrftoken"]) csrf = cookie.value;
    }
    // Field layout mirrors instagrapi's two_factor_login call.
    NSDictionary *data = @{
        @"verification_code": code ?: @"",
        @"phone_id": session.phoneId,
        @"_csrftoken": csrf,
        @"two_factor_identifier": session.pendingTwoFactorIdentifier ?: @"",
        @"username": username ?: @"",
        @"trust_this_device": @"0",
        @"guid": session.uuid,
        @"device_id": session.androidDeviceId,
        @"waterfall_id": [[NSUUID UUID] UUIDString].lowercaseString,
        @"verification_method": @"3",
    };
    [self performMethod:@"POST" endpoint:@"accounts/two_factor_login/" params:nil data:data signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(error); return; }
        [self finishLoginWithResponse:response username:username completion:completion];
    }];
}


#pragma mark - CAA (Bloks) login

+ (NSString *)b64urlStringForData:(NSData *)data {
    NSString *b64 = [IGProtocol base64EncodedStringForData:data];
    b64 = [b64 stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
    b64 = [b64 stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [b64 stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

+ (NSString *)jsonStringForObject:(id)obj {
    NSData *data = [NSJSONSerialization dataWithJSONObject:obj options:0 error:nil];
    NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return s ?: @"{}";
}

- (NSDictionary *)bloksPayloadForParams:(NSDictionary *)params {
    IGSession *session = [IGSession sharedSession];
    return @{
        @"params": [[self class] jsonStringForObject:params],
        @"_uuid": session.uuid,
        @"bk_client_context": [[self class] jsonStringForObject:@{@"bloks_version": session.bloksVersionId, @"styles_id": @"instagram"}],
        @"bloks_versioning_id": session.bloksVersionId,
    };
}


- (NSDictionary *)caaPreLoginHeaders {
    NSString *pigeon = self.caaPigeonSessionId.length > 0 ? self.caaPigeonSessionId : [NSString stringWithFormat:@"UFS-%@-1", [[NSUUID UUID] UUIDString].lowercaseString];
    return @{
        @"X-IG-WWW-Claim": @"0",
        @"X-MID": [NSNull null],
        @"X-Pigeon-Session-Id": pigeon,
        @"X-IG-Nav-Chain": @"9MV:self_profile:2,ProfileMediaTabFragment:self_profile:3,9Xf:self_following:4",
    };
}

- (NSDictionary *)caaHeadersByMerging:(NSDictionary *)extra {
    NSMutableDictionary *headers = [[self caaPreLoginHeaders] mutableCopy];
    [headers addEntriesFromDictionary:extra ?: @{}];
    return headers;
}

- (void)bloksAsyncAction:(NSString *)action
                  params:(NSDictionary *)params
            extraHeaders:(NSDictionary *)extraHeaders
              completion:(IGRawCompletion)completion {
    [self bloksAsyncAction:action params:params extraHeaders:extraHeaders host:@"i.instagram.com" completion:completion];
}

- (void)bloksAsyncAction:(NSString *)action
                  params:(NSDictionary *)params
            extraHeaders:(NSDictionary *)extraHeaders
                              host:(NSString *)host
                        completion:(IGRawCompletion)completion {
    NSMutableDictionary *headers = [@{@"X-FB-Friendly-Name": [NSString stringWithFormat:@"IgApi: bloks/async_action/%@/", action]} mutableCopy];
    [headers addEntriesFromDictionary:[self caaPreLoginHeaders]];
    [headers addEntriesFromDictionary:extraHeaders ?: @{}];
    NSString *endpoint = [NSString stringWithFormat:@"bloks/async_action/%@/", action];
    [self performMethod:@"POST" endpoint:endpoint params:nil data:[self bloksPayloadForParams:params]
                 signed:NO extraHeaders:headers bodyOverride:nil bodyData:nil host:host useTLS:YES completion:completion];
}

+ (NSDictionary *)caaDeviceNetworkInfo {
    return @{
        @"active_subscriptions_info": [NSNull null],
        @"default_subscription_info": @{
            @"network_type": [NSNull null],
            @"is_data_roaming": @1,
            @"is_esim": [NSNull null],
            @"is_gsm_roaming": @0,
            @"is_sim_sms_capable": [NSNull null],
            @"is_mobile_data_enabled": @1,
            @"sim_carrier_id": @1,
            @"sim_carrier_id_name": [NSNull null],
            @"sim_state": @5,
            @"sim_operator": @"310260",
            @"sim_operator_name": @"T-Mobile",
            @"signal_strength": [NSNull null],
            @"group_id_level_1": [NSNull null],
            @"network_operator": @"310260",
        },
        @"is_airplane_mode": @0,
        @"is_active_network_cellular": @0,
        @"is_device_sms_capable": @1,
        @"sim_count": @1,
        @"is_wifi": @1,
    };
}

- (NSString *)firstJSONStringIn:(NSString *)value {
    // raw-decode semantics (like instagrapi _extract_first_json_string):
    // parse only the first quoted token, ignore trailing characters.
    NSUInteger i = 0;
    while (i < [value length]) {
        NSRange found = [value rangeOfString:@"\"" options:0 range:NSMakeRange(i, [value length] - i)];
        if (found.location == NSNotFound) return @"";
        NSUInteger tokenStart = found.location;
        NSUInteger j = tokenStart + 1;
        BOOL closed = NO;
        while (j < [value length]) {
            unichar c = [value characterAtIndex:j];
            if (c == '\\') { j += 2; continue; }
            if (c == '"') { closed = YES; break; }
            j++;
        }
        if (!closed) return @"";
        NSString *token = [value substringWithRange:NSMakeRange(tokenStart, j - tokenStart + 1)];
        NSData *data = [token dataUsingEncoding:NSUTF8StringEncoding];
        id obj = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingAllowFragments error:nil];
        if ([obj isKindOfClass:[NSString class]]) return obj;
        i = j + 1;
    }
    return @"";
}

- (NSString *)searchAACIn:(id)root depth:(NSInteger)depth {
    if (depth > 8 || root == nil || root == [NSNull null]) return @"";
    if ([root isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = root;
        if ([dict[@"key"] isEqualToString:@"CAA_ACCOUNT_ACCESS_CONTEXT:aac"]) {
            id initial = dict[@"initial"];
            if ([initial isKindOfClass:[NSString class]] && [(NSString *)initial length] > 0) return initial;
            id lispy = dict[@"initial_lispy"];
            if ([lispy isKindOfClass:[NSString class]]) {
                NSString *v = [self firstJSONStringIn:lispy];
                if ([v length] > 0) return v;
            }
        }
        for (id child in [dict allValues]) {
            NSString *found = [self searchAACIn:child depth:depth + 1];
            if ([found length] > 0) return found;
        }
    } else if ([root isKindOfClass:[NSArray class]]) {
        for (id child in (NSArray *)root) {
            NSString *found = [self searchAACIn:child depth:depth + 1];
            if ([found length] > 0) return found;
        }
    }
    return @"";
}

- (NSString *)findStringForKey:(NSString *)key inObject:(id)root depth:(NSInteger)depth {
    if (depth > 8 || root == nil || root == [NSNull null]) return @"";
    if ([root isKindOfClass:[NSDictionary class]]) {
        id v = [(NSDictionary *)root objectForKey:key];
        if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return v;
        for (id child in [(NSDictionary *)root allValues]) {
            NSString *found = [self findStringForKey:key inObject:child depth:depth + 1];
            if ([found length] > 0) return found;
        }
    } else if ([root isKindOfClass:[NSArray class]]) {
        for (id child in (NSArray *)root) {
            NSString *found = [self findStringForKey:key inObject:child depth:depth + 1];
            if ([found length] > 0) return found;
        }
    }
    return @"";
}

- (void)usdidRegisterIfNeededWithCompletion:(void (^)(BOOL ok))completion {
    IGSession *session = [IGSession sharedSession];
    if (session.usdidRegistered && [session.usdidUuid length] > 0 && [session.usdidPrivateKeyPem length] > 0) {
        completion(YES);
        return;
    }
    if ([session.usdidUuid length] == 0 || [session.usdidPrivateKeyPem length] == 0) {
        unsigned char dbytes[32];
        unsigned char pub[64];
        BOOL generated = NO;
        for (int attempt = 0; attempt < 8 && !generated; attempt++) {
            if (![IGSession randomBytes:dbytes length:sizeof(dbytes)]) break;
            if (ig_ec_derive_public(dbytes, pub) == 0) generated = YES;
        }
        if (!generated) { completion(NO); return; }
        unsigned char sec1[256];
        size_t sec1Len = 0;
        if (ig_ec_encode_sec1(dbytes, pub, sec1, sizeof(sec1), &sec1Len) != 0) { completion(NO); return; }
        NSData *sec1Data = [NSData dataWithBytes:sec1 length:sec1Len];
        NSString *pem = [NSString stringWithFormat:@"-----BEGIN EC PRIVATE KEY-----\n%@\n-----END EC PRIVATE KEY-----\n",
                         [IGProtocol base64EncodedStringForData:sec1Data]];
        NSString *uuid = [[NSUUID UUID] UUIDString].lowercaseString;
        [session storeUsdidUuid:uuid privateKeyPem:pem registered:NO];
    }

    NSData *der = [[self class] dataFromPEMString:session.usdidPrivateKeyPem];
    if ([der length] < 65) { completion(NO); return; }
    const unsigned char *derBytes = der.bytes;
    if (derBytes[der.length - 65] != 0x04) { completion(NO); return; }
    NSMutableData *spki = [NSMutableData data];
    unsigned char spkiPrefix[] = {0x30,0x59,0x30,0x13,0x06,0x07,0x2a,0x86,0x48,0xce,0x3d,0x02,0x01,0x06,0x08,0x2a,0x86,0x48,0xce,0x3d,0x03,0x01,0x07,0x03,0x42,0x00,0x04};
    [spki appendBytes:spkiPrefix length:sizeof(spkiPrefix)];
    [spki appendBytes:derBytes + der.length - 64 length:64];

    NSString *spkiB64 = [IGProtocol base64EncodedStringForData:spki];
    unsigned char kidHash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(spkiB64.UTF8String, (CC_LONG)strlen(spkiB64.UTF8String), kidHash);
    NSString *kid = [[self class] b64urlStringForData:[NSData dataWithBytes:kidHash length:sizeof(kidHash)]];

    long long nowT = (long long)[[NSDate date] timeIntervalSince1970];
    NSDictionary *payloadObj = @{
        @"sub": session.usdidUuid,
        @"iat": @(nowT),
        @"aud": session.appId,
        @"exp": @(nowT + 3600),
        @"pub": spkiB64,
        @"alg": @"ES256",
    };
    NSDictionary *protectedObj = @{
        @"typ": @"JWT",
        @"alg": @"ES256",
        @"kid": kid,
        @"aid": session.appId,
        @"ver": @"1",
    };
    NSString *payloadJson = [[self class] jsonStringForObject:payloadObj];
    NSString *payloadB64 = [[self class] b64urlStringForData:[payloadJson dataUsingEncoding:NSUTF8StringEncoding]];
    NSString *protectedJson = [[self class] jsonStringForObject:protectedObj];
    NSString *protectedB64 = [[self class] b64urlStringForData:[protectedJson dataUsingEncoding:NSUTF8StringEncoding]];
    NSString *signingInput = [NSString stringWithFormat:@"%@.%@", protectedB64, payloadB64];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(signingInput.UTF8String, (CC_LONG)strlen(signingInput.UTF8String), hash);
    NSString *sigB64 = nil;
    for (int attempt = 0; attempt < 8 && !sigB64; attempt++) {
        unsigned char k32[32];
        if (![IGSession randomBytes:k32 length:sizeof(k32)]) break;
        unsigned char sig[160];
        size_t sigLen = 0;
        int rc = ig_ecdsa_p256_sign_der(hash, derBytes, der.length, k32, sig, sizeof(sig), &sigLen);
        if (rc == 0) {
            sigB64 = [[self class] b64urlStringForData:[NSData dataWithBytes:sig length:sigLen]];
        } else if (rc != -2) {
            break;
        }
    }
    if (!sigB64) { completion(NO); return; }

    NSDictionary *tokenObj = @{
        @"payload": payloadB64,
        @"signatures": @[@{@"protected": protectedB64, @"signature": sigB64}],
    };
    NSString *tokenJson = [[self class] jsonStringForObject:tokenObj];
    NSString *usdidToken = [[self class] b64urlStringForData:[tokenJson dataUsingEncoding:NSUTF8StringEncoding]];
    NSDictionary *variables = @{
        @"input": @{
            @"usdid_token": @{@"sensitive_string_value": usdidToken},
            @"fdid": @{@"sensitive_string_value": session.phoneId},
        },
    };
    NSDictionary *form = @{
        @"method": @"post",
        @"pretty": @"false",
        @"format": @"json",
        @"server_timestamps": @"true",
        @"locale": @"user",
        @"fb_api_req_friendly_name": @"IGUSDIDRegistrationMutation",
        @"enable_canonical_naming": @"true",
        @"enable_canonical_variable_overrides": @"true",
        @"enable_canonical_naming_ambiguous_type_prefixing": @"true",
        @"variables": [[self class] jsonStringForObject:variables],
        @"purpose": @"fetch",
        @"client_doc_id": @"124930351917786857261002920888",
    };
    NSDictionary *headers = @{
        @"X-FB-Friendly-Name": @"IGUSDIDRegistrationMutation",
        @"X-Graphql-Client-Library": @"pando",
        @"X-Root-Field-Name": @"usdid_registration",
        @"X-Client-Doc-Id": @"124930351917786857261002920888",
    };
    [self performMethod:@"POST" endpoint:@"/graphql_www" params:nil data:form signed:NO
           extraHeaders:[self caaHeadersByMerging:headers] bodyOverride:nil bodyData:nil host:@"b.i.instagram.com" useTLS:YES
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        BOOL ok = NO;
        NSDictionary *dataDict = [json[@"data"] isKindOfClass:[NSDictionary class]] ? json[@"data"] : @{};
        for (NSString *key in dataDict) {
            if ([key rangeOfString:@"usdid_registration"].location != NSNotFound &&
                [dataDict[key] isKindOfClass:[NSDictionary class]] &&
                [dataDict[key][@"success"] boolValue]) {
                ok = YES;
            }
        }
        if (ok) [session storeUsdidUuid:session.usdidUuid privateKeyPem:session.usdidPrivateKeyPem registered:YES];
        completion(ok);
    }];
}

- (NSDictionary *)parseCookieString:(NSString *)cookieString {
    NSMutableDictionary *cookies = [NSMutableDictionary dictionary];
    for (NSString *part in [cookieString componentsSeparatedByString:@";"]) {
        NSString *trimmed = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([trimmed hasPrefix:@"Set-Cookie:"]) trimmed = [trimmed substringFromIndex:11];
        NSRange eq = [trimmed rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *name = [[trimmed substringToIndex:eq.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *value = [[trimmed substringFromIndex:eq.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *lower = name.lowercaseString;
        if ([lower isEqualToString:@"path"] || [lower isEqualToString:@"domain"] || [lower isEqualToString:@"expires"] ||
            [lower isEqualToString:@"max-age"] || [lower isEqualToString:@"secure"] || [lower isEqualToString:@"httponly"] ||
            [lower isEqualToString:@"samesite"]) continue;
        if ([name length] > 0 && cookies[name] == nil) cookies[name] = value;
    }
    return cookies;
}

- (NSDictionary *)extractEmbeddedLoginResponse:(NSDictionary *)json {
    id layout = [json[@"layout"] isKindOfClass:[NSDictionary class]] ? json[@"layout"] : nil;
    id payload = [layout[@"bloks_payload"] isKindOfClass:[NSDictionary class]] ? layout[@"bloks_payload"] : nil;
    id action = [payload[@"action"] isKindOfClass:[NSString class]] ? payload[@"action"] : nil;
    if (![action isKindOfClass:[NSString class]]) return nil;
    NSString *actionString = action;
    NSUInteger i = 0;
    while (i < [actionString length]) {
        NSRange found = [actionString rangeOfString:@"\"" options:0 range:NSMakeRange(i, [actionString length] - i)];
        if (found.location == NSNotFound) break;
        NSUInteger tokenStart = found.location;
        NSUInteger j = tokenStart + 1;
        BOOL closed = NO;
        while (j < [actionString length]) {
            unichar c = [actionString characterAtIndex:j];
            if (c == '\\') { j += 2; continue; }
            if (c == '"') { closed = YES; break; }
            j++;
        }
        if (!closed) break;
        NSString *token = [actionString substringWithRange:NSMakeRange(tokenStart, j - tokenStart + 1)];
        i = j + 1;
        id obj = [NSJSONSerialization JSONObjectWithData:[token dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingAllowFragments error:nil];
        if (![obj isKindOfClass:[NSString class]] || [(NSString *)obj rangeOfString:@"login_response"].location == NSNotFound) continue;
        id rawObj = [NSJSONSerialization JSONObjectWithData:[(NSString *)obj dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if (![rawObj isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *raw = rawObj;
        id headersObj = [NSJSONSerialization JSONObjectWithData:[(raw[@"headers"] ?: @"{}") dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        NSDictionary *headers = [headersObj isKindOfClass:[NSDictionary class]] ? headersObj : @{};
        NSDictionary *cookies = [self parseCookieString:raw[@"cookies"] ?: @""];
        return @{@"headers": headers, @"cookies": cookies};
    }
    return nil;
}

- (NSDictionary *)authDataFromLoginJSON:(NSDictionary *)json response:(NSHTTPURLResponse *)response {
    NSMutableDictionary *auth = [NSMutableDictionary dictionary];
    NSDictionary *headers = response.allHeaderFields ?: @{};
    NSString *authHeader = [[self class] headerValue:headers name:@"ig-set-authorization"];
    if ([authHeader length] > 0) {
        [auth addEntriesFromDictionary:[IGProtocol parseAuthorizationHeader:authHeader]];
    }
    NSDictionary *embedded = [self extractEmbeddedLoginResponse:json];
    if (embedded) {
        NSDictionary *eHeaders = embedded[@"headers"] ?: @{};
        NSString *eAuth = eHeaders[@"IG-Set-Authorization"] ?: eHeaders[@"ig-set-authorization"];
        if ([eAuth length] > 0) [auth addEntriesFromDictionary:[IGProtocol parseAuthorizationHeader:eAuth]];
        NSDictionary *eCookies = embedded[@"cookies"] ?: @{};
        for (NSString *name in eCookies) {
            if ([[eCookies[name] description] length] > 0) auth[name] = eCookies[name];
        }
    }
    NSURL *base = [NSURL URLWithString:@"https://i.instagram.com/"];
    for (NSHTTPCookie *cookie in [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:base]) {
        if (([cookie.name isEqualToString:@"sessionid"] || [cookie.name isEqualToString:@"ds_user_id"] ||
             [cookie.name isEqualToString:@"csrftoken"]) && auth[cookie.name] == nil) {
            auth[cookie.name] = cookie.value;
        }
    }
    return auth;
}

- (void)collectStringsFromJSON:(id)obj into:(NSMutableArray *)out {
    if ([obj isKindOfClass:[NSString class]]) {
        [out addObject:obj];
    } else if ([obj isKindOfClass:[NSDictionary class]]) {
        for (id v in [(NSDictionary *)obj allValues]) [self collectStringsFromJSON:v into:out];
    } else if ([obj isKindOfClass:[NSArray class]]) {
        for (id v in (NSArray *)obj) [self collectStringsFromJSON:v into:out];
    }
}

- (NSString *)parenthesizedExpressionIn:(NSString *)text startingAt:(NSUInteger)start {
    if (start >= [text length] || [text characterAtIndex:start] != '(') return @"";
    NSUInteger depth = 0;
    BOOL inQuote = NO;
    for (NSUInteger i = start; i < [text length]; i++) {
        unichar c = [text characterAtIndex:i];
        if (inQuote) {
            if (c == '\\') { i++; continue; }
            if (c == '"') inQuote = NO;
            continue;
        }
        if (c == '"') inQuote = YES;
        else if (c == '(') depth++;
        else if (c == ')') {
            depth--;
            if (depth == 0) return [text substringWithRange:NSMakeRange(start, i - start + 1)];
        }
    }
    return @"";
}

- (NSArray *)expressionItems:(NSString *)expr {
    NSMutableArray *items = [NSMutableArray array];
    if ([expr length] < 2) return items;
    NSUInteger i = 1;
    NSUInteger end = [expr length] - 1;
    while (i < end) {
        unichar c = [expr characterAtIndex:i];
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') { i++; continue; }
        if (c == '"') {
            NSUInteger j = i + 1;
            while (j < end) {
                unichar d = [expr characterAtIndex:j];
                if (d == '\\') { j += 2; continue; }
                if (d == '"') break;
                j++;
            }
            if (j >= end) break;
            [items addObject:[expr substringWithRange:NSMakeRange(i, j - i + 1)]];
            i = j + 1;
        } else if (c == '(') {
            NSString *sub = [self parenthesizedExpressionIn:expr startingAt:i];
            if ([sub length] == 0) break;
            [items addObject:sub];
            i += [sub length];
        } else {
            NSUInteger j = i;
            while (j < end) {
                unichar d = [expr characterAtIndex:j];
                if (d == ' ' || d == '\t' || d == '\n' || d == '\r' || d == ')') break;
                j++;
            }
            [items addObject:[expr substringWithRange:NSMakeRange(i, j - i)]];
            i = j;
        }
    }
    return items;
}

- (NSString *)jsonStringLiteral:(NSString *)raw {
    if (![raw hasPrefix:@"\""]) return @"";
    id obj = [NSJSONSerialization JSONObjectWithData:[raw dataUsingEncoding:NSUTF8StringEncoding]
                                            options:NSJSONReadingAllowFragments error:nil];
    return [obj isKindOfClass:[NSString class]] ? obj : @"";
}

- (NSString *)extractContextDataFromJSON:(id)json appId:(NSString *)appId {
    NSMutableArray *strings = [NSMutableArray array];
    [self collectStringsFromJSON:json into:strings];
    NSString *anchor = [NSString stringWithFormat:@"\"%@\"", appId];
    for (NSString *text in strings) {
        NSUInteger searchFrom = 0;
        while (searchFrom < [text length]) {
            NSRange found = [text rangeOfString:anchor options:0 range:NSMakeRange(searchFrom, [text length] - searchFrom)];
            if (found.location == NSNotFound) break;
            NSUInteger anchorEnd = found.location + found.length;
            NSRange mapRange = [text rangeOfString:@"(f4i" options:0 range:NSMakeRange(anchorEnd, [text length] - anchorEnd)];
            if (mapRange.location == NSNotFound) break;
            NSRange nextApp = [text rangeOfString:@"com.bloks." options:0 range:NSMakeRange(anchorEnd, mapRange.location - anchorEnd)];
            if (nextApp.location != NSNotFound) {
                searchFrom = anchorEnd;
                continue;
            }
            NSString *expression = [self parenthesizedExpressionIn:text startingAt:mapRange.location];
            while ([expression length] > 0) {
                NSArray *items = [self expressionItems:expression];
                if ([items count] != 3 || ![items[0] isEqualToString:@"f4i"]) break;
                NSArray *keys = [self expressionItems:items[1]];
                NSArray *values = [self expressionItems:items[2]];
                if ([keys count] == 0 || [values count] == 0 ||
                    ![keys[0] isEqualToString:@"dkc"] || ![values[0] isEqualToString:@"dkc"] ||
                    [keys count] != [values count]) break;
                expression = @"";
                for (NSUInteger j = 1; j < [keys count]; j++) {
                    NSString *keyRaw = keys[j];
                    if (![keyRaw hasPrefix:@"\""]) continue;
                    NSString *name = [self jsonStringLiteral:keyRaw];
                    NSString *valueRaw = values[j];
                    if ([name isEqualToString:@"context_data"]) {
                        return [self jsonStringLiteral:valueRaw];
                    }
                    if ([name isEqualToString:@"server_params"]) {
                        expression = valueRaw;
                    }
                }
            }
            searchFrom = anchorEnd;
        }
    }
    return @"";
}

- (void)bloksApp:(NSString *)app
          params:(NSDictionary *)params
    extraHeaders:(NSDictionary *)extraHeaders
            host:(NSString *)host
      completion:(IGRawCompletion)completion {
    NSMutableDictionary *headers = [@{@"X-FB-Friendly-Name": [NSString stringWithFormat:@"IgApi: bloks/apps/%@/", app]} mutableCopy];
    [headers addEntriesFromDictionary:[self caaPreLoginHeaders]];
    [headers addEntriesFromDictionary:extraHeaders ?: @{}];
    NSString *endpoint = [NSString stringWithFormat:@"bloks/apps/%@/", app];
    [self performMethod:@"POST" endpoint:endpoint params:nil data:[self bloksPayloadForParams:params]
                 signed:NO extraHeaders:headers bodyOverride:nil bodyData:nil host:host useTLS:YES completion:completion];
}

- (void)checkPhoneApproval:(NSString *)username completion:(void (^)(NSError *))done {
    if (!username.length || ![self.pendingApprovalUser isEqual:username] || !self.caaTwoStepSendJSON) {
        done([[self class] errorWithKind:@"api_error" message:@"Начните вход заново для этого аккаунта"]); return;
    }
    if (!self.approvalContext.length) {
        [self resolveTwoStepWithCode:nil username:username completion:done];
        return;
    }
    IGSession *session = [IGSession sharedSession];
    NSString *context = self.approvalContext;
    NSDictionary *params = @{@"client_input_params":@{@"aac":self.caaAac ?: @""},
        @"server_params":@{@"context_data":context,@"device_id":session.uuid}};
    [self bloksAsyncAction:@"com.bloks.www.two_step_verification.has_been_allowed.async"
        params:params extraHeaders:nil host:@"b.i.instagram.com"
        completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { done(error); return; }
        NSDictionary *embedded = [self extractEmbeddedLoginResponse:json];
        NSDictionary *headers = [embedded[@"headers"] isKindOfClass:[NSDictionary class]] ? embedded[@"headers"] : @{};
        NSString *value = [[self class] headerValue:headers name:@"ig-set-authorization"];
        if (!value.length) value = [[self class] headerValue:response.allHeaderFields name:@"ig-set-authorization"];
        NSDictionary *auth = value.length ? [IGProtocol parseAuthorizationHeader:value] : nil;
        if (![self.approvalContext isEqual:context] || ![self.pendingApprovalUser isEqual:username] ||
            !IGStringValue(auth[@"sessionid"]).length || !IGStringValue(auth[@"ds_user_id"]).length) {
            done([[self class] errorWithKind:@"api_error" message:@"Подтверждение ещё не получено. Проверьте iPhone или введите код."]);
            return;
        }
        if (![session saveAuthorizationData:auth username:username]) {
            done([[self class] errorWithKind:@"api_error" message:@"Не удалось сохранить вход"]); return;
        }
        [self setInstagramCookiesWithAuthData:auth];
        self.approvalContext = nil;
        self.pendingApprovalUser = nil;
        self.caaTwoStepSendJSON = nil;
        self.caaTwoStepContext = nil;
        done(nil);
    }];
}

- (void)resolveTwoStepWithCode:(NSString *)code
                      username:(NSString *)username
                    completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSDictionary *sendJSON = self.caaTwoStepSendJSON;
    if (!sendJSON) {
        completion([[self class] errorWithKind:@"api_error" message:@"2SV: нет контекста подтверждения, войди заново"]);
        return;
    }
    NSString *entryCtx = [self extractContextDataFromJSON:sendJSON appId:@"com.bloks.www.ap.two_step_verification.entrypoint_async"];
    if ([entryCtx length] == 0) {
        completion([[self class] errorWithKind:@"api_error" message:@"2SV: сервер не дал context_data"]);
        return;
    }
    NSDictionary *entryParams = @{
        @"client_input_params": @{
            @"auth_secure_device_id": @"",
            @"accounts_list": @[],
            @"has_whatsapp_installed": @0,
            @"family_device_id": session.phoneId,
            @"machine_id": session.mid ?: @"",
        },
        @"server_params": @{
            @"use_open_instead_of_push": @0,
            @"context_data": entryCtx,
            @"INTERNAL__latency_qpl_marker_id": @36707139,
            @"INTERNAL__latency_qpl_instance_id": @((long long)([[NSDate date] timeIntervalSince1970] * 1000.0)),
            @"device_id": session.uuid,
            @"use_close_instead_of_back": @0,
        },
    };
    __weak typeof(self) weakSelf = self;
    [self bloksAsyncAction:@"com.bloks.www.ap.two_step_verification.entrypoint_async"
                    params:entryParams extraHeaders:nil host:@"b.i.instagram.com"
                completion:^(NSDictionary *entryJSON, NSHTTPURLResponse *entryResp, NSError *entryErr) {
        typeof(self) selfStrong = weakSelf;
        if (!selfStrong) return;
        if (entryErr) { completion(entryErr); return; }
        if (!code.length) {
            NSString *context = [selfStrong extractContextDataFromJSON:entryJSON appId:@"com.bloks.www.two_step_verification.has_been_allowed.async"];
            if (!context.length) {
                completion([[self class] errorWithKind:@"api_error" message:@"Instagram не предложил подтверждение с телефона. Введите код."]);
                return;
            }
            selfStrong.approvalContext = context;
            [selfStrong checkPhoneApproval:username completion:completion];
            return;
        }
        NSString *codeCtx = [selfStrong extractContextDataFromJSON:entryJSON appId:@"com.bloks.www.ap.two_step_verification.code_entry"];
        if ([codeCtx length] == 0) {
            completion([[self class] errorWithKind:@"api_error" message:@"2SV: нет context_data code_entry"]);
            return;
        }
        NSDictionary *codeParams = @{
            @"client_input_params": @{@"aac": selfStrong.caaAac ?: @""},
            @"server_params": @{
                @"context_data": codeCtx,
                @"show_close_button": @0,
                @"device_id": session.uuid,
                @"INTERNAL_INFRA_screen_id": @"generic_code_entry",
                @"is_dismissable": @1,
            },
        };
        [selfStrong bloksApp:@"com.bloks.www.ap.two_step_verification.code_entry"
                      params:codeParams extraHeaders:nil host:@"b.i.instagram.com"
                  completion:^(NSDictionary *codeJSON, NSHTTPURLResponse *codeResp, NSError *codeErr) {
            if (codeErr) { completion(codeErr); return; }
            NSString *submitCtx = [selfStrong extractContextDataFromJSON:codeJSON appId:@"com.bloks.www.ap.two_step_verification.code_entry_async"];
            if ([submitCtx length] == 0) {
                completion([[self class] errorWithKind:@"api_error" message:@"2SV: нет context_data submit"]);
                return;
            }
            NSDictionary *submitParams = @{
                @"client_input_params": @{
                    @"auth_secure_device_id": @"",
                    @"aac": selfStrong.caaAac ?: @"",
                    @"code": code ?: @"",
                    @"family_device_id": session.phoneId,
                    @"device_id": session.androidDeviceId,
                    @"machine_id": session.mid ?: @"",
                },
                @"server_params": @{
                    @"context_data": submitCtx,
                    @"INTERNAL__latency_qpl_marker_id": @36707139,
                    @"INTERNAL__latency_qpl_instance_id": @((long long)([[NSDate date] timeIntervalSince1970] * 1000.0)),
                    @"device_id": session.uuid,
                },
            };
            [selfStrong bloksAsyncAction:@"com.bloks.www.ap.two_step_verification.code_entry_async"
                                  params:submitParams extraHeaders:nil host:@"b.i.instagram.com"
                              completion:^(NSDictionary *submitJSON, NSHTTPURLResponse *submitResp, NSError *submitErr) {
                NSDictionary *authData = [selfStrong authDataFromLoginJSON:submitJSON response:submitResp];
                BOOL hasSession = [authData[@"sessionid"] length] > 0 || [authData[@"ds_user_id"] length] > 0;
                if (!submitErr && hasSession) {
                    [selfStrong setInstagramCookiesWithAuthData:authData];
                    if (![session saveAuthorizationData:authData username:username]) {
                        completion([[selfStrong class] errorWithKind:@"api_error"
                                                           message:[NSString stringWithFormat:@"Сессия не сохранилась в Keychain (код %ld)", (long)session.lastKeychainStatus]]);
                        return;
                    }
                    selfStrong.caaTwoStepSendJSON = nil;
                    selfStrong.caaTwoStepContext = nil;
                    completion(nil);
                    return;
                }
                if (submitErr) { completion(submitErr); return; }
                completion([[selfStrong class] errorWithKind:@"api_error" message:@"2SV: сервер не вернул сессию по коду"]);
            }];
        }];
    }];
}

- (void)caaSendLoginWithUsername:(NSString *)username
                        password:(NSString *)password
                      completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    [self fetchPasswordEncryptionKeyWithCompletion:^(unsigned int keyId, NSData *der, NSError *keyError) {
        if (keyError) { completion(keyError); return; }
        size_t k = 0;
        if (ig_rsa_modulus_len((const unsigned char *)der.bytes, der.length, &k) != 0 || k < 35) {
            completion([[self class] errorWithKind:@"api_error" message:@"Не удалось подготовить вход (ключ сервера)"]);
            return;
        }
        NSUInteger psLen = k - 32 - 3;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSMutableData *ps = [NSMutableData dataWithLength:psLen];
            unsigned char *psBytes = ps.mutableBytes;
            for (NSUInteger i = 0; i < psLen; i++) psBytes[i] = (unsigned char)([IGSession randomBelow:255] + 1);
            unsigned char sessionKey[32];
            unsigned char iv[12];
            BOOL randomOk = [IGSession randomBytes:sessionKey length:sizeof(sessionKey)] &&
                            [IGSession randomBytes:iv length:sizeof(iv)];
            NSString *timestamp = [NSString stringWithFormat:@"%lld", (long long)[[NSDate date] timeIntervalSince1970]];
            NSData *passwordData = [password dataUsingEncoding:NSUTF8StringEncoding];
            char encrypted[4096];
            int encLen = randomOk ? ig_password_encrypt((const unsigned char *)der.bytes, der.length, keyId,
                                                         timestamp.UTF8String, sessionKey, iv,
                                                         psBytes, psLen,
                                                         (const unsigned char *)passwordData.bytes, passwordData.length,
                                                         encrypted, sizeof(encrypted)) : -1;
            NSString *encPassword = encLen >= 0
                ? [[NSString alloc] initWithBytes:encrypted length:encLen encoding:NSUTF8StringEncoding] : nil;
            memset(sessionKey, 0, sizeof(sessionKey));
            memset(iv, 0, sizeof(iv));
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!encPassword) {
                    completion([[self class] errorWithKind:@"api_error" message:@"Не удалось подготовить вход"]);
                    return;
                }
                NSString *flowId = self.caaWaterfallId.length > 0 ? self.caaWaterfallId : [[NSUUID UUID] UUIDString].lowercaseString;
                self.caaWaterfallId = flowId;
                NSString *textInputId = [NSString stringWithFormat:@"%@ig",
                    [[[NSUUID UUID] UUIDString].lowercaseString substringToIndex:4]];
                NSDictionary *clientParams = @{
                    @"blocked_uids": @[],
                    @"aac": self.caaAac ?: @"",
                    @"sim_phones": @[],
                    @"aymh_accounts": @[],
                    @"network_bssid": [NSNull null],
                    @"secure_family_device_id": @"",
                    @"has_granted_read_contacts_permissions": @0,
                    @"auth_secure_device_id": @"",
                    @"has_whatsapp_installed": @0,
                    @"si_device_param_network_info": [[self class] caaDeviceNetworkInfo],
                    @"password": encPassword,
                    @"sso_token_map_json_string": @"",
                    @"block_store_machine_id": @"",
                    @"ig_vetted_device_nonces": [NSNull null],
                    @"cloud_trust_token": [NSNull null],
                    @"event_flow": @"login_manual",
                    @"password_contains_non_ascii": [password dataUsingEncoding:NSASCIIStringEncoding] ? @"false" : @"true",
                    @"client_known_key_hash": @"",
                    @"sso_accounts_auth_data": @[],
                    @"encrypted_msisdn": @"",
                    @"has_granted_read_phone_permissions": @0,
                    @"app_manager_id": @"",
                    @"should_show_nested_nta_from_aymh": @0,
                    @"device_id": session.androidDeviceId,
                    @"zero_balance_state": @"",
                    @"login_attempt_count": @1,
                    @"machine_id": session.mid ?: @"",
                    @"flash_call_permission_status": @{@"READ_PHONE_STATE": @"DENIED", @"READ_CALL_LOG": @"DENIED", @"ANSWER_PHONE_CALLS": @"DENIED"},
                    @"accounts_list": @[],
                    @"gms_incoming_call_retriever_eligibility": @"eligible",
                    @"family_device_id": session.phoneId,
                    @"fb_ig_device_id": @[],
                    @"device_emails": @[],
                    @"try_num": @1,
                    @"lois_settings": @{@"lois_token": @""},
                    @"event_step": @"home_page",
                    @"headers_infra_flow_id": @"",
                    @"openid_tokens": @{},
                    @"contact_point": username ?: @"",
                };
                NSDictionary *serverParams = @{
                    @"should_trigger_override_login_2fa_action": @0,
                    @"is_from_logged_out": @0,
                    @"should_trigger_override_login_success_action": @0,
                    @"login_credential_type": @"none",
                    @"server_login_source": @"login",
                    @"waterfall_id": flowId,
                    @"two_step_login_type": @"one_step_login",
                    @"login_source": @"Login",
                    @"is_platform_login": @0,
                    @"login_entry_point": @"logged_out",
                    @"INTERNAL__latency_qpl_marker_id": @36707139,
                    @"is_from_aymh": @0,
                    @"offline_experiment_group": @"caa_iteration_v3_perf_ig_4",
                    @"is_from_landing_page": @0,
                    @"left_nav_button_action": @"NONE",
                    @"password_text_input_id": [textInputId stringByAppendingString:@":82"],
                    @"is_from_empty_password": @0,
                    @"is_from_msplit_fallback": @0,
                    @"ar_event_source": @"login_home_page",
                    @"qe_device_id": session.uuid,
                    @"username_text_input_id": [textInputId stringByAppendingString:@":81"],
                    @"layered_homepage_experiment_group": @"Deploy: Not in Experiment",
                    @"device_id": session.androidDeviceId,
                    @"login_surface": @"login_home",
                    @"INTERNAL__latency_qpl_instance_id": @((long long)([[NSDate date] timeIntervalSince1970] * 1000.0)),
                    @"reg_flow_source": @"login_home_native_integration_point",
                    @"is_caa_perf_enabled": @1,
                    @"credential_type": @"password",
                    @"is_from_password_entry_page": @0,
                    @"caller": @"gslr",
                    @"family_device_id": session.phoneId,
                    @"is_from_assistive_id": @0,
                    @"access_flow_version": @"pre_mt_behavior",
                    @"is_from_logged_in_switcher": @0,
                };
                NSDictionary *params = @{@"client_input_params": clientParams, @"server_params": serverParams};
                NSDictionary *extra = [self.caaAttestParams length] > 0 ? @{@"X-IG-Attest-Params": self.caaAttestParams} : @{};
                [self bloksAsyncAction:@"com.bloks.www.bloks.caa.login.async.send_login_request"
                                params:params extraHeaders:extra host:@"b.i.instagram.com"
                            completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
                    NSDictionary *authData = [self authDataFromLoginJSON:json response:response];
                    BOOL hasSession = [authData[@"sessionid"] length] > 0 || [authData[@"ds_user_id"] length] > 0;
                    if (!error && hasSession) {
                        [self setInstagramCookiesWithAuthData:authData];
                        if (![session saveAuthorizationData:authData username:username]) {
                            completion([[self class] errorWithKind:@"api_error"
                                                           message:[NSString stringWithFormat:@"Сессия не сохранилась в Keychain (код %ld)", (long)session.lastKeychainStatus]]);
                            return;
                        }
                        self.caaTwoStepContext = nil;
                        completion(nil);
                        return;
                    }
                    NSString *ctx = [self findStringForKey:@"two_step_verification_context" inObject:json depth:0];
                    NSString *jsonText = [[self class] jsonStringForObject:json];
                    if ([ctx length] > 0 || [jsonText rangeOfString:@"two_step_verification.entrypoint"].location != NSNotFound) {
                        self.caaTwoStepContext = ctx;
                        self.caaTwoStepSendJSON = json;
                        self.pendingApprovalUser = username;
                        self.approvalContext = [self extractContextDataFromJSON:json appId:@"com.bloks.www.two_step_verification.has_been_allowed.async"];
                        completion([[self class] errorWithKind:@"two_factor" message:@"Нужен код подтверждения"]);
                        return;
                    }
                    if (error) { completion(error); return; }
                    completion([[self class] errorWithKind:@"api_error" message:@"CAA: сервер не вернул сессию"]);
                }];
            });
        });
    }];
}

- (void)caaLoginWithUsername:(NSString *)username
                    password:(NSString *)password
            verificationCode:(NSString *)verificationCode
                  completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    (void)verificationCode;
    self.caaWaterfallId = [[NSUUID UUID] UUIDString].lowercaseString;
    self.caaAac = @"";
    self.caaPigeonSessionId = [NSString stringWithFormat:@"UFS-%@-1", [[NSUUID UUID] UUIDString].lowercaseString];
    if (!session.isLoggedIn) {
        NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
        for (NSURL *cookieURL in @[[NSURL URLWithString:@"https://i.instagram.com"], [NSURL URLWithString:@"https://www.instagram.com"], [NSURL URLWithString:@"https://b.i.instagram.com"]]) {
            for (NSHTTPCookie *cookie in [storage cookiesForURL:cookieURL]) {
                [storage deleteCookie:cookie];
            }
        }
        [session storeUsdidUuid:@"" privateKeyPem:@"" registered:NO];
        [session updateMid:@"" igWWWClaim:@"" igURur:@""];
    }
    __weak typeof(self) weakSelf = self;
    [self usdidRegisterIfNeededWithCompletion:^(BOOL regOk) {
        typeof(self) selfStrong = weakSelf;
        if (!selfStrong) return;
        if (!regOk) {
            completion([[selfStrong class] errorWithKind:@"api_error" message:@"CAA: регистрация устройства не удалась"]);
            return;
        }
        NSDictionary *params = @{
            @"is_from_logged_out": @NO,
            @"logged_out_user": @"",
            @"qpl_join_id": [NSNull null],
            @"family_device_id": session.phoneId,
            @"device_id": session.androidDeviceId,
            @"offline_experiment_group": @"caa_iteration_v3_perf_ig_4",
            @"waterfall_id": selfStrong.caaWaterfallId,
            @"logout_source": @"",
            @"show_internal_settings": @NO,
            @"last_auto_login_time": @0,
            @"disable_auto_login": @NO,
            @"qe_device_id": session.uuid,
            @"use_auto_login_interstitial": @YES,
            @"disable_recursive_auto_login_interstitial": @YES,
            @"auto_login_interstitial_experiment_group_name": @"",
            @"is_from_logged_in_switcher": @NO,
            @"switcher_logged_in_uid": @"",
            @"account_list": @[],
            @"blocked_uid": @[],
            @"INTERNAL_INFRA_THEME": @"THREE_NEUTRAL_GRAY",
            @"layered_homepage_experiment_group": @"Deploy: Not in Experiment",
            @"launched_url": @"",
            @"sim_phone_numbers": @[],
            @"is_from_registration_reminder": @NO,
        };
        [selfStrong bloksAsyncAction:@"com.bloks.www.bloks.caa.login.process_client_data_and_redirect"
                              params:params extraHeaders:nil host:@"b.i.instagram.com"
                          completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
            if (error) { completion(error); return; }
            selfStrong.caaAac = [selfStrong searchAACIn:json depth:0];
            if ([selfStrong.caaAac length] == 0) {
                completion([[selfStrong class] errorWithKind:@"api_error" message:@"CAA: сервер не выдал aac"]);
                return;
            }
            [selfStrong performMethod:@"POST" endpoint:@"attestation/create_android_keystore/" params:nil
                                 data:@{@"app_scoped_device_id": session.uuid, @"key_hash": @""}
                               signed:NO
                     extraHeaders:[selfStrong caaHeadersByMerging:@{@"X-FB-Friendly-Name": @"IgApi: attestation/create_android_keystore/"}]
                               bodyOverride:nil bodyData:nil host:@"b.i.instagram.com" useTLS:YES
                         completion:^(NSDictionary *attJson, NSHTTPURLResponse *attResponse, NSError *attError) {
                NSString *nonce = [attJson[@"challenge_nonce"] isKindOfClass:[NSString class]] ? attJson[@"challenge_nonce"] : @"";
                selfStrong.caaAttestParams = [nonce length] > 0
                    ? [[selfStrong class] jsonStringForObject:@{@"attestation": @[@{
                        @"version": @2,
                        @"type": @"keystore",
                        @"errors": @[@(-1013)],
                        @"challenge_nonce": nonce,
                        @"signed_nonce": @"",
                        @"key_hash": @"",
                    }]}]
                    : @"";
                NSDictionary *oauthParams = @{
                    @"client_input_params": @{
                        @"username_input": username ?: @"",
                        @"si_device_param_network_info": [[selfStrong class] caaDeviceNetworkInfo],
                        @"aac": selfStrong.caaAac,
                        @"lois_settings": @{@"lois_token": @""},
                        @"cloud_trust_token": [NSNull null],
                        @"zero_balance_state": @"",
                        @"network_bssid": [NSNull null],
                    },
                    @"server_params": @{
                        @"is_from_logged_out": @0,
                        @"layered_homepage_experiment_group": @"Deploy: Not in Experiment",
                        @"device_id": session.androidDeviceId,
                        @"login_surface": @"login_home",
                        @"waterfall_id": selfStrong.caaWaterfallId,
                        @"INTERNAL__latency_qpl_instance_id": @((long long)([[NSDate date] timeIntervalSince1970] * 1000.0)),
                        @"is_platform_login": @0,
                        @"login_entry_point": @"logged_out",
                        @"INTERNAL__latency_qpl_marker_id": @36707139,
                        @"family_device_id": session.phoneId,
                        @"offline_experiment_group": @"caa_iteration_v3_perf_ig_4",
                        @"access_flow_version": @"pre_mt_behavior",
                        @"is_from_logged_in_switcher": @0,
                        @"qe_device_id": session.uuid,
                    },
                };
                [selfStrong bloksAsyncAction:@"com.bloks.www.caa.login.oauth.token.fetch.async"
                                      params:oauthParams extraHeaders:nil host:@"b.i.instagram.com"
                                  completion:^(NSDictionary *oauthJson, NSHTTPURLResponse *oauthResponse, NSError *oauthError) {
                    (void)oauthJson; (void)oauthError;
                    [selfStrong caaSendLoginWithUsername:username password:password completion:completion];
                }];
            }];
        }];
    }];
}


- (void)loginWithUsername:(NSString *)username
                 password:(NSString *)password
         verificationCode:(NSString *)verificationCode
               completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    if ([verificationCode length] > 0 && self.caaTwoStepSendJSON != nil) {
        [self resolveTwoStepWithCode:verificationCode username:username completion:completion];
        return;
    }
    if ([verificationCode length] > 0 && [session.pendingTwoFactorIdentifier length] > 0) {
        [self twoFactorLoginWithCode:verificationCode username:username completion:completion];
        return;
    }
    self.caaTwoStepSendJSON = nil;
    self.pendingApprovalUser = nil;
    self.approvalContext = nil;
    [self caaLoginWithUsername:username password:password verificationCode:verificationCode completion:completion];
}

- (void)legacyLoginWithUsername:(NSString *)username
                       password:(NSString *)password
               verificationCode:(NSString *)verificationCode
                     completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    [self fetchPasswordEncryptionKeyWithCompletion:^(unsigned int keyId, NSData *der, NSError *keyError) {
        if (keyError) { completion(keyError); return; }

        size_t k = 0;
        if (ig_rsa_modulus_len((const unsigned char *)der.bytes, der.length, &k) != 0 || k < 35) {
            completion([[self class] errorWithKind:@"api_error" message:@"Не удалось подготовить вход (ключ сервера)"]);
            return;
        }
        NSUInteger psLen = k - 32 - 3;
        // RSA modexp on a background queue: it would freeze the UI on an A5.
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSMutableData *ps = [NSMutableData dataWithLength:psLen];
            unsigned char *psBytes = ps.mutableBytes;
            for (NSUInteger i = 0; i < psLen; i++) psBytes[i] = (unsigned char)([IGSession randomBelow:255] + 1);

            unsigned char sessionKey[32];
            unsigned char iv[12];
            BOOL randomOk = [IGSession randomBytes:sessionKey length:sizeof(sessionKey)] &&
                            [IGSession randomBytes:iv length:sizeof(iv)];

            NSString *timestamp = [NSString stringWithFormat:@"%lld", (long long)[[NSDate date] timeIntervalSince1970]];
            NSData *passwordData = [password dataUsingEncoding:NSUTF8StringEncoding];
            char encrypted[4096];
            int encLen = randomOk ? ig_password_encrypt((const unsigned char *)der.bytes, der.length, keyId,
                                                         timestamp.UTF8String, sessionKey, iv,
                                                         psBytes, psLen,
                                                         (const unsigned char *)passwordData.bytes, passwordData.length,
                                                         encrypted, sizeof(encrypted)) : -1;
            NSString *encPassword = encLen >= 0
                ? [[NSString alloc] initWithBytes:encrypted length:encLen encoding:NSUTF8StringEncoding] : nil;
            memset(sessionKey, 0, sizeof(sessionKey));
            memset(iv, 0, sizeof(iv));

            dispatch_async(dispatch_get_main_queue(), ^{
                if (!encPassword) {
                    completion([[self class] errorWithKind:@"api_error" message:@"Не удалось подготовить вход"]);
                    return;
                }
                NSDictionary *data = @{
                    @"jazoest": [IGProtocol jazoestForPhoneId:session.phoneId],
                    @"country_codes": @"[{\"country_code\":\"1\",\"source\":[\"default\"]}]",
                    @"phone_id": session.phoneId,
                    @"enc_password": encPassword,
                    @"username": username ?: @"",
                    @"adid": session.advertisingId,
                    @"guid": session.uuid,
                    @"device_id": session.androidDeviceId,
                    @"google_tokens": @"[]",
                    @"login_attempt_count": @"0",
                };
                [self performMethod:@"POST" endpoint:@"accounts/login/" params:nil data:data signed:YES extraHeaders:nil
                         completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
                    if (error) {
                        NSString *tfid = [IGProtocol twoFactorIdentifierFromJSON:json];
                        if ([tfid length] > 0) session.pendingTwoFactorIdentifier = tfid;
                        completion(error);
                        return;
                    }
                    [self finishLoginWithResponse:response username:username completion:completion];
                }];
            });
        });
    }];
}


#pragma mark - session import

- (NSDictionary *)authDataFromSessionValue:(NSString *)value {
    NSString *trimmed = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmed hasPrefix:@"{"]) {
        NSData *data = [trimmed dataUsingEncoding:NSUTF8StringEncoding];
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([obj isKindOfClass:[NSDictionary class]]) {
            NSDictionary *source = [obj[@"authorization_data"] isKindOfClass:[NSDictionary class]]
                ? obj[@"authorization_data"] : obj;
            NSMutableDictionary *auth = [[NSMutableDictionary alloc] initWithDictionary:source];
            NSString *ds = IGStringValue(auth[@"ds_user_id"]);
            if ([ds length] == 0) ds = IGStringValue(auth[@"user_id"] ?: auth[@"userId"]);
            if ([ds length] > 0) auth[@"ds_user_id"] = ds;
            return auth;
        }
        return @{};
    }
    NSString *decoded = [trimmed stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding] ?: trimmed;
    NSMutableDictionary *auth = [NSMutableDictionary dictionary];
    NSArray *parts = [decoded componentsSeparatedByString:@":"];
    if ([parts count] >= 2) {
        NSString *first = [[parts firstObject] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        BOOL allDigits = [first length] > 0;
        for (NSUInteger i = 0; i < [first length]; i++) {
            unichar ch = [first characterAtIndex:i];
            if (ch < '0' || ch > '9') allDigits = NO;
        }
        if (allDigits) auth[@"ds_user_id"] = first;
    }
    if ([trimmed length] > 0) auth[@"sessionid"] = trimmed;
    return auth;
}

- (void)setInstagramCookiesWithAuthData:(NSDictionary *)authData {
    NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
    for (NSString *name in authData) {
        if ([name isEqualToString:@"username"]) continue;
        NSString *value = IGStringValue(authData[name]);
        if ([value length] == 0) continue;
        NSDictionary *props = @{
            NSHTTPCookieName: name,
            NSHTTPCookieValue: value,
            NSHTTPCookieDomain: @".instagram.com",
            NSHTTPCookiePath: @"/",
            NSHTTPCookieSecure: @"TRUE",
            NSHTTPCookieDiscard: @"TRUE",
        };
        NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:props];
        if (cookie.isSessionOnly) [storage setCookie:cookie];
    }
}

- (void)loginWithSessionValue:(NSString *)value
                   completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSDictionary *authData = [self authDataFromSessionValue:value];
    if ([IGStringValue(authData[@"sessionid"]) length] == 0) {
        completion([[self class] errorWithKind:@"api_error" message:@"Пустой или некорректный sessionid"]);
        return;
    }
    // Apply the device profile the session was created with, if present:
    // the server rejects sessions presented from a different profile.
    NSString *trimmedValue = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmedValue hasPrefix:@"{"]) {
        id obj = [NSJSONSerialization JSONObjectWithData:[trimmedValue dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if ([obj isKindOfClass:[NSDictionary class]] && [obj[@"settings"] isKindOfClass:[NSDictionary class]]) {
            [session applyImportedSettings:obj[@"settings"]];
            NSDictionary *settingsCookies = [obj[@"settings"][@"cookies"] isKindOfClass:[NSDictionary class]]
                ? obj[@"settings"][@"cookies"] : @{};
            NSMutableDictionary *mergedCookies = [[NSMutableDictionary alloc] initWithDictionary:authData];
            [mergedCookies addEntriesFromDictionary:settingsCookies];
            [self setInstagramCookiesWithAuthData:mergedCookies];
        }
    }
    session.authorizationData = authData;
    [self setInstagramCookiesWithAuthData:authData];

    NSString *dsUserId = IGStringValue(authData[@"ds_user_id"]);
    NSString *endpoint = [dsUserId length] > 0
        ? [NSString stringWithFormat:@"users/%@/info/", IGPathSegment(dsUserId)]
        : @"accounts/current_user/";
    [self performMethod:@"GET" endpoint:endpoint params:nil data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) {
            [session clearAuthorization];
            completion(error);
            return;
        }
        NSMutableDictionary *auth = [authData mutableCopy];
        if ([IGStringValue(auth[@"ds_user_id"]) length] == 0) {
            id user = json[@"user"];
            id pk = nil;
            if ([user isKindOfClass:[NSDictionary class]]) {
                pk = [(NSDictionary *)user objectForKey:@"pk"] ?: [(NSDictionary *)user objectForKey:@"id"];
            }
            if (!pk) pk = json[@"pk"] ?: json[@"user_id"];
            NSString *ds = IGStringValue(pk);
            if ([ds length] > 0) auth[@"ds_user_id"] = ds;
        }
        if (![session saveAuthorizationData:auth username:IGStringValue(auth[@"username"])]) {
            completion([[self class] errorWithKind:@"keychain"
                                           message:[NSString stringWithFormat:@"Сессия не сохранилась в Keychain (код %ld)", (long)session.lastKeychainStatus]]);
            return;
        }
        completion(nil);
    }];
}


- (void)validateSessionWithCompletion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    if (!session.isLoggedIn) {
        completion([[self class] errorWithKind:@"login_required" message:@"Нет сессии входа"]);
        return;
    }
    NSString *endpoint = @"accounts/current_user/";
    [self performMethod:@"GET" endpoint:endpoint
                 params:@{@"edit": @"true"}
                   data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        completion(error);
    }];
}

- (void)logoutWithCompletion:(void (^)(NSError *error))completion {
    NSString *oldID = [IGSession sharedSession].dsUserId;
    [self performMethod:@"POST" endpoint:@"accounts/logout/" params:nil data:@{@"one_tap_app_login": @YES}
                 signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        [[IGSession sharedSession] clearAuthorization];
        if ([oldID isEqualToString:[IGSession sharedSession].dsUserId]) {
            completion([[self class] errorWithKind:@"keychain" message:@"Не удалось удалить сеанс из Связки ключей"]);
            return;
        }
        [[IGFeedCache sharedCache] removeAccount:oldID];
        [[NSNotificationCenter defaultCenter] postNotificationName:IGSessionDidLogoutNotification object:nil];
        completion(error);
    }];
}

#pragma mark - content

+ (IGFeedPage *)pageFromJSON:(NSDictionary *)json {
    IGFeedPage *page = [[IGFeedPage alloc] init];
    NSArray *items = IGArrayValue(json[@"feed_items"]);
    if (!items.count) items = IGArrayValue(json[@"items"]);
    NSMutableArray *medias = [NSMutableArray array];
    for (id item in items) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        IGMedia *media = [IGMedia mediaFromJSON:item];
        if ([media.pk length] > 0) [medias addObject:media];
    }
    page.medias = medias;
    NSString *next = IGStringValue(json[@"next_max_id"]);
    if ([next length] == 0 && [json[@"paging_info"] isKindOfClass:[NSDictionary class]]) {
        next = IGStringValue(json[@"paging_info"][@"max_id"]);
    }
    page.nextMaxId = next;
    return page;
}


- (void)fetchFeedWithMaxId:(NSString *)maxId
                completion:(void (^)(IGFeedPage *page, NSError *error))completion {
    // The transport sends form data; only structured field values contain JSON.
    IGSession *session = [IGSession sharedSession];
    NSString *nowMs = [NSString stringWithFormat:@"%lld", (long long)([[NSDate date] timeIntervalSince1970] * 1000.0)];
    BOOL hasMaxId = [maxId length] > 0;
    NSMutableDictionary *signals = [NSMutableDictionary dictionary];
    signals[@"time_since_current_surface_session_start"] = @0;
    signals[@"time_since_fg_session_start"] = @0;
    signals[@"time_since_last_background"] = @0;
    signals[@"num_ad_seen_current_surface_current_session"] = @0;
    signals[@"video_play_count"] = @0;
    signals[@"video_pause_count"] = @0;
    signals[@"video_dwell_time_sum"] = @0;
    signals[@"video_dwell_time_max"] = @0;
    signals[@"video_view_count"] = @0;
    signals[@"video_intentional_audio_on"] = @0;
    signals[@"video_intentional_audio_off"] = @0;
    signals[@"video_audio_on_count"] = @0;
    signals[@"feed_to_reels_iv_entry"] = @0;
    signals[@"num_search_clicks_current_session"] = @0;
    signals[@"time_since_last_ad_click"] = @(-1);
    signals[@"time_since_last_ad_like"] = @(-1);
    signals[@"time_since_last_organic_like"] = @(-1);
    signals[@"time_since_last_like"] = @(-1);
    signals[@"time_since_last_organic_business_profile_visit"] = @(-1);
    signals[@"time_since_last_ad_imp"] = @(-1);
    signals[@"time_since_last_search"] = @(-1);
    signals[@"time_since_last_organic_engagement_event"] = @(-1);
    signals[@"time_since_last_ad_profile_visit"] = @(-1);
    signals[@"time_since_last_ad_cta"] = @(-1);
    signals[@"time_since_last_ad_caption_more_click"] = @(-1);
    signals[@"time_since_last_ad_comment_button"] = @(-1);
    signals[@"time_since_last_ad_share"] = @(-1);
    signals[@"time_since_last_ad_media_tap"] = @(-1);
    signals[@"time_since_last_ad_gesture"] = @(-1);
    signals[@"time_since_last_search_result_click"] = @(-1);
    signals[@"time_since_last_serp_click"] = @(-1);
    signals[@"time_since_last_organic_share"] = @(-1);
    signals[@"time_since_last_organic_comment"] = @(-1);
    signals[@"time_since_last_organic_media_tap"] = @(-1);
    signals[@"time_since_last_organic_gesture"] = @(-1);
    signals[@"app_entry"] = @"normal";
    signals[@"last_surfaces_visited_current_session"] = @[];
    NSData *signalsData = [NSJSONSerialization dataWithJSONObject:signals options:0 error:nil];
    NSString *sessionLevelSignals = [[NSString alloc] initWithData:signalsData encoding:NSUTF8StringEncoding] ?: @"{}";
    NSMutableDictionary *data = [@{
        @"app_start_time": nowMs,
        @"has_camera_permission": @"1",
        @"feed_view_info": @"[]",
        @"client_recorded_request_time_ms": nowMs,
        @"client_seen_store_media_list": @"",
        @"client_view_state_media_list": @"[]",
        @"device_timezone_name": session.timezoneName,
        @"feed_reshare_info": @"",
        @"phone_id": session.phoneId,
        @"reason": hasMaxId ? @"pagination" : @"pull_to_refresh",
        @"battery_level": @100,
        @"timezone_offset": [session timezoneOffsetString],
        @"device_id": session.uuid,
        @"include_attribution_ui_data": @"true",
        @"push_disabled": @"true",
        @"request_id": [[NSUUID UUID] UUIDString].lowercaseString,
        @"request_build_time": nowMs,
        @"_uuid": session.uuid,
        @"is_charging": @1,
        @"is_dark_mode": @1,
        @"will_sound_on": @0,
        @"session_id": session.clientSessionId,
        @"bloks_versioning_id": session.bloksVersionId,
        @"session_level_signals": sessionLevelSignals,
        @"is_pull_to_refresh": hasMaxId ? @"0" : @"1",
    } mutableCopy];
    if (!hasMaxId) {
        [self.timelineSeenPosts removeAllObjects];
    }
    if ([self.timelineSeenPosts count] > 0) {
        data[@"seen_posts"] = [self.timelineSeenPosts componentsJoinedByString:@","];
        NSMutableArray *viewInfo = [NSMutableArray array];
        long long tsNow = [nowMs longLongValue];
        for (NSString *seenId in self.timelineSeenPosts) {
            [viewInfo addObject:@{
                @"media_id": seenId,
                @"version": @24,
                @"media_pct": @1.0,
                @"time_info": @{@"10": @1, @"25": @1, @"50": @1, @"75": @1},
                @"latest_timestamp": @(tsNow),
            }];
        }
        data[@"feed_view_info"] = [[self class] jsonStringForObject:viewInfo];
    }
    if (hasMaxId) {
        data[@"max_id"] = maxId;
        data[@"organic_realtime_information"] = @"[]";
        data[@"pagination_source"] = @"feed_recs";
        data[@"triggered_by_visible_spinner"] = @"false";
    }
    NSDictionary *headers = @{
        @"X-Ads-Opt-Out": @"0",
        @"X-DEVICE-ID": session.uuid,
        @"X-CM-Bandwidth-KBPS": @"-1.000",
        @"X-CM-Latency": [NSString stringWithFormat:@"%u", (unsigned)[IGSession randomBelow:5] + 1],
    };
    [self performMethod:@"POST" endpoint:@"feed/timeline/" params:nil data:data signed:NO
           extraHeaders:headers
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        {
            IGFeedPage *_pg = error ? nil : [[self class] pageFromJSON:json];
            if (_pg) {
                if (!self.timelineSeenPosts) self.timelineSeenPosts = [NSMutableArray array];
                for (IGMedia *seenMedia in _pg.medias) {
                    if ([seenMedia.mediaId length] > 0 && ![self.timelineSeenPosts containsObject:seenMedia.mediaId]) {
                        [self.timelineSeenPosts addObject:seenMedia.mediaId];
                    }
                }
                while ([self.timelineSeenPosts count] > 200) [self.timelineSeenPosts removeObjectAtIndex:0];
            }
            completion(_pg, error);
        }
    }];
}

- (void)completeUserFetchWithUser:(IGUser *)user error:(NSError *)error
                                 completion:(void (^)(IGUser *user, NSError *error))completion {
    if (!error && (!user.pk.length || [user.pk isEqual:@"0"])) {
        completion(nil, [[self class] errorWithKind:@"api_error" message:@"Профиль недоступен"]);
        return;
    }
    if (error ||
        [user.pk isEqualToString:[IGSession sharedSession].dsUserId]) {
        completion(user, error);
        return;
    }
    NSString *endpoint = [NSString stringWithFormat:@"friendships/show/%@/", IGPathSegment(user.pk)];
    [self performMethod:@"GET" endpoint:endpoint params:nil data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *showError) {
        if (!showError && json) {
            id followingValue = json[@"following"];
            if ([followingValue respondsToSelector:@selector(boolValue)]) {
                user.following = [followingValue boolValue];
                user.followingKnown = YES;
            }
            if ([json[@"outgoing_request"] respondsToSelector:@selector(boolValue)])
                user.outgoingRequest = [json[@"outgoing_request"] boolValue];
        }
        completion(user, nil);
    }];
}

- (void)fetchReelsWithMaxId:(NSString *)maxId
                 completion:(void (^)(NSArray *medias, NSString *nextMaxId, NSError *error))completion {
    // Mirrors instagrapi reels_timeline_media("explore_reels"): clips/discover/,
    // paging via paging_info.max_id, items[].media wrappers.
    NSDictionary *params = @{@"max_id": maxId ?: @""};
    NSString *reelPath = self.connectedReels ? @"clips/connected/" : @"clips/discover/";
    [self performMethod:@"POST" endpoint:reelPath params:params data:nil signed:NO extraHeaders:nil
           bodyOverride:[IGProtocol signedBodyForJSON:@"\" \""]
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(@[], @"", error); return; }
        NSArray *items = IGArrayValue(json[@"items"]);
        NSArray *itemsWithAds = IGArrayValue(json[@"items_with_ads"]);
        if ([itemsWithAds count] > [items count]) items = itemsWithAds;
        NSMutableArray *medias = [NSMutableArray array];
        for (id item in items) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *md = [item[@"media"] isKindOfClass:[NSDictionary class]] ? item[@"media"] : item;
            IGMedia *media = [IGMedia mediaFromJSON:md];
            if ([media.pk length] > 0) [medias addObject:media];
        }
        NSString *next = [IGFeedPage nextReelCursor:json current:maxId];
        completion(medias, next, nil);
    }];
}

- (void)fetchUserById:(NSString *)userId
           completion:(void (^)(IGUser *user, NSError *error))completion {
    NSString *endpoint = [NSString stringWithFormat:@"users/%@/info/", IGPathSegment(userId)];
    [self performMethod:@"GET" endpoint:endpoint
                 params:@{@"is_prefetch": @"false", @"entry_point": @"profile"}
                   data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        [self completeUserFetchWithUser:(error ? nil : [IGUser userFromJSON:json]) error:error completion:completion];
    }];
}

- (void)fetchUserByUsername:(NSString *)username
                 completion:(void (^)(IGUser *user, NSError *error))completion {
    NSString *endpoint = [NSString stringWithFormat:@"users/%@/usernameinfo/", IGPathSegment(username)];
    [self performMethod:@"GET" endpoint:endpoint params:nil data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        [self completeUserFetchWithUser:(error ? nil : [IGUser userFromJSON:json]) error:error completion:completion];
    }];
}

- (void)fetchUserMediasForUserId:(NSString *)userId
                          maxId:(NSString *)maxId
                     completion:(void (^)(IGFeedPage *page, NSError *error))completion {
    NSString *endpoint = [NSString stringWithFormat:@"feed/user/%@/", IGPathSegment(userId)];
    NSMutableDictionary *params = [@{@"exclude_comment": @"true", @"only_fetch_first_carousel_media": @"false"} mutableCopy];
    if ([maxId length] > 0) params[@"max_id"] = maxId;
    [self performMethod:@"GET" endpoint:endpoint params:params data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        completion(error ? nil : [[self class] pageFromJSON:json], error);
    }];
}

- (void)searchUsersForQuery:(NSString *)query
                 completion:(void (^)(NSArray *users, NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    // fbsearch/accounts/ was removed server-side; users/search/ is the
    // endpoint instagrapi-era clients use now (verified against the API).
    NSDictionary *params = @{
        @"search_surface": @"user_search_page",
        @"timezone_offset": [session timezoneOffsetString],
        @"count": @"30",
        @"q": query ?: @"",
    };
    [self performMethod:@"GET" endpoint:@"users/search/" params:params data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSArray *items = IGArrayValue(json[@"users"] ?: json[@"results"] ?: json[@"items"]);
        NSMutableArray *users = [NSMutableArray array];
        for (id item in items) {
            if ([item isKindOfClass:[NSDictionary class]]) [users addObject:[IGUser userFromJSON:item]];
        }
        completion(users, nil);
    }];
}


#pragma mark - follow / like

- (void)setFollowing:(BOOL)following userId:(NSString *)userId
          completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSString *endpoint = following ? @"friends/add/" : @"friends/remove/";
    NSDictionary *data = @{
        @"user_id": IGStringValue(userId),
        @"_uuid": session.uuid,
        @"_uid": session.dsUserId ?: @"",
    };
    [self performMethod:@"POST" endpoint:endpoint params:nil data:data signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        completion(error);
    }];
}

- (void)setLiked:(BOOL)liked mediaId:(NSString *)mediaId
      completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSString *endpoint = [NSString stringWithFormat:@"media/%@/%@/", IGPathSegment(mediaId), liked ? @"like" : @"unlike"];
    NSDictionary *data = @{
        @"inventory_source": @"media_or_ad",
        @"media_id": IGStringValue(mediaId),
        @"_uid": session.dsUserId ?: @"",
        @"_uuid": session.uuid,
        @"radio_type": @"wifi-none",
        @"delivery_class": @"organic",
        @"tap_source": @"button",
        @"is_2m_enabled": @"false",
        @"is_from_swipe": @"false",
        @"is_carousel_bumped_post": @"false",
        @"floating_context_items": @"[]",
        @"media_pct_watched": @"0",
        @"container_module": @"feed_timeline",
        @"feed_position": @"1",
    };
    [self performMethod:@"POST" endpoint:endpoint params:nil data:data signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        completion(error);
    }];
}



#pragma mark - comments / notifications / lists / hashtag / reels

static NSString *IGNextIdString2(id v) {
    if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}

- (void)fetchCommentsForMediaId:(NSString *)mediaId minId:(NSString *)minId
                     completion:(void (^)(NSArray *comments, NSString *nextMinId, NSError *error))completion {
    NSMutableDictionary *params = [@{@"can_support_threading": @"true", @"permalink_enabled": @"false"} mutableCopy];
    if ([minId length] > 0) params[@"min_id"] = minId;
    NSString *endpoint = [NSString stringWithFormat:@"media/%@/comments/", IGPathSegment(mediaId)];
    [self performMethod:@"GET" endpoint:endpoint params:params data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(nil, @"", error); return; }
        NSMutableArray *comments = [NSMutableArray array];
        for (id item in [json[@"comments"] isKindOfClass:[NSArray class]] ? json[@"comments"] : @[]) {
            if ([item isKindOfClass:[NSDictionary class]]) {
                [comments addObject:[IGComment commentFromJSON:(NSDictionary *)item]];
            }
        }
        completion(comments, IGNextIdString2(json[@"next_min_id"]), nil);
    }];
}

- (NSString *)userBreadcrumbForTextLength:(NSUInteger)size {
    long long dt = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    NSUInteger elapsed = 500 + arc4random_uniform(1001) + size * (500 + arc4random_uniform(1001));
    double countValue = MAX(1.0, (double)size / (double)(3 + arc4random_uniform(3)));
    NSString *countString = (countValue == floor(countValue))
        ? [NSString stringWithFormat:@"%.1f", countValue]
        : [NSString stringWithFormat:@"%g", countValue];
    NSString *data = [NSString stringWithFormat:@"%lu %lu %s %lld", (unsigned long)size, (unsigned long)elapsed, countString.UTF8String, dt];
    unsigned char hmac[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, "iN4$aGr0m", strlen("iN4$aGr0m"), data.UTF8String, strlen(data.UTF8String), hmac);
    NSString *hmacB64 = [IGProtocol base64EncodedStringForData:[NSData dataWithBytes:hmac length:sizeof(hmac)]];
    NSString *dataB64 = [IGProtocol base64EncodedStringForData:[data dataUsingEncoding:NSUTF8StringEncoding]];
    return [NSString stringWithFormat:@"%@\n%@\n", hmacB64, dataB64];
}

- (void)postComment:(NSString *)text mediaId:(NSString *)mediaId
         completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSString *token = [[NSUUID UUID] UUIDString];
    NSDictionary *data = @{
        @"comment_text": text ?: @"",
        @"media_id": IGStringValue(mediaId),
        @"_uid": session.dsUserId ?: @"",
        @"_uuid": session.uuid,
        @"delivery_class": @"organic",
        @"feed_position": @"2",
        @"container_module": @"feed_timeline",
        @"tap_source": @"button",
        @"is_2m_enabled": @"false",
        @"is_carousel_bumped_post": @"false",
        @"is_from_swipe": @"false",
        @"floating_context_items": @"[]",
        @"media_pct_watched": @"0",
        @"idempotence_token": token,
        @"comment_creation_key": token,
        @"include_e2ee_mentioned_user_list": @"true",
        @"include_media_code": @"true",
        @"user_breadcrumb": [self userBreadcrumbForTextLength:[text length]],
        @"device_id": session.androidDeviceId ?: @"",
        @"radio_type": @"wifi-none",
    };
    NSString *endpoint = [NSString stringWithFormat:@"media/%@/comment/", IGPathSegment(mediaId)];
    [self performMethod:@"POST" endpoint:endpoint params:nil data:data signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        completion(error);
    }];
}

- (void)setCommentLiked:(BOOL)liked mediaId:(NSString *)mediaId commentId:(NSString *)commentId
             completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSString *endpoint = [NSString stringWithFormat:@"media/%@/comment/%@/%@/",
                          IGPathSegment(mediaId), IGPathSegment(commentId), liked ? @"like" : @"unlike"];
    NSDictionary *data = @{
        @"_uid": session.dsUserId ?: @"",
        @"_uuid": session.uuid,
        @"media_id": IGStringValue(mediaId),
        @"comment_id": IGStringValue(commentId),
    };
    [self performMethod:@"POST" endpoint:endpoint params:nil data:data signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        completion(error);
    }];
}

- (void)notesRequest:(NSDictionary *)variables create:(BOOL)create completion:(IGRawCompletion)completion {
    NSString *name = create ? @"CreateInboxTrayItemRequest" : @"InboxTrayRequest";
    NSDictionary *headers = @{@"X-FB-Friendly-Name":name, @"X-GraphQL-Client-Library":@"pando",
        @"X-Root-Field-Name":create ? @"xdt_create_inbox_tray_item" : @"xdt_get_inbox_tray_items"};
    NSDictionary *form = @{@"method":@"post",@"format":@"json",@"pretty":@"false",@"server_timestamps":@"true",
        @"client_doc_id":create ? @"3510400299951610199199089856" : @"26838444193647008103482058049",
        @"fb_api_req_friendly_name":name,@"variables":[[self class] jsonStringForObject:variables],
        @"enable_canonical_naming":@"true",@"enable_canonical_variable_overrides":@"true",
        @"enable_canonical_naming_ambiguous_type_prefixing":@"true",@"locale":@"ru_RU"};
    [self performMethod:@"POST" endpoint:@"/graphql/query" params:nil data:form signed:NO extraHeaders:headers completion:completion];
}
- (void)fetchNotes:(void (^)(NSArray *,NSError *))done {
    NSDictionary *vars = @{@"should_fetch_friend_map_user":@YES,@"should_fetch_friend_map_entrypoint":@NO,
        @"should_fetch_comment_info":@NO,@"is_saved_media_on_map_enabled":@NO,@"is_location_likes_v2_enabled":@YES,
        @"request":@{@"include_quicksnap_pog":@NO,@"include_friend_map_pog":@NO,@"inbox_tray_item_ids_on_client":@[]}};
    [self notesRequest:vars create:NO completion:^(NSDictionary *json, NSHTTPURLResponse *response,NSError *error) {
        NSArray *items = [IGNote notesFromJSON:json now:(long long)[[NSDate date] timeIntervalSince1970]];
        done(items,error ?: (items ? nil : [[self class] errorWithKind:@"api_error" message:@"Заметки недоступны"]));
    }];
}
- (void)publishNote:(NSString *)text audience:(NSInteger)audience completion:(void (^)(NSError *))done {
    NSError *failure = [[self class] errorWithKind:@"api_error" message:@"Публикация не подтверждена"];
    if (!text.length || text.length > 60 || (audience != 0 && audience != 1)) { done(failure); return; }
    NSDictionary *vars = @{@"should_fetch_content_note_stack_video_info":@NO,
        @"request":@{@"inbox_tray_item_type":@"note",@"audience":@(audience),
        @"additional_params":@{@"note_create_params":@{@"text":text,@"note_style":@0}}}};
    [self notesRequest:vars create:YES completion:^(NSDictionary *json, NSHTTPURLResponse *response,NSError *error) {
        if (error) { done(error); return; }
        id errors = json[@"errors"];
        if ([json[@"data"] isKindOfClass:[NSDictionary class]] &&
            (!errors || errors == [NSNull null] || ([errors isKindOfClass:[NSArray class]] && ![errors count]))) {
            for (id payload in [json[@"data"] allValues]) {
                if (![payload isKindOfClass:[NSDictionary class]] || ![IGStringValue(payload[@"success"]) boolValue]) continue;
                id item = payload[@"inbox_tray_item"];
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                id note = item[@"note_dict"];
                if ([note isKindOfClass:[NSDictionary class]] && IGStringValue(note[@"note_id"] ?: note[@"id"] ?: item[@"inbox_tray_item_id"]).length) {
                    done(nil); return;
                }
            }
        }
        done(failure);
    }];
}

- (void)fetchNotificationsWithMaxId:(NSString *)maxId
                         completion:(void (^)(NSArray *items, NSString *nextMaxId, NSError *error))completion {
    NSMutableDictionary *params = [@{@"mark_as_seen": @"false"} mutableCopy];
    if ([maxId length] > 0) params[@"max_id"] = maxId;
    [self performMethod:@"GET" endpoint:@"news/inbox/" params:params data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(nil, @"", error); return; }
        NSMutableArray *items = [NSMutableArray array];
        for (NSString *key in @[@"new_stories", @"old_stories"]) {
            id arr = json[key];
            if (![arr isKindOfClass:[NSArray class]]) continue;
            for (id item in (NSArray *)arr) {
                if ([item isKindOfClass:[NSDictionary class]]) {
                    [items addObject:[IGNotificationItem notificationFromJSON:(NSDictionary *)item]];
                }
            }
        }
        NSString *next = IGNextIdString2(json[@"next_max_id"]);
        completion(items, next, nil);
    }];
}

- (void)fetchUserListKind:(NSString *)kind userId:(NSString *)userId maxId:(NSString *)maxId
               completion:(void (^)(NSArray *users, NSString *nextMaxId, NSError *error))completion {
    NSMutableDictionary *params = [@{@"count": @"20"} mutableCopy];
    if ([maxId length] > 0) params[@"max_id"] = maxId;
    NSString *endpoint = [NSString stringWithFormat:@"friendships/%@/%@/", IGPathSegment(userId), kind];
    [self performMethod:@"GET" endpoint:endpoint params:params data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(nil, @"", error); return; }
        NSMutableArray *users = [NSMutableArray array];
        for (id item in [json[@"users"] isKindOfClass:[NSArray class]] ? json[@"users"] : @[]) {
            if ([item isKindOfClass:[NSDictionary class]]) {
                [users addObject:[IGUser userFromJSON:(NSDictionary *)item]];
            }
        }
        NSString *next = IGNextIdString2(json[@"next_max_id"]);
        BOOL myFollowing = [kind isEqualToString:@"following"] && [userId isEqualToString:[IGSession sharedSession].dsUserId];
        NSMutableArray *unknown = [NSMutableArray array];
        for (IGUser *user in users) {
            if (myFollowing) {
                user.followingKnown = YES;
                user.following = YES;
            } else if (!user.followingKnown && user.pk.length) {
                [unknown addObject:user.pk];
            }
        }
        if (!unknown.count) { completion(users, next, nil); return; }
        NSDictionary *fields = @{@"user_ids":[unknown componentsJoinedByString:@","], @"_uuid":[IGSession sharedSession].uuid};
        [self performMethod:@"POST" endpoint:@"friendships/show_many/" params:nil data:fields signed:NO extraHeaders:nil
                 completion:^(NSDictionary *result, NSHTTPURLResponse *http, NSError *lookupError) {
            NSDictionary *states = result[@"friendship_statuses"];
            if (!lookupError && [states isKindOfClass:[NSDictionary class]]) {
                for (IGUser *user in users) {
                    NSDictionary *status = states[user.pk];
                    if (![status isKindOfClass:[NSDictionary class]] || ![status[@"following"] respondsToSelector:@selector(boolValue)]) continue;
                    user.followingKnown = YES;
                    user.following = [status[@"following"] boolValue];
                }
            }
            completion(users, next, nil);
        }];
    }];
}

- (void)fetchFollowersForUserId:(NSString *)userId maxId:(NSString *)maxId
                     completion:(void (^)(NSArray *users, NSString *nextMaxId, NSError *error))completion {
    [self fetchUserListKind:@"followers" userId:userId maxId:maxId completion:completion];
}

- (void)fetchFollowingForUserId:(NSString *)userId maxId:(NSString *)maxId
                     completion:(void (^)(NSArray *users, NSString *nextMaxId, NSError *error))completion {
    [self fetchUserListKind:@"following" userId:userId maxId:maxId completion:completion];
}

- (void)fetchFollowingStateForUserId:(NSString *)userId
                          completion:(void (^)(BOOL following, NSError *error))completion {
    NSString *endpoint = [NSString stringWithFormat:@"friendships/show/%@/", IGPathSegment(userId)];
    [self performMethod:@"GET" endpoint:endpoint params:nil data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        id v = json[@"following"];
        BOOL following = [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
        completion(following, error);
    }];
}

- (void)collectMediasFromObject:(id)object depth:(NSInteger)depth into:(NSMutableArray *)out seen:(NSMutableSet *)seen {
    if (depth > 7 || object == nil || object == [NSNull null]) return;
    if ([object isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)object;
        id mediaObj = dict[@"media"];
        NSDictionary *candidate = [mediaObj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)mediaObj : dict;
        if (candidate[@"image_versions2"] != nil && (candidate[@"pk"] != nil || candidate[@"id"] != nil)) {
            IGMedia *media = [IGMedia mediaFromJSON:candidate];
            if ([media.pk length] > 0 && ![seen containsObject:media.pk]) {
                [seen addObject:media.pk];
                [out addObject:media];
            }
            return;
        }
        for (id child in [dict allValues]) [self collectMediasFromObject:child depth:depth + 1 into:out seen:seen];
    } else if ([object isKindOfClass:[NSArray class]]) {
        for (id child in (NSArray *)object) [self collectMediasFromObject:child depth:depth + 1 into:out seen:seen];
    }
}

- (void)fetchHashtagMedias:(NSString *)tag maxId:(NSString *)maxId
                completion:(void (^)(NSArray *medias, NSString *nextMaxId, NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSString *clean = [tag stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([clean hasPrefix:@"#"]) clean = [clean substringFromIndex:1];
    clean = [clean lowercaseString];
    NSDictionary *data = @{
        @"tab": @"top",
        @"media_recency_filter": @"default",
        @"_uuid": session.uuid,
        @"include_persistent": @"false",
        @"rank_token": [NSString stringWithFormat:@"%@_%@", session.dsUserId ?: @"", session.uuid],
    };
    NSString *endpoint = [NSString stringWithFormat:@"tags/%@/sections/", IGPathSegment(clean)];
    [self performMethod:@"POST" endpoint:endpoint params:nil data:data signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(nil, @"", error); return; }
        NSMutableArray *medias = [NSMutableArray array];
        for (id sectionObj in [json[@"sections"] isKindOfClass:[NSArray class]] ? json[@"sections"] : @[]) {
            if (![sectionObj isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *layout = [sectionObj[@"layout_content"] isKindOfClass:[NSDictionary class]] ? sectionObj[@"layout_content"] : @{};
            NSMutableArray *nodes = [NSMutableArray array];
            id clips = layout[@"one_by_two_item"][@"clips"][@"items"];
            if ([clips isKindOfClass:[NSArray class]]) [nodes addObjectsFromArray:(NSArray *)clips];
            if ([layout[@"fill_items"] isKindOfClass:[NSArray class]]) [nodes addObjectsFromArray:layout[@"fill_items"]];
            if ([layout[@"medias"] isKindOfClass:[NSArray class]]) [nodes addObjectsFromArray:layout[@"medias"]];
            for (id node in nodes) {
                if (![node isKindOfClass:[NSDictionary class]]) continue;
                id mediaObj = node[@"media"];
                if ([mediaObj isKindOfClass:[NSDictionary class]]) {
                    [medias addObject:[IGMedia mediaFromJSON:(NSDictionary *)mediaObj]];
                }
            }
        }
        if ([medias count] == 0) {
            [self collectMediasFromObject:json depth:0 into:medias seen:[NSMutableSet set]];
        }
        completion(medias, @"", nil);
    }];
}

- (void)fetchReelsTrayWithCompletion:(void (^)(NSArray *trayItems, NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSDictionary *data = @{@"reason": @"cold_start", @"_uuid": session.uuid, @"_uid": session.dsUserId ?: @""};
    [self performMethod:@"POST" endpoint:@"feed/reels_tray/" params:nil data:data signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSMutableArray *items = [NSMutableArray array];
        NSMutableArray *priority = [NSMutableArray array], *suggested = [NSMutableArray array];
        for (id item in [json[@"tray"] isKindOfClass:[NSArray class]] ? json[@"tray"] : @[]) {
            if ([item isKindOfClass:[NSDictionary class]]) {
                IGStoryTrayItem *tray = [IGStoryTrayItem trayItemFromJSON:item];
                if ([tray.userPk isEqual:session.dsUserId]) [priority insertObject:tray atIndex:0];
                else if (tray.closeFriends) [priority addObject:tray];
                else if ([IGStringValue(item[@"is_suggested"]) boolValue] || [IGStringValue(item[@"is_recommended"]) boolValue]) [suggested addObject:tray];
                else [items addObject:tray];
            }
        }
        [priority addObjectsFromArray:items];
        [priority addObjectsFromArray:suggested];
        completion(priority, nil);
    }];
}

- (void)fetchHighlightsForUserId:(NSString *)userId
                      completion:(void (^)(NSArray *highlights, NSError *error))completion {
    // Mirrors instagrapi user_highlights_v1: highlights/{id}/highlights_tray/.
    IGSession *session = [IGSession sharedSession];
    NSString *caps = @"[{\"value\": \"119.0,120.0,121.0,122.0,123.0,124.0,125.0,126.0,127.0,128.0,129.0,130.0,131.0,132.0,133.0,134.0,135.0,136.0,137.0,138.0,139.0,140.0,141.0,142.0\", \"name\": \"SUPPORTED_SDK_VERSIONS\"}, {\"value\": \"14\", \"name\": \"FACE_TRACKER_VERSION\"}, {\"value\": \"ETC2_COMPRESSION\", \"name\": \"COMPRESSION\"}, {\"value\": \"gyroscope_enabled\", \"name\": \"gyroscope\"}]";
    NSDictionary *params = @{
        @"supported_capabilities_new": caps,
        @"phone_id": session.phoneId,
        @"battery_level": @80,
        @"panavision_mode": @"",
        @"is_charging": @0,
        @"is_dark_mode": [IGTheme isDarkMode] ? @1 : @0,
        @"will_sound_on": @1,
    };
    NSString *endpoint = [NSString stringWithFormat:@"highlights/%@/highlights_tray/", IGPathSegment(userId)];
    [self performMethod:@"GET" endpoint:endpoint params:params data:nil signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(@[], error); return; }
        NSMutableArray *items = [NSMutableArray array];
        for (id entry in IGArrayValue(json[@"tray"])) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            IGHighlight *hl = [IGHighlight highlightFromJSON:(NSDictionary *)entry];
            if ([hl.highlightId length] > 0) [items addObject:hl];
        }
        completion(items, nil);
    }];
}

- (void)fetchReelItemsForTrayId:(NSString *)trayId
                     completion:(void (^)(NSArray *items, NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSDictionary *data = @{
        @"exclude_media_ids": @"[]",
        @"_uid": session.dsUserId ?: @"",
        @"_uuid": session.uuid,
        @"user_ids": @[trayId ?: @""],
        @"reason": @"on_tap",
        @"source": [trayId hasPrefix:@"highlight:"] ? @"profile" : @"feed_timeline",
    };
    [self performMethod:@"POST" endpoint:@"feed/reels_media/" params:nil data:data signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSMutableArray *items = [NSMutableArray array];
        id reels = json[@"reels"];
        if (![reels respondsToSelector:@selector(count)] || ![reels count]) reels = json[@"reels_media"];
        if (![reels respondsToSelector:@selector(count)] && [json[@"reel"] isKindOfClass:[NSDictionary class]])
            reels = @[json[@"reel"]];
        NSArray *reelList = nil;
        if ([reels isKindOfClass:[NSDictionary class]]) reelList = [(NSDictionary *)reels allValues];
        if ([reels isKindOfClass:[NSArray class]]) reelList = (NSArray *)reels;
        for (id reel in reelList ?: @[]) {
            if (![reel isKindOfClass:[NSDictionary class]]) continue;
            for (id item in [reel[@"items"] isKindOfClass:[NSArray class]] ? reel[@"items"] : @[]) {
                if ([item isKindOfClass:[NSDictionary class]]) {
                    [items addObject:[IGStoryItem storyItemFromJSON:(NSDictionary *)item]];
                }
            }
        }
        completion(items, nil);
    }];
}

#pragma mark - upload / publish / direct media

- (void)uploadPhotoData:(NSData *)jpegData
             completion:(void (^)(NSString *uploadId, NSError *error))completion {
    long long uploadMs = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    NSString *uploadId = [NSString stringWithFormat:@"%lld", uploadMs];
    NSString *uploadName = [NSString stringWithFormat:@"%@_0_%u", uploadId, (unsigned)arc4random()];
    NSDictionary *retryCtx = @{@"num_step_auto_retry": @0, @"num_reupload": @0, @"num_step_manual_retry": @0};
    NSDictionary *compression = @{@"lib_name": @"moz", @"lib_version": @"3.1.m", @"quality": @"80"};
    NSData *retryData = [NSJSONSerialization dataWithJSONObject:retryCtx options:0 error:nil];
    NSData *compData = [NSJSONSerialization dataWithJSONObject:compression options:0 error:nil];
    NSDictionary *ruploadParams = @{
        @"retry_context": [[NSString alloc] initWithData:retryData encoding:NSUTF8StringEncoding] ?: @"{}",
        @"media_type": @"1",
        @"xsharing_user_ids": @"[]",
        @"upload_id": uploadId,
        @"image_compression": [[NSString alloc] initWithData:compData encoding:NSUTF8StringEncoding] ?: @"{}",
    };
    NSData *paramsData = [NSJSONSerialization dataWithJSONObject:ruploadParams options:0 error:nil];
    NSDictionary *headers = @{
        @"X-Instagram-Rupload-Params": [[NSString alloc] initWithData:paramsData encoding:NSUTF8StringEncoding] ?: @"{}",
        @"X_FB_PHOTO_WATERFALL_ID": [[NSUUID UUID] UUIDString],
        @"X-Entity-Type": @"image/jpeg",
        @"Offset": @"0",
        @"X-Entity-Name": uploadName,
        @"X-Entity-Length": [NSString stringWithFormat:@"%lu", (unsigned long)[jpegData length]],
        @"Content-Type": @"application/octet-stream",
    };
    NSString *endpoint = [NSString stringWithFormat:@"/rupload_igphoto/%@", uploadName];
    [self performMethod:@"POST" endpoint:endpoint params:nil data:nil signed:NO extraHeaders:headers
             bodyOverride:nil bodyData:jpegData host:@"i.instagram.com" useTLS:NO
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        completion(error ? nil : uploadId, error);
    }];
}

- (void)publishConfigureWithUploadId:(NSString *)uploadId width:(NSInteger)width height:(NSInteger)height
                             caption:(NSString *)caption attempt:(NSInteger)attempt
                          completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy:MM:dd HH:mm:ss";
    NSString *now = [fmt stringFromDate:[NSDate date]];
    NSDictionary *data = @{
        @"timezone_offset": [session timezoneOffsetString] ?: @"-120",
        @"camera_model": @"SM-G991B",
        @"camera_make": @"samsung",
        @"scene_type": @"?",
        @"nav_chain": @"8rL:self_profile:4,ProfileMediaTabFragment:self_profile:5,UniversalCreationMenuFragment:universal_creation_menu:7,ProfileMediaTabFragment:self_profile:8,MediaCaptureFragment:tabbed_gallery_camera:9,Dd3:photo_filter:10,FollowersShareFragment:metadata_followers_share:11",
        @"date_time_original": now,
        @"date_time_digitalized": now,
        @"creation_logger_session_id": session.clientSessionId ?: @"",
        @"scene_capture_type": @"standard",
        @"software": [NSString stringWithFormat:@"Instagram %@ Android", session.appVersion ?: @"269.0.0.0"],
        @"multi_sharing": @"1",
        @"source_type": @"4",
        @"caption": caption ?: @"",
        @"upload_id": uploadId,
        @"width": @(width),
        @"height": @(height),
        @"device": @{@"model": @"SM-G991B", @"manufacturer": @"samsung"},
        @"usertags": @"\"in\":[]\"",
        @"edits": @{@"crop_original_size": @[@(width), @(height)], @"crop_center": @[@(0.0), @(0.0)], @"crop_zoom": @(1.0)},
        @"extra": @{@"source_width": @(width), @"source_height": @(height)},
        @"location": @"",
        @"_uid": session.dsUserId ?: @"",
        @"_uuid": session.uuid,
    };
    [self performMethod:@"POST" endpoint:@"media/configure/" params:nil data:data signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (!error) { completion(nil); return; }
        if (attempt >= 5 || [error.userInfo[IGErrorKindKey] isEqualToString:@"rate_limited"]) { completion(error); return; }
        NSUInteger generation = self.sessionGeneration;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (generation != weakSelf.sessionGeneration) return;
            [weakSelf publishConfigureWithUploadId:uploadId width:width height:height caption:caption
                                           attempt:attempt + 1 completion:completion];
        });
    }];
}

- (void)publishPhotoData:(NSData *)jpegData width:(NSInteger)width height:(NSInteger)height
                 caption:(NSString *)caption
              completion:(void (^)(NSError *error))inCompletion {
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    void (^completion)(NSError *) = ^(NSError *e) { [UIApplication sharedApplication].idleTimerDisabled = NO; if (inCompletion) inCompletion(e); };
    __weak typeof(self) weakSelf = self;
    [self uploadPhotoData:jpegData completion:^(NSString *uploadId, NSError *error) {
        if (error || [uploadId length] == 0) { completion(error ?: [NSError errorWithDomain:@"insta9" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"upload failed"}]); return; }
        NSUInteger generation = self.sessionGeneration;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (generation != weakSelf.sessionGeneration) return;
            [weakSelf publishConfigureWithUploadId:uploadId width:width height:height caption:caption
                                           attempt:1 completion:completion];
        });
    }];
}

- (void)sendDirectPhotoData:(NSData *)jpegData threadId:(NSString *)threadId
                 completion:(void (^)(NSError *error))inCompletion {
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    void (^completion)(NSError *) = ^(NSError *e) { [UIApplication sharedApplication].idleTimerDisabled = NO; if (inCompletion) inCompletion(e); };
    IGSession *session = [IGSession sharedSession];
    NSString *entity = [NSString stringWithFormat:@"fb_uploader_%lld", (long long)([[NSDate date] timeIntervalSince1970] * 1000.0)];
    NSDictionary *headers = @{
        @"Authorization": [session authorizationHeader] ?: @"",
        @"ig-u-rur": session.igURur ?: @"",
        @"x-mid": session.mid ?: @"",
        @"image_type": @"FILE_ATTACHMENT",
        @"Content-Type": @"image/jpeg",
    };
    NSString *endpoint = [NSString stringWithFormat:@"/messenger_image/%@", entity];
    [self performMethod:@"POST" endpoint:endpoint params:nil data:nil signed:NO extraHeaders:headers
             bodyOverride:nil bodyData:jpegData host:@"rupload.facebook.com" useTLS:NO
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(error); return; }
        NSString *mediaId = IGNextIdString2(json[@"media_id"]);
        if ([mediaId length] == 0) {
            completion([[self class] errorWithKind:@"api_error" message:@"Direct photo upload failed"]);
            return;
        }
        NSString *token = [[NSUUID UUID] UUIDString];
        NSDictionary *data = @{
            @"action": @"send_item",
            @"is_x_transport_forward": @"false",
            @"is_shh_mode": @"0",
            @"thread_ids": [NSString stringWithFormat:@"[%@]", threadId ?: @""],
            @"send_attribution": @"inbox",
            @"client_context": token,
            @"attachment_fbid": mediaId,
            @"device_id": session.androidDeviceId ?: @"",
            @"mutation_token": token,
            @"_uuid": session.uuid,
            @"_uid": session.dsUserId ?: @"",
            @"allow_full_aspect_ratio": @"true",
            @"btt_dual_send": @"false",
            @"is_ae_dual_send": @"false",
            @"offline_threading_id": token,
        };
        [self performMethod:@"POST" endpoint:@"direct_v2/threads/broadcast/photo_attachment/" params:nil data:data signed:NO extraHeaders:nil
                 completion:^(NSDictionary *json2, NSHTTPURLResponse *response2, NSError *error2) {
            completion(error2);
        }];
    }];
}

- (void)shareMediaId:(NSString *)mediaId isVideo:(BOOL)isVideo threadId:(NSString *)threadId
          completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    NSString *token = [[NSUUID UUID] UUIDString];
    NSDictionary *data = @{
        @"action": @"send_item",
        @"is_shh_mode": @"0",
        @"send_attribution": @"feed_timeline",
        @"client_context": token,
        @"media_id": IGStringValue(mediaId),
        @"device_id": session.androidDeviceId ?: @"",
        @"mutation_token": token,
        @"_uuid": session.uuid,
        @"_uid": session.dsUserId ?: @"",
        @"btt_dual_send": @"false",
        @"nav_chain": @"1qT:feed_timeline:1,1qT:feed_timeline:2,1qT:feed_timeline:3,7Az:direct_inbox:4,7Az:direct_inbox:5,5rG:direct_thread:7",
        @"is_ae_dual_send": @"false",
        @"offline_threading_id": token,
        @"thread_ids": [NSString stringWithFormat:@"[%@]", threadId ?: @""],
        @"inventory_source": @"media_or_ad",
    };
    [self performMethod:@"POST" endpoint:@"direct_v2/threads/broadcast/media_share/"
                 params:@{@"media_type": isVideo ? @"video" : @"photo"}
                   data:data signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        completion(error ?: ([json[@"status"] isEqual:@"ok"] ? nil :
            [[self class] errorWithKind:@"api_error" message:@"Отправка не подтверждена"]));
    }];
}


#pragma mark - direct

- (void)fetchDirectInboxWithCompletion:(void (^)(NSArray *threads, NSError *error))completion {
    NSDictionary *params = @{
        @"persistent_badging": @"true",
        @"limit": @"20",
        @"thread_message_limit": @"10",
        @"visual_message_return_type": @"unseen",
    };
    [self performMethod:@"GET" endpoint:@"direct_v2/inbox/" params:params data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSArray *rawThreads = IGArrayValue([json[@"inbox"] isKindOfClass:[NSDictionary class]] ? json[@"inbox"][@"threads"] : nil);
        NSMutableArray *threads = [NSMutableArray array];
        for (id item in rawThreads ?: @[]) {
            if ([item isKindOfClass:[NSDictionary class]]) [threads addObject:[IGDirectThread threadFromJSON:item]];
        }
        completion(threads, nil);
    }];
}

- (void)fetchDirectThread:(NSString *)threadId
               completion:(void (^)(NSArray *messages, NSError *error))completion {
    NSString *endpoint = [NSString stringWithFormat:@"direct_v2/threads/%@/", IGPathSegment(threadId)];
    NSDictionary *params = @{@"visual_message_return_type": @"unseen"};
    [self performMethod:@"GET" endpoint:endpoint params:params data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSArray *rawItems = IGArrayValue([json[@"thread"] isKindOfClass:[NSDictionary class]] ? json[@"thread"][@"items"] : nil);
        NSMutableArray *messages = [NSMutableArray array];
        for (id item in rawItems ?: @[]) {
            if ([item isKindOfClass:[NSDictionary class]]) [messages addObject:[IGDirectMessage messageFromJSON:item]];
        }
        completion([[messages reverseObjectEnumerator] allObjects], nil);
    }];
}

- (void)sendDirectText:(NSString *)text
              threadId:(NSString *)threadId
            completion:(void (^)(NSError *error))completion {
    IGSession *session = [IGSession sharedSession];
    long long nowMs = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    NSString *token = [NSString stringWithFormat:@"%lld%06u", nowMs, (unsigned)[IGSession randomBelow:1000000]];
    NSString *navChain = @"1qT:feed_timeline:1,1qT:feed_timeline:2,1qT:feed_timeline:3,7Az:direct_inbox:4,7Az:direct_inbox:5,5rG:direct_thread:7";
    BOOL numericId = YES;
    for (NSUInteger i = 0; i < [threadId length]; i++) {
        unichar c = [threadId characterAtIndex:i];
        if (c < '0' || c > '9') numericId = NO;
    }
    NSString *threadIdsJson;
    if (numericId && [threadId length] > 0) {
        threadIdsJson = [NSString stringWithFormat:@"[%@]", threadId];
    } else {
        NSData *idsData = [NSJSONSerialization dataWithJSONObject:@[@[threadId ?: @""]] options:0 error:nil];
        threadIdsJson = [[NSString alloc] initWithData:idsData encoding:NSUTF8StringEncoding] ?: @"[]";
    }
    NSDictionary *data = @{
        @"action": @"send_item",
        @"is_x_transport_forward": @"false",
        @"send_silently": @"false",
        @"is_shh_mode": @"0",
        @"send_attribution": @"message_button",
        @"client_context": token,
        @"device_id": session.androidDeviceId,
        @"mutation_token": token,
        @"_uuid": session.uuid,
        @"_uid": session.dsUserId ?: @"",
        @"btt_dual_send": @"false",
        @"nav_chain": navChain,
        @"is_ae_dual_send": @"false",
        @"offline_threading_id": token,
        @"text": text ?: @"",
        @"thread_ids": threadIdsJson,
    };
    [self performMethod:@"POST" endpoint:@"direct_v2/threads/broadcast/text/" params:nil data:data signed:NO
           extraHeaders:@{@"X-IG-Nav-Chain": navChain}
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        completion(error);
    }];
}

@end

