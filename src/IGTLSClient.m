#import "IGTLSClient.h"
#import "IGWarp.h"
#import <Security/Security.h>
#import "mbedtls/ssl.h"
#import "mbedtls/entropy.h"
#import "mbedtls/ctr_drbg.h"
#import "mbedtls/error.h"
#import "mbedtls/net_sockets.h"
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <netdb.h>

// Use the device's trust anchors and hostname policy before sending any HTTP data.
static BOOL IGServerTrusted(const mbedtls_ssl_context *ssl, NSString *host) {
    if (!host.length) return NO;
    NSMutableArray *chain = [NSMutableArray array];
    for (const mbedtls_x509_crt *cert = mbedtls_ssl_get_peer_cert(ssl); cert; cert = cert->next) {
        if (!cert->raw.p || !cert->raw.len) return NO;
        NSData *der = [NSData dataWithBytes:cert->raw.p length:cert->raw.len];
        SecCertificateRef item = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)der);
        if (!item) return NO;
        [chain addObject:(__bridge id)item];
        CFRelease(item);
    }
    if (!chain.count) return NO;
    SecPolicyRef policy = SecPolicyCreateSSL(true, (__bridge CFStringRef)host);
    if (!policy) return NO;
    SecTrustRef trust = NULL;
    OSStatus status = SecTrustCreateWithCertificates((__bridge CFArrayRef)chain, policy, &trust);
    CFRelease(policy);
    SecTrustResultType result = kSecTrustResultInvalid;
    BOOL valid = status == errSecSuccess && trust &&
        SecTrustEvaluate(trust, &result) == errSecSuccess &&
        (result == kSecTrustResultProceed || result == kSecTrustResultUnspecified);
    if (trust) CFRelease(trust);
    return valid;
}

static int insta9_entropy_poll(void *data, unsigned char *output, size_t len, size_t *olen) {
    (void)data;
    for (size_t i = 0; i < len; i++) {
        output[i] = (unsigned char)(arc4random() & 0xFF);
    }
    *olen = len;
    return 0;
}

static int insta9_write_all(mbedtls_ssl_context *ssl, const unsigned char *buf, size_t len) {
    size_t sent = 0;
    while (sent < len) {
        int ret = mbedtls_ssl_write(ssl, buf + sent, len - sent);
        if (ret == MBEDTLS_ERR_SSL_WANT_READ || ret == MBEDTLS_ERR_SSL_WANT_WRITE) continue;
        if (ret <= 0) return ret;
        sent += (size_t)ret;
    }
    return 0;
}

static NSData *insta9_decode_chunked(NSData *raw) {
    NSMutableData *out = [NSMutableData data];
    const unsigned char *bytes = (const unsigned char *)[raw bytes];
    NSUInteger len = [raw length];
    NSUInteger pos = 0;
    while (pos < len) {
        NSUInteger lineEnd = pos;
        while (lineEnd + 1 < len && !(bytes[lineEnd] == '\r' && bytes[lineEnd + 1] == '\n')) lineEnd++;
        if (lineEnd + 1 >= len) break;
        NSString *sizeLine = [[NSString alloc] initWithBytes:bytes + pos length:lineEnd - pos encoding:NSASCIIStringEncoding];
        NSString *sizePart = [[sizeLine componentsSeparatedByString:@";"] firstObject];
        long chunkSize = strtol([sizePart UTF8String], NULL, 16);
        pos = lineEnd + 2;
        if (chunkSize <= 0) break;
        if (pos + chunkSize > len) chunkSize = (long)(len - pos);
        [out appendBytes:bytes + pos length:(NSUInteger)chunkSize];
        pos += chunkSize + 2;
    }
    return out;
}

@implementation IGTLSClient

+ (void)sendWithMethod:(NSString *)method
            URLString:(NSString *)urlString
                  headers:(NSDictionary *)headers
                     body:(NSData *)body
               completion:(void (^)(NSInteger status, NSDictionary *respHeaders, NSData *data, NSError *error))completion {
    BOOL viaWarp = IGWarpEnabled();
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSInteger status = 0;
        NSDictionary *respHeaders = @{};
        NSData *respData = nil;
        NSError *error = nil;

        NSString *rest = urlString;
        if ([rest hasPrefix:@"https://"]) rest = [rest substringFromIndex:8];
        NSRange slash = [rest rangeOfString:@"/"];
        NSString *host = slash.location == NSNotFound ? rest : [rest substringToIndex:slash.location];
        NSString *path = slash.location == NSNotFound ? @"/" : [rest substringFromIndex:slash.location];
        // Strip query into path already included; host may carry a port (we only use 443).
        NSRange colon = [host rangeOfString:@":"];
        if (colon.location != NSNotFound) host = [host substringToIndex:colon.location];

        mbedtls_net_context net;
        mbedtls_ssl_context ssl;
        mbedtls_ssl_config conf;
        mbedtls_entropy_context entropy;
        mbedtls_ctr_drbg_context ctr;
        mbedtls_net_init(&net);
        mbedtls_ssl_init(&ssl);
        mbedtls_ssl_config_init(&conf);
        mbedtls_entropy_init(&entropy);
        mbedtls_ctr_drbg_init(&ctr);

        int ret = mbedtls_ctr_drbg_seed(&ctr, mbedtls_entropy_func, &entropy, (const unsigned char *)"insta9", 6);
        if (ret == 0) {
            mbedtls_entropy_add_source(&entropy, insta9_entropy_poll, NULL, 32, MBEDTLS_ENTROPY_SOURCE_STRONG);
            ret = mbedtls_ctr_drbg_seed(&ctr, mbedtls_entropy_func, &entropy, (const unsigned char *)"insta9", 6);
        }
        if (ret == 0) ret = mbedtls_ssl_config_defaults(&conf, MBEDTLS_SSL_IS_CLIENT, MBEDTLS_SSL_TRANSPORT_STREAM, MBEDTLS_SSL_PRESET_DEFAULT);
        if (ret == 0) {
            static const int suites[] = {
                MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384,
                MBEDTLS_TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384,
                MBEDTLS_TLS_DHE_RSA_WITH_AES_256_GCM_SHA384,
                MBEDTLS_TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256,
                MBEDTLS_TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256,
                MBEDTLS_TLS_DHE_RSA_WITH_CHACHA20_POLY1305_SHA256,
                MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256,
                MBEDTLS_TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256,
                MBEDTLS_TLS_DHE_RSA_WITH_AES_128_GCM_SHA256,
                MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_256_CBC_SHA384,
                MBEDTLS_TLS_ECDHE_RSA_WITH_AES_256_CBC_SHA384,
                MBEDTLS_TLS_DHE_RSA_WITH_AES_256_CBC_SHA256,
                MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_128_CBC_SHA256,
                MBEDTLS_TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA256,
                MBEDTLS_TLS_DHE_RSA_WITH_AES_128_CBC_SHA256,
                MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_256_CBC_SHA,
                MBEDTLS_TLS_ECDHE_RSA_WITH_AES_256_CBC_SHA,
                MBEDTLS_TLS_DHE_RSA_WITH_AES_256_CBC_SHA,
                MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_128_CBC_SHA,
                MBEDTLS_TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA,
                MBEDTLS_TLS_DHE_RSA_WITH_AES_128_CBC_SHA,
                MBEDTLS_TLS_RSA_WITH_AES_256_GCM_SHA384,
                MBEDTLS_TLS_RSA_WITH_AES_128_GCM_SHA256,
                MBEDTLS_TLS_RSA_WITH_AES_256_CBC_SHA256,
                MBEDTLS_TLS_RSA_WITH_AES_128_CBC_SHA256,
                MBEDTLS_TLS_RSA_WITH_AES_256_CBC_SHA,
                MBEDTLS_TLS_RSA_WITH_AES_128_CBC_SHA,
                0
            };
            static const int curves[] = {
                MBEDTLS_ECP_DP_CURVE25519,
                MBEDTLS_ECP_DP_SECP256R1,
                MBEDTLS_ECP_DP_SECP384R1,
                MBEDTLS_ECP_DP_SECP521R1,
                MBEDTLS_ECP_DP_NONE
            };
            static const char *alpn_protocols[] = {"http/1.1", NULL};
            mbedtls_ssl_conf_ciphersuites(&conf, suites);
            mbedtls_ssl_conf_curves(&conf, curves);
            mbedtls_ssl_conf_alpn_protocols(&conf, alpn_protocols);
            mbedtls_ssl_conf_authmode(&conf, MBEDTLS_SSL_VERIFY_OPTIONAL);
            mbedtls_ssl_conf_rng(&conf, mbedtls_ctr_drbg_random, &ctr);
            mbedtls_ssl_conf_dbg(&conf, NULL, NULL);
            ret = mbedtls_ssl_setup(&ssl, &conf);
        }
        if (ret == 0) ret = mbedtls_ssl_set_hostname(&ssl, [host UTF8String]);
        if (ret == 0 && (viaWarp || IGWarpEnabled())) {
            net.fd = IGWarpOpen(host);
            if (net.fd < 0) ret = MBEDTLS_ERR_NET_CONNECT_FAILED;
        } else if (ret == 0) ret = mbedtls_net_connect(&net, [host UTF8String], "443", MBEDTLS_NET_PROTO_TCP);
        if (ret == 0) {
            struct timeval tv;
            tv.tv_sec = 30;
            tv.tv_usec = 0;
            setsockopt(net.fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
            setsockopt(net.fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
            mbedtls_ssl_set_bio(&ssl, &net, mbedtls_net_send, mbedtls_net_recv, NULL);
            do {
                ret = mbedtls_ssl_handshake(&ssl);
            } while (ret == MBEDTLS_ERR_SSL_WANT_READ || ret == MBEDTLS_ERR_SSL_WANT_WRITE);
            if (ret == 0 && !IGServerTrusted(&ssl, host)) ret = MBEDTLS_ERR_X509_CERT_VERIFY_FAILED;
        }
        if (ret != 0) {
            char errBuf[128];
            mbedtls_strerror(ret, errBuf, sizeof(errBuf));
            error = [NSError errorWithDomain:@"insta9.tls" code:ret
                                    userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"TLS error %d: %s", ret, errBuf]}];
        } else {
            NSMutableString *head = [NSMutableString stringWithFormat:@"%@ %@ HTTP/1.1\r\nHost: %@\r\n", method ?: @"GET", path, host];
            for (NSString *key in headers ?: @{}) {
                id value = headers[key];
                if ([value isKindOfClass:[NSString class]]) {
                    [head appendFormat:@"%@: %@\r\n", key, value];
                }
            }
            if (body) [head appendFormat:@"Content-Length: %lu\r\n", (unsigned long)[body length]];
            [head appendString:@"Connection: close\r\n\r\n"];
            NSData *headData = [head dataUsingEncoding:NSUTF8StringEncoding];
            ret = insta9_write_all(&ssl, (const unsigned char *)[headData bytes], [headData length]);
            if (ret == 0 && body) ret = insta9_write_all(&ssl, (const unsigned char *)[body bytes], [body length]);
            if (ret != 0) {
                error = [NSError errorWithDomain:@"insta9.tls" code:ret userInfo:@{NSLocalizedDescriptionKey: @"TLS write failed"}];
            } else {
                NSMutableData *raw = [NSMutableData data];
                unsigned char buf[16384];
                while (1) {
                    int n = mbedtls_ssl_read(&ssl, buf, sizeof(buf));
                    if (n == MBEDTLS_ERR_SSL_WANT_READ || n == MBEDTLS_ERR_SSL_WANT_WRITE) continue;
                    if (n == 0 || n == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY || n == MBEDTLS_ERR_NET_CONN_RESET) break;
                    if (n < 0) break;
                    [raw appendBytes:buf length:(NSUInteger)n];
                }
                NSString *rawText = [[NSString alloc] initWithData:raw encoding:NSUTF8StringEncoding];
                NSRange sep = [rawText rangeOfString:@"\r\n\r\n"];
                if (sep.location != NSNotFound) {
                    NSString *headPart = [rawText substringToIndex:sep.location];
                    NSArray *lines = [headPart componentsSeparatedByString:@"\r\n"];
                    NSString *first = [lines firstObject] ?: @"";
                    NSArray *parts = [first componentsSeparatedByString:@" "];
                    if ([parts count] >= 2) status = [parts[1] integerValue];
                    NSMutableDictionary *hdrs = [NSMutableDictionary dictionary];
                    for (NSUInteger i = 1; i < [lines count]; i++) {
                        NSString *line = lines[i];
                        NSRange c = [line rangeOfString:@":"];
                        if (c.location == NSNotFound) continue;
                        NSString *k = [[line substringToIndex:c.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                        NSString *v = [[line substringFromIndex:c.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                        hdrs[k] = v;
                    }
                    respHeaders = hdrs;
                    NSUInteger bodyStart = sep.location + 4;
                    // Byte-accurate body slice (rawText re-encode may alter binary; bodies here are JSON text).
                    NSData *bodyPart = [raw subdataWithRange:NSMakeRange(MIN(bodyStart, [raw length]), [raw length] - MIN(bodyStart, [raw length]))];
                    NSString *te = [[hdrs allKeys] containsObject:@"Transfer-Encoding"] ? hdrs[@"Transfer-Encoding"] : @"";
                    // case-insensitive transfer-encoding key lookup
                    for (NSString *k in [hdrs allKeys]) {
                        if ([k caseInsensitiveCompare:@"Transfer-Encoding"] == NSOrderedSame) te = hdrs[k];
                    }
                    respData = [te rangeOfString:@"chunked" options:NSCaseInsensitiveSearch].location != NSNotFound
                        ? insta9_decode_chunked(bodyPart) : bodyPart;
                } else {
                    respData = raw;
                }
            }
        }

        mbedtls_ssl_close_notify(&ssl);
        mbedtls_ssl_free(&ssl);
        mbedtls_ssl_config_free(&conf);
        mbedtls_ctr_drbg_free(&ctr);
        mbedtls_entropy_free(&entropy);
        mbedtls_net_free(&net);

        dispatch_async(dispatch_get_main_queue(), ^{
            completion(status, respHeaders, respData, error);
        });
    });
}

@end
