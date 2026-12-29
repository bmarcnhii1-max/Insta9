#import "IGModels.h"

static NSString *IGStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}
static NSDictionary *IGDict(id v) { return [v isKindOfClass:[NSDictionary class]] ? v : @{}; }
static NSArray *IGArr(id v) { return [v isKindOfClass:[NSArray class]] ? v : @[]; }
static NSInteger IGInt(id v) {
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v integerValue];
    if ([v isKindOfClass:[NSString class]]) return [(NSString *)v integerValue];
    return 0;
}
static long long IGLongLong(id v) {
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v longLongValue];
    if ([v isKindOfClass:[NSString class]]) return [(NSString *)v longLongValue];
    return 0;
}

@implementation IGNote
+ (NSArray *)notesFromJSON:(NSDictionary *)json now:(long long)now {
    NSMutableArray *notes = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id payload in IGDict(json[@"data"]).allValues) {
        id items = IGDict(payload)[@"inbox_tray_items"];
        if (![items isKindOfClass:[NSArray class]]) continue;
        for (id raw in items) {
            NSDictionary *item = IGDict(raw), *d = IGDict(item[@"note_dict"]);
            NSString *key = IGStr(d[@"note_id"] ?: d[@"id"] ?: item[@"inbox_tray_item_id"] ?: item[@"id"]);
            NSString *text = IGStr(d[@"text"]);
            long long created = IGLongLong(d[@"created_at"] ?: d[@"1lcreated_at"]);
            long long expires = IGLongLong(d[@"expires_at"] ?: d[@"1lexpires_at"]);
            if (created > 100000000000LL) created /= 1000;
            if (expires > 100000000000LL) expires /= 1000;
            if (!expires) expires = created + 86400;
            if (!text.length || !key.length || expires <= now || [seen containsObject:key]) continue;
            NSDictionary *author = IGDict(d[@"author"]);
            NSString *uid = IGStr(d[@"author_id"] ?: author[@"pk"] ?: author[@"id"]);
            if (!uid.length) continue;
            for (id entry in IGArr(IGDict(item[@"pog_info"])[@"pog_users"])) {
                NSDictionary *u = IGDict(entry);
                if ([IGStr(u[@"id"] ?: u[@"pk"]) isEqual:uid] && !IGStr(author[@"username"]).length) author = u;
            }
            IGNote *note = [IGNote new];
            note.author = [IGUser userFromJSON:author];
            note.author.pk = uid;
            note.text = text;
            note.expires = expires;
            [notes addObject:note];
            [seen addObject:key];
        }
        return notes;
    }
    return nil;
}
@end

@implementation IGUser
+ (instancetype)userFromJSON:(NSDictionary *)json {
    IGUser *u = [[self alloc] init];
    NSDictionary *user = json;
    if (IGDict(json[@"user"]) != nil && [json objectForKey:@"user"] != nil && [IGDict(json[@"user"]) count] > 0) {
        // users/{id}/info wraps the profile in a "user" object.
        if (json[@"pk"] == nil && json[@"username"] == nil) user = json[@"user"];
    }
    u.pk = IGStr(user[@"pk"]);
    if (!u.pk.length || [u.pk isEqual:@"0"]) u.pk = IGStr(user[@"pk_id"]);
    if ([u.pk length] == 0) u.pk = IGStr(user[@"id"]);
    u.username = IGStr(user[@"username"]);
    u.fullName = IGStr(user[@"full_name"]);
    u.profilePicURL = IGStr(user[@"profile_pic_url"]);
    if (!u.profilePicURL.length) u.profilePicURL = IGStr(user[@"profile_pic_url_hd"]);
    if (!u.profilePicURL.length) u.profilePicURL = IGStr(IGDict(user[@"hd_profile_pic_url_info"])[@"url"]);
    u.biography = IGStr(user[@"biography"]);
    u.followerCount = IGInt(user[@"follower_count"]);
    u.followingCount = IGInt(user[@"following_count"]);
    u.mediaCount = IGInt(user[@"media_count"]);
    id friendship = user[@"friendship_status"];
    u.privateProfile = IGInt(user[@"is_private"]) != 0;
    u.outgoingRequest = IGInt(IGDict(friendship)[@"outgoing_request"]) != 0;
    if ([friendship isKindOfClass:[NSDictionary class]]) {
        u.followingKnown = [friendship[@"following"] respondsToSelector:@selector(boolValue)];
        u.following = IGInt([(NSDictionary *)friendship objectForKey:@"following"]) != 0;
    }
    return u;
}
@end

@implementation IGMedia
+ (instancetype)mediaFromJSON:(NSDictionary *)json {
    return [self mediaFromJSON:json includeChildren:YES];
}

+ (instancetype)mediaFromJSON:(NSDictionary *)json includeChildren:(BOOL)includeChildren {
    IGMedia *m = [[self alloc] init];
    NSDictionary *media = json;
    NSDictionary *nested = IGDict(json[@"media_or_ad"]) ;
    if ([nested count] > 0) media = nested;
    nested = IGDict(json[@"media"]);
    if ([nested count] > 0 && json[@"image_versions2"] == nil) media = nested;

    NSString *pk = IGStr(media[@"pk"]);
    if ([pk length] == 0) {
        NSString *mid = IGStr(media[@"id"]);
        pk = [mid componentsSeparatedByString:@"_"][0];
    }
    m.pk = pk;
    m.saved = IGInt(media[@"has_viewer_saved"]) || IGInt(media[@"has_saved"]);
    id privateFlag = IGDict(media[@"user"])[@"is_private"];
    BOOL publicOwner = [privateFlag isKindOfClass:[NSNumber class]] && ![privateFlag boolValue];
    m.canReshare = (publicOwner || (!privateFlag && IGInt(media[@"can_reshare"]))) &&
        ![IGStr(media[@"audience"]) isEqual:@"besties"] && !IGInt(media[@"is_besties"]) &&
        (!media[@"can_repost"] || IGInt(media[@"can_repost"])) &&
        (!media[@"can_reshare"] || IGInt(media[@"can_reshare"]));
    m.code = IGStr(media[@"code"]);
    if (!m.code.length) m.code = IGStr(media[@"shortcode"]);
    m.mediaId = IGStr(media[@"id"]);
    if ([m.mediaId length] == 0 && [pk length] > 0) {
        NSDictionary *owner = IGDict(media[@"user"]);
        NSString *ownerPk = IGStr(owner[@"pk"] ?: owner[@"id"]);
        m.mediaId = [ownerPk length] > 0 ? [NSString stringWithFormat:@"%@_%@", pk, ownerPk] : pk;
    }
    m.userLiked = IGInt(media[@"has_liked"]) != 0;
    NSDictionary *user = IGDict(media[@"user"]);
    m.username = IGStr(user[@"username"]);
    m.userPk = IGStr(user[@"pk"]);
    m.profilePicURL = IGStr(user[@"profile_pic_url"]);
    if ([m.userPk length] == 0) m.userPk = IGStr(user[@"id"]);
    m.caption = IGStr(IGDict(media[@"caption"])[@"text"]);
    m.likeCount = IGInt(media[@"like_count"]);
    m.followingAuthor = IGInt(IGDict(user[@"friendship_status"])[@"following"]);
    m.reposted = IGInt(media[@"has_viewer_reposted"]);
    if (IGStr(media[@"repost_count"]).length) m.repostCount = @(IGInt(media[@"repost_count"]));
    if (IGStr(media[@"reshare_count"]).length) m.shareCount = @(IGInt(media[@"reshare_count"]));
    if (IGStr(media[@"save_count"]).length) m.saveCount = @(IGInt(media[@"save_count"]));
    m.commentCount = IGInt(media[@"comment_count"]);
    m.isVideo = IGInt(media[@"media_type"]) == 2;

    NSArray *candidates = IGArr(IGDict(media[@"image_versions2"])[@"candidates"]);
    NSDictionary *best = nil;
    NSInteger bestWidth = -1;
    for (NSDictionary *c in candidates) {
        if (!IGStr(IGDict(c)[@"url"]).length) continue;
        NSInteger w = IGInt(c[@"width"]);
        if (w <= 1080 && w > bestWidth) { best = c; bestWidth = w; }
    }
    if (!best) {
        for (NSDictionary *c in candidates) {
            if (!IGStr(IGDict(c)[@"url"]).length) continue;
            NSInteger w = IGInt(c[@"width"]);
            if (w > bestWidth) { best = c; bestWidth = w; }
        }
    }
    m.imageURL = IGStr(best[@"url"]);
    m.previewURL = m.imageURL;
    NSInteger previewWidth = 0;
    for (NSDictionary *c in candidates) {
        if (!IGStr(IGDict(c)[@"url"]).length) continue;
        NSInteger w = IGInt(c[@"width"]);
        if (w > 0 && w < bestWidth &&
            (previewWidth < 480 ? w > previewWidth : (w >= 480 && w < previewWidth))) {
            previewWidth = w;
            m.previewURL = IGStr(c[@"url"]);
        }
    }
    m.width = IGInt(best[@"width"]);
    m.height = IGInt(best[@"height"]);

    for (NSDictionary *v in IGArr(media[@"video_versions"])) {
        if (![v isKindOfClass:[NSDictionary class]]) continue;
        if ([IGStr(v[@"url"]) length] == 0) continue;
        m.videoURL = IGStr(v[@"url"]);
        if (IGInt(v[@"type"]) == 101) break;
    }
    if (m.videoURL.length) m.isVideo = YES;
    m.carouselItems = @[];
    if (includeChildren) {
        NSMutableArray *items = [NSMutableArray array];
        for (id raw in IGArr(media[@"carousel_media"])) {
            if (!IGDict(raw).count) continue;
            IGMedia *child = [self mediaFromJSON:raw includeChildren:NO];
            if (child.imageURL.length || child.videoURL.length) [items addObject:child];
        }
        m.carouselItems = items;
        if (items.count) {
            IGMedia *cover = items[0];
            if (cover.imageURL.length) {
                m.imageURL = cover.imageURL;
                m.previewURL = cover.previewURL;
                m.width = cover.width;
                m.height = cover.height;
            }
        }
    }
    return m;
}
@end

@implementation IGDirectThread
+ (NSArray *)shareRecipients:(NSArray *)threads {
    NSMutableArray *result = [NSMutableArray array];
    NSMutableSet *ids = [NSMutableSet set];
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
    for (IGDirectThread *thread in threads) {
        NSString *key = thread.threadId;
        if (!key.length || [key rangeOfCharacterFromSet:invalid].location != NSNotFound) return nil;
        if ([ids containsObject:key]) continue;
        [ids addObject:key];
        [result addObject:thread];
    }
    return result;
}
+ (instancetype)threadFromJSON:(NSDictionary *)json {
    IGDirectThread *t = [[self alloc] init];
    t.threadId = IGStr(json[@"thread_id"]);
    NSMutableArray *names = [NSMutableArray array];
    NSMutableArray *participants = [NSMutableArray array];
    for (NSDictionary *u in IGArr(json[@"users"])) {
        if (!IGDict(u).count) continue;
        IGUser *user = [IGUser userFromJSON:u];
        if (user.username.length) [names addObject:user.username];
        if (user.username.length || user.pk.length) [participants addObject:user];
    }
    t.participants = participants;
    NSString *title = IGStr(json[@"thread_title"]);
    t.title = [title length] > 0 ? title : [names componentsJoinedByString:@", "];
    NSDictionary *last = IGDict(json[@"last_permanent_item"]);
    if ([last count] == 0) last = IGDict(json[@"last_sending_item"]);
    t.lastText = IGStr(last[@"text"]);
    t.lastTimestamp = IGLongLong(last[@"timestamp"]);
    return t;
}
@end

@implementation IGDirectMessage
+ (instancetype)messageFromJSON:(NSDictionary *)json {
    IGDirectMessage *m = [[self alloc] init];
    m.messageId = IGStr(json[@"id"] ?: json[@"item_id"]);
    m.userPk = IGStr(json[@"user_id"] ?: IGDict(json[@"user"])[@"pk"]);
    m.text = IGStr(json[@"text"]);
    m.itemType = IGStr(json[@"item_type"]);
    m.timestamp = IGLongLong(json[@"timestamp"]);
    return m;
}
@end

@implementation IGHighlight
+ (instancetype)highlightFromJSON:(NSDictionary *)json {
    IGHighlight *hl = [[self alloc] init];
    hl.highlightId = IGStr(json[@"id"]);
    hl.title = IGStr(json[@"title"]);
    NSDictionary *cover = IGDict(json[@"cover_media"]);
    for (id source in @[cover[@"cropped_image_version"] ?: @{},
                        json[@"cover_media_cropped_pvp"] ?: @{}, cover,
                        json[@"cover_media_url"] ?: @"", [IGArr(json[@"items"]) firstObject] ?: @{}]) {
        NSDictionary *image = IGDict(source);
        NSString *url = [source isKindOfClass:[NSString class]] ? source : IGStr(image[@"url"]);
        if (!url.length) url = IGStr(image[@"thumbnail_url"]);
        if (!url.length && image.count) url = [IGMedia mediaFromJSON:image].previewURL;
        if (url.length) { hl.coverURL = url; break; }
    }
    return hl;
}
@end

@implementation IGFeedPage
+ (NSString *)nextReelCursor:(NSDictionary *)json current:(NSString *)current {
    NSDictionary *paging = IGDict(json[@"paging_info"]);
    NSString *more = IGStr(paging[@"more_available"]).lowercaseString;
    if (!more.length) more = IGStr(json[@"more_available"]).lowercaseString;
    if ([more isEqual:@"0"] || [more isEqual:@"false"]) return @"";
    for (NSDictionary *page in @[paging,json]) {
        for (NSString *key in @[@"next_max_id",@"max_id",@"next_cursor",@"end_cursor"]) {
            NSString *cursor = IGStr(page[key]);
            if (cursor.length && ![cursor isEqual:current] && ![cursor isEqual:@"0"]) return cursor;
        }
    }
    return @"";
}
@end

@implementation IGComment
+ (instancetype)commentFromJSON:(NSDictionary *)json {
    IGComment *c = [[self alloc] init];
    NSDictionary *user = IGDict(json[@"user"]);
    c.pk = IGStr(json[@"pk"]);
    if ([c.pk length] == 0) c.pk = IGStr(json[@"id"]);
    c.text = IGStr(json[@"text"]);
    c.username = IGStr(user[@"username"]);
    c.userPk = IGStr(user[@"pk"]);
    if ([c.userPk length] == 0) c.userPk = IGStr(user[@"id"]);
    c.profilePicURL = IGStr(user[@"profile_pic_url"]);
    c.likeCount = IGInt(json[@"comment_like_count"]);
    c.hasLiked = IGInt(json[@"has_liked_comment"]) != 0;
    c.createdAt = IGLongLong(json[@"created_at"]);
    return c;
}
@end

@implementation IGNotificationItem
+ (instancetype)notificationFromJSON:(NSDictionary *)json {
    IGNotificationItem *n = [[self alloc] init];
    n.itemId = IGStr(json[@"pk"]);
    if ([n.itemId length] == 0) n.itemId = IGStr(json[@"id"]);
    n.type = IGInt(json[@"type"]);
    n.timestamp = IGLongLong(json[@"created_at"]);
    NSMutableArray *argTexts = [NSMutableArray array];
    NSString *argUsername = @"";
    NSString *argUserPk = @"";
    NSDictionary *args = IGDict(json[@"args"]);
    if (!n.timestamp) n.timestamp = IGLongLong(args[@"timestamp"] ?: json[@"timestamp"]);
    if (n.timestamp > 100000000000LL) n.timestamp /= 1000;
    n.profilePicURL = IGStr(args[@"profile_image"]);
    argUserPk = IGStr(args[@"profile_id"]);
    for (id arg in (args.count ? @[args] : IGArr(json[@"args"]))) {
        if (![arg isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *a = (NSDictionary *)arg;
        NSString *t = IGStr(a[@"text"]);
        if (!t.length) t = IGStr(a[@"rich_text"]);
        if (!t.length) t = IGStr(a[@"full_text"]);
        if ([t length] > 0) [argTexts addObject:t];
        if ([argUsername length] == 0) {
            argUsername = IGStr(a[@"username"]);
            NSDictionary *u = IGDict(a[@"user"]);
            if ([IGStr(u[@"username"]) length] > 0) argUsername = IGStr(u[@"username"]);
            if (!argUserPk.length) argUserPk = IGStr(u[@"pk"] ?: u[@"id"]);
            if (!n.profilePicURL.length) n.profilePicURL = IGStr(u[@"profile_pic_url"]);
        }
    }
    NSString *text = IGStr(json[@"text"]);
    if ([text length] == 0) text = IGStr(json[@"full_text"]);
    if ([argTexts count] > 0) {
        NSString *joined = [argTexts componentsJoinedByString:@" "];
        if ([joined length] > 0) text = joined;
    }
    if (!text.length) text = IGStr(json[@"rich_text"]);
    // Instagram rich text: {visible label|color|style|action|metadata}.
    static NSRegularExpression *markup;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        markup = [NSRegularExpression regularExpressionWithPattern:
            @"\\{([^{}|]+)\\|#?[a-fA-F0-9]{6,8}\\|[0-9]+\\|[^{}|]*\\|[^{}]*\\}"
            options:0 error:NULL];
    });
    n.text = [markup stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0,text.length) withTemplate:@"$1"];
    n.username = argUsername;
    n.userPk = argUserPk;
    id mediaField = args[@"media"] ?: json[@"media"];
    NSDictionary *firstMedia = nil;
    if ([mediaField isKindOfClass:[NSDictionary class]]) firstMedia = (NSDictionary *)mediaField;
    if ([mediaField isKindOfClass:[NSArray class]] && [(NSArray *)mediaField count] > 0) {
        id first = [(NSArray *)mediaField firstObject];
        if ([first isKindOfClass:[NSDictionary class]]) firstMedia = (NSDictionary *)first;
    }
    if (firstMedia) {
        IGMedia *m = [IGMedia mediaFromJSON:firstMedia];
        n.mediaId = m.mediaId;
        n.mediaImageURL = m.imageURL;
        if (!n.mediaImageURL.length) n.mediaImageURL = IGStr(firstMedia[@"image"]);
        if (!n.mediaId.length) n.mediaId = IGStr(firstMedia[@"id"]);
    }
    NSDictionary *user = IGDict(json[@"user"]);
    if ([IGStr(user[@"username"]) length] > 0) n.username = IGStr(user[@"username"]);
    if ([IGStr(user[@"pk"]) length] > 0) n.userPk = IGStr(user[@"pk"]);
    if ([IGStr(user[@"profile_pic_url"]) length] > 0) n.profilePicURL = IGStr(user[@"profile_pic_url"]);
    return n;
}
@end

@implementation IGStoryViewerRow
+ (instancetype)storyViewerFromJSON:(NSDictionary *)row {
    if (!IGDict(row).count) return nil;
    NSDictionary *raw = IGDict(row[@"user"]).count ? row[@"user"] : row;
    IGUser *user = [IGUser userFromJSON:raw];
    if (!user.username.length) return nil;
    IGStoryViewerRow *viewer = [self new];
    viewer.user = user;
    viewer.liked = IGInt(row[@"has_liked"]) || IGInt(raw[@"has_liked"]);
    return viewer;
}
@end

@implementation IGStoryItem
+ (instancetype)storyItemFromJSON:(NSDictionary *)json {
    IGStoryItem *s = [[self alloc] init];
    s.pk = IGStr(json[@"pk"]);
    s.viewerCount = MAX(IGInt(json[@"viewer_count"]), IGInt(json[@"total_viewer_count"]));
    NSDictionary *info = IGDict(json[@"story_comment_info"]);
    NSArray *comments = IGArr(json[@"story_comments"] ?: info[@"comments"] ?: json[@"preview_comments"]);
    NSMutableArray *publicRows = [NSMutableArray array];
    for (id raw in comments) {
        IGComment *comment = [IGComment commentFromJSON:IGDict(raw)];
        if (comment.text.length && comment.username.length) [publicRows addObject:comment];
    }
    s.publicComments = publicRows;
    id allowed = json[@"can_comment"] ?: json[@"can_reply_with_comment"] ?: info[@"can_comment"];
    s.canComment = !IGInt(json[@"comments_disabled"]) && !IGInt(json[@"story_comments_disabled"]) &&
        (allowed ? [IGStr(allowed) boolValue] : YES);
    s.hasAudience = IGStr(json[@"audience"]).length || [json[@"is_besties"] respondsToSelector:@selector(boolValue)];
    s.closeFriends = [IGStr(json[@"audience"]) isEqual:@"besties"] || IGInt(json[@"is_besties"]);
    s.liked = IGInt(json[@"has_liked"]) || IGInt(json[@"has_viewer_liked"]);
    if ([s.pk length] == 0) s.pk = IGStr(json[@"id"]);
    s.isVideo = IGInt(json[@"media_type"]) == 2;
    NSArray *candidates = IGArr(IGDict(json[@"image_versions2"])[@"candidates"]);
    NSDictionary *best = nil;
    NSInteger bestWidth = -1;
    for (NSDictionary *c in candidates) {
        if (![c isKindOfClass:[NSDictionary class]]) continue;
        NSInteger w = IGInt(c[@"width"]);
        if (w <= 1080 && w > bestWidth) { best = c; bestWidth = w; }
    }
    if (!best) {
        for (NSDictionary *c in candidates) {
            if (![c isKindOfClass:[NSDictionary class]]) continue;
            NSInteger w = IGInt(c[@"width"]);
            if (w > bestWidth) { best = c; bestWidth = w; }
        }
    }
    s.imageURL = IGStr(best[@"url"]);
    for (NSDictionary *v in IGArr(json[@"video_versions"])) {
        if (![v isKindOfClass:[NSDictionary class]]) continue;
        if ([IGStr(v[@"url"]) length] == 0) continue;
        s.videoURL = IGStr(v[@"url"]);
        if (IGInt(v[@"type"]) == 101) break;
    }
    return s;
}
@end

@implementation IGStoryTrayItem
+ (instancetype)trayItemFromJSON:(NSDictionary *)json {
    IGStoryTrayItem *t = [[self alloc] init];
    NSDictionary *user = IGDict(json[@"user"]);
    t.trayId = IGStr(json[@"id"]);
    t.closeFriends = IGInt(json[@"has_besties_media"]) || [IGStr(json[@"audience"]) isEqual:@"besties"];
    for (id item in IGArr(json[@"items"]))
        if ([IGStr(IGDict(item)[@"audience"]) isEqual:@"besties"]) t.closeFriends = YES;
    t.userPk = IGStr(user[@"pk"]);
    if ([t.userPk length] == 0) t.userPk = IGStr(user[@"id"]);
    t.username = IGStr(user[@"username"]);
    t.profilePicURL = IGStr(user[@"profile_pic_url"]);
    return t;
}
@end

