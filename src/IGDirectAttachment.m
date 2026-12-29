#import "IGDirectAttachment.h"

static NSDictionary *Object(id value) {
    if ([value isKindOfClass:[NSArray class]]) value = [value firstObject];
    return [value isKindOfClass:[NSDictionary class]] ? value : @{};
}

static NSString *Text(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static NSString *MediaID(id value) {
    if ([value isKindOfClass:[NSNumber class]]) value = [value stringValue];
    NSString *pk = [[Text(value) componentsSeparatedByString:@"_"] firstObject];
    if (!pk.length || pk.length > 20 || [pk isEqual:@"0"]) return nil;
    return [pk rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location == NSNotFound ? pk : nil;
}

static NSString *MediaURL(id value) {
    NSURL *url = [NSURL URLWithString:Text(value)];
    NSString *host = url.host.lowercaseString;
    if (![url.scheme.lowercaseString isEqual:@"https"] || !host.length || url.user || url.password) return nil;
    for (NSString *suffix in @[@".cdninstagram.com", @".fbcdn.net", @".instagram.com"])
        if ([host hasSuffix:suffix]) return value;
    return nil;
}

// Public Instagram shortcodes represent a base-64 integer, not a playable URL.
static NSString *PostID(NSString *link) {
    NSURL *url = [NSURL URLWithString:link];
    NSString *host = url.host.lowercaseString;
    if (![url.scheme.lowercaseString isEqual:@"https"] ||
        !([host isEqual:@"instagram.com"] || [host hasSuffix:@".instagram.com"])) return nil;
    NSArray *parts = url.pathComponents;
    if (parts.count < 3 || ![@[@"reel", @"reels", @"p", @"tv"] containsObject:parts[1]]) return nil;
    NSString *code = parts[2];
    if (!code.length || code.length > 11) return nil;
    unsigned long long result = 0;
    NSString *alphabet = @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    for (NSUInteger i = 0; i < code.length; i++) {
        NSUInteger digit = [alphabet rangeOfString:[code substringWithRange:NSMakeRange(i, 1)]].location;
        if (digit == NSNotFound || result > (~0ULL >> 6)) return nil;
        result = result * 64 + digit;
    }
    return result ? [NSString stringWithFormat:@"%llu", result] : nil;
}

@implementation IGDirectAttachment

+ (IGMedia *)playableMedia:(NSDictionary *)raw {
    if (!Object(raw).count) return nil;
    IGMedia *media = [IGMedia mediaFromJSON:Object(raw)];
    NSMutableArray *slides = [NSMutableArray array];
    for (IGMedia *child in media.carouselItems) {
        child.imageURL = MediaURL(child.imageURL);
        child.videoURL = MediaURL(child.videoURL);
        if (child.imageURL.length || child.videoURL.length) [slides addObject:child];
    }
    media.carouselItems = slides;
    media.imageURL = MediaURL(media.imageURL);
    media.videoURL = MediaURL(media.videoURL) ?: MediaURL(Object(raw)[@"video_url"]);
    return slides.count || media.imageURL.length || media.videoURL.length ? media : nil;
}

+ (instancetype)fromMessage:(NSDictionary *)raw {
    NSDictionary *visual = Object(raw[@"visual_media"]);
    NSString *type = Text(raw[@"item_type"]);
    if ([type isEqual:@"raven_media"] || raw[@"raven_media"] ||
        (visual.count && ![Text(visual[@"view_mode"]) isEqual:@"permanent"])) return nil;
    NSDictionary *clip = Object(raw[@"clip"]);
    NSDictionary *xma = Object(raw[@"xma_clip"]);
    BOOL reel = clip.count || xma.count || [type isEqual:@"clip"];
    if (!xma.count) xma = Object(raw[@"xma_media_share"]);
    NSDictionary *body = Object(clip[@"clip"]);
    if (!body.count) body = Object(clip[@"media"]);
    if (!body.count) body = clip;
    if (!body.count) body = Object(raw[@"media_share"]);
    if (!body.count) body = Object(visual[@"media"]);
    if (!body.count) body = Object(raw[@"media"]);
    if (!body.count) body = Object(xma[@"media"]);
    if (![Object(body[@"image_versions2"]) count] && Object(body[@"media"]).count) body = Object(body[@"media"]);
    NSString *link = Text(xma[@"target_url"]);
    if (!link.length) link = Text(Object(raw[@"link"])[@"text"]);
    IGDirectAttachment *attachment = [self new];
    attachment.media = [self playableMedia:body];
    attachment.postID = PostID(link);
    if (!attachment.postID && (reel || xma.count || raw[@"media_share"])) {
        attachment.postID = MediaID(body[@"pk"]) ?: MediaID(body[@"id"]) ?: MediaID(body[@"media_id"])
            ?: MediaID(clip[@"media_id"]) ?: MediaID(xma[@"media_id"]) ?: MediaID(raw[@"media_id"]);
        if (!attachment.postID && Text(body[@"code"]).length)
            attachment.postID = PostID([@"https://www.instagram.com/p/" stringByAppendingString:Text(body[@"code"])]);
    }
    if (!attachment.media && !attachment.postID && !xma.count) return nil;
    if (xma.count && !attachment.media.videoURL.length && !attachment.media.carouselItems.count) {
        IGMedia *preview = attachment.media ?: [IGMedia new];
        preview.videoURL = MediaURL(xma[@"video_url"]);
        if ([Text(xma[@"preview_url_mime_type"]).lowercaseString hasPrefix:@"video/"] ||
            [[NSURL URLWithString:Text(xma[@"preview_url"])].pathExtension.lowercaseString isEqual:@"mp4"])
            preview.videoURL = preview.videoURL ?: MediaURL(xma[@"preview_url"]);
        else preview.imageURL = preview.imageURL ?: MediaURL(xma[@"preview_url"]);
        if ([[[NSURL URLWithString:link] pathExtension].lowercaseString isEqual:@"mp4"])
            preview.videoURL = MediaURL(link) ?: preview.videoURL;
        if (preview.imageURL || preview.videoURL) attachment.media = preview;
    }
    if (!attachment.media && !attachment.postID) return nil;
    if (attachment.media.carouselItems.count) attachment.label = @"Альбом";
    else if (reel || [link rangeOfString:@"/reel/"].location != NSNotFound) attachment.label = @"Reels";
    else if (attachment.media.videoURL.length) attachment.label = @"Видео";
    else attachment.label = attachment.postID || raw[@"media_share"] ? @"Публикация" : @"Фото";
    return attachment;
}
@end
