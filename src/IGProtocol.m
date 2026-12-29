#import "IGProtocol.h"

@implementation IGProtocol

+ (NSString *)jazoestForPhoneId:(NSString *)phoneId {
    long sum = 0;
    for (NSUInteger i = 0; i < [phoneId length]; i++) {
        sum += [phoneId characterAtIndex:i];
    }
    return [NSString stringWithFormat:@"2%ld", sum];
}

+ (NSString *)quotePlus:(NSString *)value {
    return [self encoded:value spaceToPlus:YES];
}

+ (NSString *)queryEncode:(NSString *)value {
    return [self encoded:value spaceToPlus:NO];
}

+ (NSString *)encoded:(NSString *)value spaceToPlus:(BOOL)spaceToPlus {
    NSData *utf8 = [value dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = [utf8 bytes];
    NSMutableString *out = [NSMutableString stringWithCapacity:[utf8 length]];
    for (NSUInteger i = 0; i < [utf8 length]; i++) {
        unsigned char c = bytes[i];
        BOOL unreserved = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                          (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == '~';
        if (unreserved) {
            [out appendFormat:@"%c", c];
        } else if (spaceToPlus && c == ' ') {
            [out appendString:@"+"];
        } else {
            [out appendFormat:@"%%%02X", c];
        }
    }
    return [NSString stringWithString:out];
}

+ (NSString *)signedBodyForJSON:(NSString *)json {
    return [NSString stringWithFormat:@"signed_body=SIGNATURE.%@", [self quotePlus:json]];
}

+ (NSString *)authorizationHeaderForData:(NSDictionary *)data {
    if ([data count] == 0) return @"";
    NSData *json = [NSJSONSerialization dataWithJSONObject:data options:0 error:nil];
    NSString *b64 = [self base64EncodedStringForData:json];
    if (!b64) return @"";
    return [NSString stringWithFormat:@"Bearer IGT:2:%@", b64];
}

+ (NSDictionary *)parseAuthorizationHeader:(NSString *)header {
    if ([header length] == 0) return @{};
    NSRange colon = [header rangeOfString:@":" options:NSBackwardsSearch];
    if (colon.location == NSNotFound) return @{};
    NSString *b64 = [header substringFromIndex:colon.location + 1];
    NSData *decoded = [self dataFromBase64String:b64];
    if (!decoded) return @{};
    id obj = [NSJSONSerialization JSONObjectWithData:decoded options:0 error:nil];
    return [obj isKindOfClass:[NSDictionary class]] ? obj : @{};
}

+ (void)collectStrings:(id)value depth:(NSInteger)depth into:(NSMutableString *)out {
    if (depth > 5 || value == nil || value == [NSNull null]) return;
    if ([value isKindOfClass:[NSString class]]) {
        [out appendFormat:@" %@ ", [(NSString *)value lowercaseString]];
        return;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        for (id v in [(NSDictionary *)value allValues]) [self collectStrings:v depth:depth + 1 into:out];
        return;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        for (id v in (NSArray *)value) [self collectStrings:v depth:depth + 1 into:out];
    }
}

+ (NSString *)twoFactorIdentifierFromJSON:(id)value {
    if ([value isKindOfClass:[NSDictionary class]]) {
        id v = [(NSDictionary *)value objectForKey:@"two_factor_identifier"];
        if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return v;
        for (id child in [(NSDictionary *)value allValues]) {
            NSString *found = [self twoFactorIdentifierFromJSON:child];
            if ([found length] > 0) return found;
        }
    } else if ([value isKindOfClass:[NSArray class]]) {
        for (id child in (NSArray *)value) {
            NSString *found = [self twoFactorIdentifierFromJSON:child];
            if ([found length] > 0) return found;
        }
    }
    return @"";
}

+ (NSString *)classifyErrorJSON:(NSDictionary *)json httpStatus:(NSInteger)status {
    if (status == 429) return @"rate_limited";
    NSMutableString *text = [NSMutableString string];
    [self collectStrings:json depth:0 into:text];
    if ([text rangeOfString:@"checkpoint"].location != NSNotFound) return @"checkpoint";
    if ([text rangeOfString:@"two_factor"].location != NSNotFound ||
        [text rangeOfString:@"two_step"].location != NSNotFound) return @"two_factor";
    if ([text rangeOfString:@"login_required"].location != NSNotFound) return @"login_required";
    if ([text rangeOfString:@"bad_password"].location != NSNotFound ||
        [text rangeOfString:@"invalid_password"].location != NSNotFound) return @"bad_password";
    if ([text rangeOfString:@"challenge"].location != NSNotFound) return @"challenge";
    if ([text rangeOfString:@"feedback"].location != NSNotFound ||
        [text rangeOfString:@"please_wait"].location != NSNotFound ||
        [text rangeOfString:@"please wait"].location != NSNotFound) return @"rate_limited";
    return @"api_error";
}


+ (NSString *)base64EncodedStringForData:(NSData *)data {
    static const char *table = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const unsigned char *bytes = [data bytes];
    NSUInteger len = [data length];
    NSMutableString *out = [NSMutableString stringWithCapacity:((len + 2) / 3) * 4];
    for (NSUInteger i = 0; i < len; i += 3) {
        NSUInteger remain = len - i;
        unsigned int v = bytes[i] << 16;
        if (remain > 1) v |= bytes[i + 1] << 8;
        if (remain > 2) v |= bytes[i + 2];
        [out appendFormat:@"%c", table[(v >> 18) & 63]];
        [out appendFormat:@"%c", table[(v >> 12) & 63]];
        [out appendFormat:@"%c", remain > 1 ? table[(v >> 6) & 63] : '='];
        [out appendFormat:@"%c", remain > 2 ? table[v & 63] : '='];
    }
    return [NSString stringWithString:out];
}

+ (NSData *)dataFromBase64String:(NSString *)string {
    int table[256];
    for (int i = 0; i < 256; i++) table[i] = -1;
    const char *alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    for (int i = 0; alphabet[i]; i++) table[(unsigned char)alphabet[i]] = i;
    NSMutableData *out = [NSMutableData data];
    unsigned int accumulator = 0;
    int bits = 0;
    for (NSUInteger i = 0; i < [string length]; i++) {
        unichar ch = [string characterAtIndex:i];
        if (ch == '=') break;
        if (ch == ' ' || ch == '\n' || ch == '\r' || ch == '\t') continue;
        if (ch > 255 || table[ch] < 0) return nil;
        accumulator = (accumulator << 6) | (unsigned int)table[ch];
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            unsigned char byte = (unsigned char)(accumulator >> bits);
            [out appendBytes:&byte length:1];
        }
    }
    return [NSData dataWithData:out];
}

@end
