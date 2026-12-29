// SPDX-License-Identifier: GPL-3.0-only
#import "IGWarp.h"
#include <arpa/inet.h>
#include <unistd.h>
#include "mbedtls/ssl.h"
#include "mbedtls/net_sockets.h"
#include "mbedtls/ctr_drbg.h"
#include "mbedtls/entropy.h"

extern BOOL IGServerTrusted(const mbedtls_ssl_context *, NSString *);
static NSMutableDictionary *links;
static NSMutableArray *order;
static uint16_t port;

static BOOL output(int client, const void *bytes, size_t length) {
    const char *p = bytes;
    while (length) {
        ssize_t n = send(client,p,length,0);
        if (n <= 0) return NO;
        length -= n;
        p += n;
    }
    return YES;
}

// Forward only a single range, never local cookies or authentication headers.
static void relay(int client, NSURL *url, NSString *verb, NSString *range) {
    mbedtls_net_context net;
    net.fd = IGWarpOpen(url.host);
    if (net.fd < 0) return;
    mbedtls_ssl_context ssl;
    mbedtls_ssl_config cfg;
    mbedtls_entropy_context entropy;
    mbedtls_ctr_drbg_context rng;
    mbedtls_ssl_init(&ssl);
    mbedtls_ssl_config_init(&cfg);
    mbedtls_entropy_init(&entropy);
    mbedtls_ctr_drbg_init(&rng);
    do {
        if (mbedtls_ctr_drbg_seed(&rng,mbedtls_entropy_func,&entropy,NULL,0) ||
            mbedtls_ssl_config_defaults(&cfg,MBEDTLS_SSL_IS_CLIENT,MBEDTLS_SSL_TRANSPORT_STREAM,MBEDTLS_SSL_PRESET_DEFAULT)) break;
        mbedtls_ssl_conf_authmode(&cfg,MBEDTLS_SSL_VERIFY_OPTIONAL);
        mbedtls_ssl_conf_rng(&cfg,mbedtls_ctr_drbg_random,&rng);
        if (mbedtls_ssl_setup(&ssl,&cfg) || mbedtls_ssl_set_hostname(&ssl,url.host.UTF8String)) break;
        mbedtls_ssl_set_bio(&ssl,&net,mbedtls_net_send,mbedtls_net_recv,NULL);
        if (mbedtls_ssl_handshake(&ssl) || !IGServerTrusted(&ssl,url.host)) break;
        NSRange slash = [url.absoluteString rangeOfString:@"/" options:0 range:NSMakeRange(8,url.absoluteString.length-8)];
        if (slash.location == NSNotFound) break;
        NSString *path = [url.absoluteString substringFromIndex:slash.location];
        NSString *request = [NSString stringWithFormat:@"%@ %@ HTTP/1.1\r\nHost: %@\r\n%@Connection: close\r\n\r\n",verb,path,url.host,range];
        NSData *data = [request dataUsingEncoding:NSUTF8StringEncoding];
        if (mbedtls_ssl_write(&ssl,data.bytes,data.length) != (int)data.length) break;
        NSMutableData *head = [NSMutableData data];
        unsigned char buf[8192];
        while (IGWarpEnabled()) {
            int n = mbedtls_ssl_read(&ssl,buf,sizeof(buf));
            if (n <= 0) break;
            if (!head) { if (!output(client,buf,n)) break; continue; }
            [head appendBytes:buf length:n];
            if (head.length > 32768) break;
            NSRange end = [head rangeOfData:[NSData dataWithBytes:"\r\n\r\n" length:4] options:0 range:NSMakeRange(0,head.length)];
            if (end.location == NSNotFound) continue;
            NSString *headers = [[NSString alloc] initWithBytes:head.bytes length:end.location encoding:NSISOLatin1StringEncoding];
            NSArray *lines = [headers componentsSeparatedByString:@"\r\n"];
            NSString *first = lines.firstObject;
            if (![first hasPrefix:@"HTTP/1.1 200 "] && ![first hasPrefix:@"HTTP/1.1 206 "]) break;
            NSMutableString *reply = [NSMutableString stringWithFormat:@"%@\r\nConnection: close\r\nCache-Control: no-store\r\n",first];
            for (NSString *line in lines) {
                NSString *key = [[line componentsSeparatedByString:@":"].firstObject lowercaseString];
                if ([@[@"content-length",@"content-type",@"content-range",@"accept-ranges",@"transfer-encoding"] containsObject:key])
                    [reply appendFormat:@"%@\r\n",line];
            }
            [reply appendString:@"\r\n"];
            NSData *prefix = [reply dataUsingEncoding:NSISOLatin1StringEncoding];
            if (!output(client,prefix.bytes,prefix.length) ||
                !output(client,(const char *)head.bytes+NSMaxRange(end),head.length-NSMaxRange(end))) break;
            head = nil;
        }
    } while (0);
    mbedtls_ssl_free(&ssl);
    mbedtls_ssl_config_free(&cfg);
    mbedtls_ctr_drbg_free(&rng);
    mbedtls_entropy_free(&entropy);
    mbedtls_net_free(&net);
}

static void serve(int fd) {
    struct timeval timeout = {5,0};
    int one = 1;
    if (setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one)) ||
        setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout)) ||
        setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout))) return;
    char bytes[8193] = {0};
    size_t used = 0;
    while (!strstr(bytes,"\r\n\r\n")) {
        ssize_t n = recv(fd,bytes+used,sizeof(bytes)-1-used,0);
        if (n <= 0) return;
        used += n;
    }
    NSArray *lines = [[NSString stringWithUTF8String:bytes] componentsSeparatedByString:@"\r\n"];
    NSArray *parts = [lines.firstObject componentsSeparatedByString:@" "];
    if (parts.count != 3 || ![@[@"GET",@"HEAD"] containsObject:parts[0]]) return;
    NSURL *source;
    @synchronized (links) { source = links[parts[1]]; }
    if (!source || !IGWarpEnabled()) return;
    NSString *range = @"";
    for (NSString *line in lines) {
        if (!line.length) break;
        if ([line.lowercaseString rangeOfString:@"^range: bytes=[0-9]+-[0-9]*$" options:NSRegularExpressionSearch].location == 0)
            range = [line stringByAppendingString:@"\r\n"];
    }
    relay(fd,source,parts[0],range);
}

static void listenLocal(void) {
    int sock = socket(AF_INET,SOCK_STREAM,0);
    if (sock < 0) return;
    struct sockaddr_in addr = {.sin_len=sizeof(addr),.sin_family=AF_INET,.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
    socklen_t len = sizeof(addr);
    if (bind(sock,(struct sockaddr *)&addr,len) || listen(sock,12) || getsockname(sock,(struct sockaddr *)&addr,&len)) {
        close(sock); return;
    }
    port = ntohs(addr.sin_port);
    links = [NSMutableDictionary dictionary];
    order = [NSMutableArray array];
    NSOperationQueue *workers = [NSOperationQueue new];
    workers.maxConcurrentOperationCount = 5;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0), ^{
        for (;;) {
            int fd = accept(sock,NULL,NULL);
            if (fd < 0) { if (errno == EINTR) continue; break; }
            if (!IGWarpEnabled() || workers.operationCount >= 16) { close(fd); continue; }
            [workers addOperationWithBlock:^{ @autoreleasepool { serve(fd); close(fd); } }];
        }
        close(sock);
    });
}

NSURL *IGWarpMediaURL(NSURL *source) {
    if (!IGWarpEnabled() || source.isFileURL) return source;
    if (![source.scheme.lowercaseString isEqual:@"https"] || !source.host.length || source.user || source.password ||
        source.fragment || (source.port && source.port.intValue != 443)) return nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ listenLocal(); });
    if (!port) return nil;
    NSString *key = [@"/" stringByAppendingString:[[NSUUID UUID] UUIDString]];
    @synchronized (links) {
        if (order.count >= 256) {
            [links removeObjectForKey:order.firstObject];
            [order removeObjectAtIndex:0];
        }
        links[key] = source;
        [order addObject:key];
    }
    return [NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%u%@",port,key]];
}
