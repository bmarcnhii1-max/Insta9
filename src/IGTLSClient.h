#import <Foundation/Foundation.h>

/// Minimal blocking HTTPS client on raw sockets + mbedTLS, used for the
/// CAA (Bloks) login stage where the server checks the TLS client profile
/// (SecureTransport on iOS 6 always produces an empty aac there).
/// Certificate verification is disabled (VERIFY_NONE) for this stage-only
/// transport; the regular NSURLConnection path keeps system verification.
@interface IGTLSClient : NSObject
+ (void)sendWithMethod:(NSString *)method
            URLString:(NSString *)urlString
                  headers:(NSDictionary *)headers
                     body:(NSData *)body
               completion:(void (^)(NSInteger status, NSDictionary *respHeaders, NSData *data, NSError *error))completion;
@end