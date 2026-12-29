#import <Foundation/Foundation.h>

/// Stateless helpers mirroring instagrapi's pure functions.
/// Behavior is locked by tests/spec_tests.py (tools/igproto.py is the oracle).
@interface IGProtocol : NSObject

/// "2" + decimal sum of UTF-16 code units of phoneId (matches instagrapi
/// generate_jazoest for ASCII device ids).
+ (NSString *)jazoestForPhoneId:(NSString *)phoneId;

/// urllib.parse.quote_plus equivalent: unreserved kept, space -> '+', rest %XX.
+ (NSString *)quotePlus:(NSString *)value;

/// Current instagrapi format: "signed_body=SIGNATURE." + quote_plus(json).
+ (NSString *)signedBodyForJSON:(NSString *)json;

/// Bearer IGT:2:<base64 compact JSON>. Empty string for empty data.
+ (NSString *)authorizationHeaderForData:(NSDictionary *)data;

+ (NSDictionary *)parseAuthorizationHeader:(NSString *)header;

/// Kinds: rate_limited, checkpoint, two_factor, login_required,
/// bad_password, challenge, api_error.
+ (NSString *)classifyErrorJSON:(NSDictionary *)json httpStatus:(NSInteger)status;

+ (NSString *)twoFactorIdentifierFromJSON:(id)json;

/// NSData base64 helpers (the NS_ENUM options variants are iOS 7+).
+ (NSString *)base64EncodedStringForData:(NSData *)data;
+ (NSData *)dataFromBase64String:(NSString *)string;

/// Percent-encode everything except [A-Za-z0-9-._~] (query values).
+ (NSString *)queryEncode:(NSString *)value;

@end
