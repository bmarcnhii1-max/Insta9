#import "IGDirectExtras.h"
#import "IGSession.h"
#import "IGProtocol.h"

typedef void (^IGChatResponse)(NSDictionary *, NSHTTPURLResponse *, NSError *);
@interface IGAPIClient (IGDirectTransport)
- (NSDictionary *)baseHeaders;
- (void)performMethod:(NSString *)method endpoint:(NSString *)endpoint params:(NSDictionary *)params
                 data:(NSDictionary *)data signed:(BOOL)sign extraHeaders:(NSDictionary *)headers
           completion:(IGChatResponse)done;
- (void)performMethod:(NSString *)method endpoint:(NSString *)endpoint params:(NSDictionary *)params
                 data:(NSDictionary *)data signed:(BOOL)sign extraHeaders:(NSDictionary *)headers
         bodyOverride:(NSString *)body bodyData:(NSData *)bytes host:(NSString *)host useTLS:(BOOL)tls
           completion:(IGChatResponse)done;
@end

static NSDictionary *Dict(id v) { return [v isKindOfClass:[NSDictionary class]] ? v : @{}; }
static NSArray *List(id v) { return [v isKindOfClass:[NSArray class]] ? v : @[]; }
static NSString *Str(id v) {
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    return [v isKindOfClass:[NSString class]] ? v : @"";
}
static NSString *JSON(id v) {
    return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:v options:0 error:nil]
                                encoding:NSUTF8StringEncoding];
}
static NSError *DirectError(void) {
    return [NSError errorWithDomain:IGAPIDomain code:1 userInfo:@{IGErrorKindKey:@"api_error",
        NSLocalizedDescriptionKey:@"Не удалось выполнить действие в Direct"}];
}
static NSString *Token(void) {
    return [NSString stringWithFormat:@"%lld%06u", (long long)([[NSDate date] timeIntervalSince1970]*1000),
            (unsigned)[IGSession randomBelow:1000000]];
}
// Direct IDs can exceed 128 bits. Keep decimal digits intact in numeric JSON arrays.
static NSString *NumericThreads(NSString *thread) {
    if (!thread.length || [thread rangeOfCharacterFromSet:
        [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location != NSNotFound)
        return nil;
    return [NSString stringWithFormat:@"[%@]",thread];
}
static NSString *Preview(NSDictionary *raw) {
    NSString *text = Str(raw[@"text"]);
    if (text.length) return text;
    if (Dict(raw[@"voice_media"]).count) return @"Голосовое сообщение";
    NSString *type = Str(raw[@"item_type"]);
    return type.length ? [NSString stringWithFormat:@"[%@]", type] : @"Сообщение";
}

@implementation IGChatItem
+ (instancetype)chatItem:(NSDictionary *)raw viewer:(NSString *)viewer {
    IGChatItem *item = (IGChatItem *)[self messageFromJSON:raw];
    if (Str(raw[@"item_id"]).length) item.messageId = Str(raw[@"item_id"]);
    item.context = Str(raw[@"client_context"]);
    NSDictionary *voice = Dict(raw[@"voice_media"]);
    NSDictionary *visual = Dict(raw[@"visual_media"]);
    NSDictionary *media = Dict(raw[@"media"]);
    if ([Str(visual[@"view_mode"]) isEqualToString:@"permanent"]) media = Dict(visual[@"media"]);
    NSString *url = Str(Dict(Dict(voice[@"media"])[@"audio"])[@"audio_src"]);
    if (!url.length) url = Str(Dict(media[@"audio"])[@"audio_src"]);
    item.attachment = [IGDirectAttachment fromMessage:raw];
    if ([item.itemType isEqual:@"profile"] && Dict(raw[@"profile"]).count) {
        IGUser *profile = [IGUser userFromJSON:raw[@"profile"]];
        if (profile.pk.length || profile.username.length) item.sharedProfile = profile;
    }
    NSURL *candidate = [NSURL URLWithString:url];
    if ([candidate.scheme.lowercaseString isEqualToString:@"https"] && candidate.host.length)
        item.playURL = candidate;
    NSMutableString *label = [NSMutableString string];
    NSDictionary *quoted = Dict(raw[@"replied_to_message"]);
    if (quoted.count) [label appendFormat:@"↪ %@\n", Preview(quoted)];
    if (item.sharedProfile) [label appendFormat:@"Профиль %@  ›", item.sharedProfile.username ?: @""];
    else if (item.attachment) [label appendFormat:@"%@  ·  Открыть ›", item.attachment.label];
    else [label appendString:item.playURL ? @"▶ Голосовое сообщение" : Preview(raw)];
    NSDictionary *reactions = Dict(raw[@"reactions"]);
    NSArray *emoji = List(reactions[@"emojis"]);
    NSArray *entries = emoji.count ? emoji : List(reactions[@"likes"]);
    if (entries.count) [label appendString:@"\n"];
    for (id value in entries) {
        NSDictionary *entry = Dict(value);
        NSString *symbol = emoji.count ? Str(entry[@"emoji"]) : @"❤️";
        [label appendString:symbol];
        if ([viewer isEqualToString:Str(entry[@"sender_id"] ?: entry[@"user_id"])]) item.ownEmoji = symbol;
    }
    item.displayText = label;
    return item;
}
@end

@implementation IGAPIClient (IGDirectExtras)
- (void)createGroup:(NSArray *)users title:(NSString *)title completion:(void (^)(NSString *,NSError *))done {
    IGSession *session = [IGSession sharedSession];
    NSMutableArray *ids = [NSMutableArray array];
    for (IGUser *user in users) {
        if (!NumericThreads(user.pk) || [user.pk isEqual:session.dsUserId] || [ids containsObject:user.pk]) {
            done(nil,DirectError()); return;
        }
        [ids addObject:user.pk];
    }
    if (ids.count < 2 || !session.dsUserId.length) { done(nil,DirectError()); return; }
    NSDictionary *data = @{@"_uuid":session.uuid, @"_uid":session.dsUserId, @"client_context":Token(),
        @"is_partnership_folder":@"false", @"thread_title":title ?: @"",
        @"recipient_users":[NSString stringWithFormat:@"[%@]",[ids componentsJoinedByString:@","]]};
    [self performMethod:@"POST" endpoint:@"direct_v2/create_group_thread/" params:nil data:data signed:YES extraHeaders:nil
        completion:^(NSDictionary *json,NSHTTPURLResponse *response,NSError *error) {
        NSString *thread = Str(json[@"thread_id"] ?: Dict(json[@"thread"])[@"thread_id"]);
        done(thread,error ?: (thread.length ? nil : DirectError()));
    }];
}

- (void)directInboxCursor:(NSString *)cursor completion:(void (^)(NSArray *, NSSet *, NSString *, NSError *))done {
    NSMutableDictionary *params = [@{@"persistent_badging":@"true", @"limit":@"20", @"thread_message_limit":@"1",
                             @"visual_message_return_type":@"unseen"} mutableCopy];
    if (cursor.length) {
        params[@"cursor"] = cursor;
        params[@"direction"] = @"older";
        params[@"fetch_reason"] = @"page_scroll";
    }
    [self performMethod:@"GET" endpoint:@"direct_v2/inbox/" params:params data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        NSDictionary *inbox = Dict(json[@"inbox"]);
        id rows = inbox[@"threads"];
        if (error || ![rows isKindOfClass:[NSArray class]]) { done(nil,nil,nil,error ?: DirectError()); return; }
        NSMutableArray *threads = [NSMutableArray array];
        NSMutableSet *unread = [NSMutableSet set];
        for (id row in rows) {
            NSDictionary *raw = Dict(row);
            IGDirectThread *t = [IGDirectThread threadFromJSON:raw];
            if (!t.threadId.length) continue;
            NSDictionary *last = Dict(raw[@"last_permanent_item"]);
            if (!last.count) last = Dict([List(raw[@"items"]) lastObject]);
            if (!t.lastText.length && last.count) t.lastText = Preview(last);
            [threads addObject:t];
            NSString *viewer = [IGSession sharedSession].dsUserId ?: @"";
            NSDictionary *receipt = Dict(Dict(raw[@"last_seen_at"])[viewer]);
            long long seen = [Str(receipt[@"timestamp"]) longLongValue];
            long long sent = [Str(last[@"timestamp"]) longLongValue];
            BOOL pending = seen && sent ? sent > seen : [Str(raw[@"read_state"]) integerValue] == 1;
            if (pending && ![viewer isEqualToString:Str(last[@"user_id"])])
                [unread addObject:t.threadId];
        }
        NSString *next = Str(inbox[@"oldest_cursor"]);
        if ([next isEqual:cursor] || [next isEqual:@"0"] ||
            (inbox[@"has_older"] && ![Str(inbox[@"has_older"]) boolValue])) next = nil;
        done(threads, unread, next, nil);
    }];
}

- (void)directItems:(NSString *)thread completion:(void (^)(NSArray *, NSError *))done {
    NSString *path = [NSString stringWithFormat:@"direct_v2/threads/%@/", [IGProtocol queryEncode:thread]];
    [self performMethod:@"GET" endpoint:path params:@{@"visual_message_return_type":@"unseen"}
                   data:nil signed:NO extraHeaders:nil completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        NSDictionary *raw = Dict(json[@"thread"]);
        if (error || ![raw[@"items"] isKindOfClass:[NSArray class]]) { done(nil,error ?: DirectError()); return; }
        NSString *viewer = [IGSession sharedSession].dsUserId;
        NSDictionary *seen = Dict(raw[@"last_seen_at"]);
        long long peer = 0;
        for (NSString *uid in seen) {
            long long stamp = [Str(Dict(seen[uid])[@"timestamp"]) longLongValue];
            if (![uid isEqualToString:viewer]) peer = MAX(peer, stamp);
        }
        NSMutableArray *items = [NSMutableArray array];
        NSMutableDictionary *avatars = [NSMutableDictionary dictionary];
        for (IGUser *user in [IGDirectThread threadFromJSON:raw].participants)
            if (user.pk.length && user.profilePicURL.length) avatars[user.pk] = user.profilePicURL;
        for (id value in List(raw[@"items"])) {
            if (!Dict(value).count) continue;
            IGChatItem *item = [IGChatItem chatItem:value viewer:viewer];
            item.senderAvatar = avatars[item.userPk ?: @""] ?: [IGUser userFromJSON:Dict(value[@"user"])].profilePicURL;
            if ([viewer isEqualToString:item.userPk]) {
                if (item.timestamp > 0 && peer >= item.timestamp) {
                    item.displayText = [item.displayText stringByAppendingString:@"\nПросмотрено"];
                    peer = 0;
                }
            }
            [items addObject:item];
        }
        done([[items reverseObjectEnumerator] allObjects],nil);
    }];
}

- (void)resolveSharedPost:(NSString *)postID completion:(void (^)(IGMedia *))done {
    if (!NumericThreads(postID)) { done(nil); return; }
    NSString *path = [NSString stringWithFormat:@"media/%@/info/", postID];
    [self performMethod:@"GET" endpoint:path params:nil data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        done(error ? nil : [IGDirectAttachment playableMedia:Dict([List(json[@"items"]) firstObject])]);
    }];
}

- (void)directAction:(IGChatItem *)item thread:(NSString *)thread reply:(NSString *)reply completion:(void (^)(NSError *))done {
    IGSession *s = [IGSession sharedSession];
    NSString *token = Token();
    NSString *nav = @"1qT:feed_timeline:1,1qT:feed_timeline:2,1qT:feed_timeline:3,7Az:direct_inbox:4,7Az:direct_inbox:5,5rG:direct_thread:7";
    NSMutableDictionary *data = [@{@"action":@"send_item", @"client_context":token, @"mutation_token":token,
        @"offline_threading_id":token, @"device_id":s.androidDeviceId, @"_uuid":s.uuid, @"_uid":s.dsUserId ?: @"",
        @"is_x_transport_forward":@"false", @"send_silently":@"false", @"is_shh_mode":@"0",
        @"btt_dual_send":@"false", @"is_ae_dual_send":@"false", @"nav_chain":nav,
        @"thread_ids":JSON(@[thread])} mutableCopy];
    NSString *path;
    if (reply) {
        path = @"direct_v2/threads/broadcast/text/";
        data[@"thread_ids"] = NumericThreads(thread) ?: JSON(@[thread]);
        [data addEntriesFromDictionary:@{@"send_attribution":@"message_button", @"text":reply,
            @"replied_to_action_source":@"swipe", @"replied_to_item_id":item.messageId}];
        if (item.context.length) data[@"replied_to_client_context"] = item.context;
    } else {
        path = @"direct_v2/threads/broadcast/reaction/";
        [data addEntriesFromDictionary:@{@"send_attribution":@"message_reaction", @"item_type":@"reaction",
            @"reaction_type":@"like", @"reaction_status":item.ownEmoji.length ? @"deleted" : @"created",
            @"node_type":@"item", @"item_id":item.messageId, @"emoji":item.ownEmoji ?: @"❤️",
            @"reaction_action_source":@"double_tap"}];
        if (item.context.length) data[@"original_message_client_context"] = item.context;
        if ([item.itemType isEqual:@"voice_media"] || [item.itemType isEqual:@"raven_media"])
            data[@"target_item_type"] = item.itemType;
    }
    [self performMethod:@"POST" endpoint:path params:nil data:data signed:NO extraHeaders:@{@"X-IG-Nav-Chain":nav}
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        done(error ?: ([json[@"status"] isEqual:@"ok"] ? nil : DirectError()));
    }];
}

// metadata is present for MPEG-4 video; audio supplies measured waveform samples.
- (void)directUpload:(NSData *)bytes thread:(NSString *)thread metadata:(NSDictionary *)metadata
           waveform:(NSArray *)waveform completion:(void (^)(NSError *))done {
    IGSession *s = [IGSession sharedSession];
    NSString *uid = s.dsUserId;
    BOOL video = metadata != nil;
    if (!uid.length || !bytes.length || bytes.length > 12*1024*1024 || !NumericThreads(thread)) {
        done(DirectError()); return;
    }
    NSString *ms = [NSString stringWithFormat:@"%lld",(long long)([[NSDate date] timeIntervalSince1970]*1000)];
    NSString *hex = [[[NSUUID UUID].UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""] lowercaseString];
    NSString *upload = video ? [NSString stringWithFormat:@"%u%06u",100000+(unsigned)[IGSession randomBelow:900000],
                                (unsigned)[IGSession randomBelow:1000000]] : ms;
    NSString *entity = video ? [NSString stringWithFormat:@"%@-0-%lu-%@-%@",hex,(unsigned long)bytes.length,ms,ms]
                             : [NSString stringWithFormat:@"%@_0_%u",ms,(unsigned)[IGSession randomBelow:2147483647]];
    NSString *path = [(video ? @"/messenger_video/" : @"/messenger_audio/") stringByAppendingString:entity];
    // FB upload rejects the full Instagram header set. The shared transport removes NSNull entries.
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    for (NSString *key in [self baseHeaders]) headers[key] = [NSNull null];
    [headers addEntriesFromDictionary:@{@"Authorization":[s authorizationHeader] ?: @"", @"User-Agent":s.userAgent,
        @"ig-intended-user-id":uid, @"ig-u-ds-user-id":uid, @"Accept-Encoding":@"gzip", @"Accept-Language":@"en-US",
        @"priority":@"u=6, i", @"x-fb-client-ip":@"True", @"x-fb-friendly-name":@"undefined:media-upload",
        @"x-fb-http-engine":@"Tigon/MNS/TCP", @"x-fb-rmd":@"state=URL_ELIGIBLE", @"x-fb-server-cluster":@"True",
        @"x-tigon-is-retry":@"False", @"x-ig-salt-ids":@"51052545",
        @"x-fb-request-analytics-tags":JSON(@{@"network_tags":@{@"product":@"567067343352427", @"surface":@"undefined",
            @"request_category":@"media_upload", @"purpose":@"none", @"retry_attempt":@"0"}})}];
    if (s.igURur.length) headers[@"ig-u-rur"] = s.igURur;
    if (s.mid.length) headers[@"x-mid"] = s.mid;
    if (video) {
        [headers addEntriesFromDictionary:@{@"video_type":@"FILE_ATTACHMENT", @"segment-start-offset":@"0",
            @"segment-type":@"3", @"ephemeral_media_view_mode":@"2", @"ig_raven_metadata":@"{}",
            @"x_fb_video_waterfall_id":[NSString stringWithFormat:@"%@_%@_Mixed_0",upload,
                                        [[hex substringToIndex:12] uppercaseString]]}];
    } else headers[@"audio_type"] = @"FILE_ATTACHMENT";
    [self performMethod:@"GET" endpoint:path params:nil data:nil signed:NO extraHeaders:headers
           bodyOverride:nil bodyData:nil host:@"rupload.facebook.com" useTLS:NO
             completion:^(NSDictionary *offsetJSON, NSHTTPURLResponse *r, NSError *error) {
        // Each send has a fresh entity. Never append to unexpected existing data.
        if (error || r.statusCode != 200 || ![Str(offsetJSON[@"offset"]) isEqual:@"0"] || ![uid isEqual:s.dsUserId]) {
            done(error ?: DirectError()); return;
        }
        [headers addEntriesFromDictionary:@{@"Content-Type":@"application/octet-stream", @"offset":@"0",
            @"x-entity-name":entity, @"x-entity-length":@(bytes.length).stringValue,
            @"x-entity-type":video ? @"video/mp4" : @"audio/mp4"}];
        [self performMethod:@"POST" endpoint:path params:nil data:nil signed:NO extraHeaders:headers
               bodyOverride:nil bodyData:bytes host:@"rupload.facebook.com" useTLS:NO
                 completion:^(NSDictionary *json, NSHTTPURLResponse *http, NSError *failure) {
            NSString *media = Str(json[@"media_id"]);
            if (failure || http.statusCode != 200 || !media.length || ![uid isEqual:s.dsUserId]) {
                done(failure ?: DirectError()); return;
            }
            NSString *token = Token();
            NSMutableDictionary *data = [@{@"thread_ids":video ? JSON(@[thread]) : NumericThreads(thread),
                @"client_context":token, @"attachment_fbid":media, @"device_id":s.androidDeviceId,
                @"mutation_token":token, @"_uuid":s.uuid, @"_uid":uid, @"upload_id":upload} mutableCopy];
            NSString *endpoint;
            if (video) {
                endpoint = @"direct_v2/threads/broadcast/raven_attachment/?video=1";
                NSString *now = @((long long)[[NSDate date] timeIntervalSince1970]).stringValue;
                [data addEntriesFromDictionary:metadata];
                [data addEntriesFromDictionary:@{@"recipient_users":@"[]", @"view_mode":@"permanent",
                    @"has_camera_metadata":@"1", @"camera_entry_point":@"3", @"reshare_mode":@"allow_reshare",
                    @"original_media_type":@"2", @"send_attribution":@"direct_composer",
                    @"camera_session_id":[NSUUID UUID].UUIDString, @"include_e2ee_mentioned_user_list":@"1",
                    @"hide_from_profile_grid":@"false", @"timezone_offset":[s timezoneOffsetString],
                    @"client_shared_at":now, @"configure_mode":@"2", @"source_type":@"3", @"camera_position":@"back",
                    @"video_result":media, @"composition_id":[NSUUID UUID].UUIDString, @"creation_surface":@"camera",
                    @"has_ig_camera_edits":@"false", @"capture_type":@"normal", @"audience":@"default",
                    @"client_timestamp":now, @"poster_frame_index":@0, @"audio_muted":@(NO),
                    @"edits":@{@"filter_type":@0, @"filter_strength":@1.0},
                    @"device":@{@"manufacturer":@"Google", @"model":@"sdk_gphone_arm64",
                                @"android_version":@30, @"android_release":@"11"}}];
            } else {
                endpoint = @"direct_v2/threads/broadcast/voice_attachment/";
                [data addEntriesFromDictionary:@{@"action":@"send_item", @"send_attribution":@"inbox",
                    @"waveform":JSON(waveform), @"waveform_sampling_frequency_hz":@"10", @"offline_threading_id":token}];
            }
            [self performMethod:@"POST" endpoint:endpoint params:nil data:data signed:video extraHeaders:nil
                     completion:^(NSDictionary *result, NSHTTPURLResponse *response, NSError *err) {
                done(err ?: ([result[@"status"] isEqual:@"ok"] ? nil : DirectError()));
            }];
        }];
    }];
}
@end
