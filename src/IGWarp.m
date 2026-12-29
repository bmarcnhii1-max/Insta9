// SPDX-License-Identifier: GPL-3.0-only
#import "IGWarp.h"
#import <Security/Security.h>
#include "shiro_core.h"
#include "shiro_store.h"
#include "shiro_https.h"
#include "shiro_bytes.h"
#include <netdb.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <unistd.h>

static NSString *const preference = @"IGWarpRequested";
static shiro_core *core;
static NSString *status;
static BOOL attempted;

static dispatch_queue_t control(void) {
    static dispatch_once_t once;
    static dispatch_queue_t queue;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("local.insta9.warp", DISPATCH_QUEUE_SERIAL); });
    return queue;
}
BOOL IGWarpEnabled(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:preference];
}
static void report(NSString *message) {
    @synchronized (preference) { status = message; }
}
NSString *IGWarpStatus(void) {
    if (!IGWarpEnabled()) return @"Выключено";
    @synchronized (preference) { return status ?: @"Ожидание"; }
}
static BOOL registerDevice(shiro_warp_identity *identity) {
    NSString *path = [[NSBundle mainBundle] pathForResource:@"shiro-roots" ofType:@"pem"];
    NSData *roots = path ? [NSData dataWithContentsOfFile:path] : nil;
    if (!roots.length) return NO;
    char install[SHIRO_WARP_INSTALL_ID_LEN + 1] = {0};
    const char alphabet[] = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
    for (int i=0; i<SHIRO_WARP_INSTALL_ID_LEN; i++) install[i] = alphabet[arc4random_uniform(62)];
    NSDateFormatter *date = [NSDateFormatter new];
    date.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    date.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    date.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss.SSS'Z'";
    NSString *now = [date stringFromDate:[NSDate date]];
    uint8_t publicKey[32], secret[32] = {0};
    char body[1024];
    size_t length = 0;
    const char *headers[] = {"Content-Type: application/json; charset=UTF-8", "CF-Client-Version: a-6.38-4471", NULL};
    shiro_https_request request = {.host="api.devices.cloudflare.com", .port=443, .path="/v0a4471/reg",
        .headers=headers, .roots_pem=roots.bytes, .roots_len=roots.length, .timeout_ms=15000};
    shiro_https_response response = {0};
    BOOL success = NO;
    if (shiro_warp_generate_key(secret,publicKey) == SHIRO_OK &&
        shiro_warp_registration_body(publicKey,install,now.UTF8String,body,sizeof(body),&length) == SHIRO_OK &&
        IGWarpEnabled()) {
        request.body = (const uint8_t *)body;
        request.body_len = length;
        success = shiro_https_post(&request,&response) == SHIRO_OK && response.status/100 == 2 &&
            shiro_warp_parse_registration((const char *)response.body,response.body_len,secret,identity) == SHIRO_OK;
        shiro_https_response_free(&response);
    }
    shiro_wipe(secret,sizeof(secret));
    return success;
}

static BOOL loadIdentity(shiro_warp_identity *identity, BOOL allowRegistration) {
    NSMutableDictionary *query = [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService:@"local.insta9.warp", (__bridge id)kSecAttrAccount:@"device",
        (__bridge id)kSecReturnData:@YES} mutableCopy];
    CFTypeRef value = NULL;
    OSStatus rc = SecItemCopyMatching((__bridge CFDictionaryRef)query,&value);
    if (rc == errSecSuccess) {
        NSData *data = CFBridgingRelease(value);
        return shiro_store_unpack(data.bytes,data.length,identity) == SHIRO_OK;
    }
    if (rc != errSecItemNotFound || !allowRegistration) return NO;
    report(@"Регистрация…");
    if (!registerDevice(identity)) return NO;
    NSMutableData *data = [NSMutableData dataWithLength:SHIRO_STORE_LEN];
    size_t size = 0;
    if (shiro_store_pack(identity,data.mutableBytes,data.length,&size) != SHIRO_OK) return NO;
    [query removeObjectForKey:(__bridge id)kSecReturnData];
    query[(__bridge id)kSecValueData] = data;
    query[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
    rc = SecItemAdd((__bridge CFDictionaryRef)query,NULL);
    shiro_wipe(data.mutableBytes,data.length);
    return rc == errSecSuccess;
}

// Only the control queue owns the core. No system interface or route changes.
static BOOL start(BOOL allowRegistration) {
    if (!IGWarpEnabled()) return NO;
    if (core && shiro_core_state(core) == SHIRO_UP) return YES;
    if (attempted) { report(@"Нет связи"); return NO; }
    attempted = YES;
    shiro_warp_identity identity = {0};
    if (loadIdentity(&identity,allowRegistration)) {
        report(@"Подключение…");
        for (size_t i=0; i<identity.port_count && i<2 && IGWarpEnabled(); i++) {
            if (shiro_core_start(&core,&identity,identity.endpoint_ip,identity.ports[i],NULL) != SHIRO_OK) continue;
            for (int n=0; n<100 && IGWarpEnabled() && shiro_core_state(core)==SHIRO_HANDSHAKING; n++) usleep(100000);
            if (IGWarpEnabled() && shiro_core_state(core)==SHIRO_UP) break;
            shiro_core_stop(core);
            core = NULL;
        }
        report(core ? @"Подключено" : @"Нет связи");
    } else report(@"Ошибка профиля WARP");
    shiro_wipe(&identity,sizeof(identity));
    return core != NULL;
}
void IGWarpSetEnabled(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:preference];
    report(enabled ? @"Подключение…" : @"Выключено");
    dispatch_async(control(), ^{
        if (core) shiro_core_stop(core);
        core = NULL;
        attempted = NO;
        if (enabled && IGWarpEnabled()) start(YES);
    });
}
int IGWarpOpen(NSString *host) {
    if (!host.length || !IGWarpEnabled()) return -1;
    struct addrinfo hints = {0}, *list = NULL;
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(host.UTF8String,NULL,&hints,&list) || !list) return -1;
    uint32_t ip = ntohl(((struct sockaddr_in *)list->ai_addr)->sin_addr.s_addr);
    freeaddrinfo(list);
    __block int fd = -1;
    dispatch_sync(control(), ^{
        if (start(NO) && IGWarpEnabled() && shiro_core_open(core,ip,443,8000,&fd) != SHIRO_OK) fd = -1;
    });
    if (fd >= 0) {
        int flags = fcntl(fd,F_GETFL);
        int yes = 1;
        struct timeval tv = {25,0};
        if (!IGWarpEnabled() || flags < 0 || fcntl(fd,F_SETFL,flags & ~O_NONBLOCK) < 0 ||
            setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof(yes)) ||
            setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&tv,sizeof(tv)) ||
            setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&tv,sizeof(tv))) { close(fd); return -1; }
    }
    return fd;
}
