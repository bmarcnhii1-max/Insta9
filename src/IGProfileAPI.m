#import "IGProfileAPI.h"
#import "IGSession.h"

@interface IGAPIClient (IGProfileTransport)
- (void)performMethod:(NSString *)method endpoint:(NSString *)endpoint params:(NSDictionary *)params
                 data:(NSDictionary *)data signed:(BOOL)isSigned extraHeaders:(NSDictionary *)headers
           completion:(void (^)(NSDictionary *, NSHTTPURLResponse *, NSError *))completion;
- (void)uploadPhotoData:(NSData *)jpeg completion:(void (^)(NSString *, NSError *))completion;
@end

static NSString *IGProfileJSON(id value) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static NSError *IGProfileFailure(void) {
    return [NSError errorWithDomain:IGAPIDomain code:-1 userInfo:@{NSLocalizedDescriptionKey: @"Не удалось подтвердить результат"}];
}

static void CollectTrackTitles(id node, NSMutableArray *titles, NSInteger depth) {
    if (depth > 8 || titles.count >= 30) return;
    if ([node isKindOfClass:[NSArray class]]) {
        for (id child in node) CollectTrackTitles(child,titles,depth+1);
    } else if ([node isKindOfClass:[NSDictionary class]]) {
        NSString *artist = node[@"display_artist"] ?: node[@"artist_name"];
        NSString *title = node[@"title"];
        if ([artist isKindOfClass:[NSString class]] && artist.length && [title isKindOfClass:[NSString class]] && title.length) {
            NSString *pair = [NSString stringWithFormat:@"%@ — %@",artist,title];
            if (![titles containsObject:pair]) [titles addObject:pair];
        }
        for (id key in node) CollectTrackTitles(node[key],titles,depth+1);
    }
}
@implementation IGAPIClient (IGProfile)
- (void)storyTrackTitles:(void (^)(NSArray *, NSError *))done {
    NSDictionary *fields = @{@"product":@"story_camera_clips_v2", @"_uuid":[IGSession sharedSession].uuid};
    [self performMethod:@"POST" endpoint:@"music/trending/" params:nil data:fields signed:NO extraHeaders:nil
        completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        NSMutableArray *titles = [NSMutableArray array];
        if (!error) CollectTrackTitles(json,titles,0);
        done(titles,error);
    }];
}
- (void)profileConversation:(NSString *)uid completion:(void (^)(NSString *, NSError *))done {
    if (!uid.length || [uid rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet].invertedSet].location != NSNotFound) {
        done(nil,IGProfileFailure()); return;
    }
    NSDictionary *params = @{@"recipient_users":[NSString stringWithFormat:@"[%@]",uid], @"limit":@"1"};
    [self performMethod:@"GET" endpoint:@"direct_v2/threads/get_by_participants/" params:params data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { done(nil,error); return; }
        NSDictionary *thread = [json[@"thread"] isKindOfClass:[NSDictionary class]] ? json[@"thread"] : json;
        NSArray *users = thread[@"users"];
        id group = thread[@"is_group"];
        NSString *tid = thread[@"thread_id"];
        if (![users isKindOfClass:[NSArray class]] || users.count != 1 || ![users[0] isKindOfClass:[NSDictionary class]] ||
            ![[IGUser userFromJSON:users[0]].pk isEqual:uid] || ![group respondsToSelector:@selector(boolValue)] || [group boolValue] ||
            ![tid isKindOfClass:[NSString class]] || !tid.length ||
            [tid rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet].invertedSet].location != NSNotFound) {
            done(nil,nil); return;
        }
        done(tid,nil);
    }];
}

- (void)followProfile:(IGUser *)user following:(BOOL)target completion:(void (^)(NSError *))done {
    IGSession *session = [IGSession sharedSession];
    NSUInteger account = session.accountGeneration;
    if (!user.pk.length || !session.dsUserId.length || [user.pk isEqual:session.dsUserId]) { done(IGProfileFailure()); return; }
    NSString *path = [NSString stringWithFormat:@"friendships/%@/%@/",target ? @"create" : @"destroy",user.pk];
    NSDictionary *fields = @{@"user_id":user.pk,@"_uid":session.dsUserId,@"_uuid":session.uuid};
    [self performMethod:@"POST" endpoint:path params:nil data:fields signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        NSDictionary *state = json[@"friendship_status"];
        if (error || account != session.accountGeneration || ![json[@"status"] isEqual:@"ok"] ||
            ![state isKindOfClass:[NSDictionary class]] || ![state[@"following"] respondsToSelector:@selector(boolValue)]) {
            done(error ?: IGProfileFailure()); return;
        }
        user.following = [state[@"following"] boolValue];
        user.followingKnown = YES;
        user.outgoingRequest = !user.following && [state[@"outgoing_request"] respondsToSelector:@selector(boolValue)] && [state[@"outgoing_request"] boolValue];
        done(nil);
    }];
}

- (void)profileMedia:(NSString *)uid clips:(BOOL)clips maxId:(NSString *)cursor completion:(void (^)(IGFeedPage *, NSError *))done {
    if (!uid.length || [uid rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet].invertedSet].location != NSNotFound) {
        done(nil,IGProfileFailure()); return;
    }
    if (clips) {
        NSDictionary *fields = @{@"target_user_id":uid,@"max_id":cursor ?: @"",@"page_size":@"12",@"include_feed_video":@"true"};
        [self loadGridPath:@"clips/user/" params:nil fields:fields saved:NO completion:done];
    } else {
        [self loadGridPath:[NSString stringWithFormat:@"usertags/%@/feed/",uid] params:cursor.length ? @{@"max_id":cursor} : @{} fields:nil saved:NO completion:done];
    }
}

- (void)fetchProfileArchive:(BOOL)archive maxId:(NSString *)maxId
                 completion:(void (^)(IGFeedPage *, NSError *))completion {
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    if (!archive) params[@"include_igtv_preview"] = @"false";
    if (maxId.length) params[@"max_id"] = maxId;
    NSString *path = archive ? @"feed/only_me_feed/" : @"feed/saved/posts/";
    [self loadGridPath:path params:params fields:nil saved:!archive completion:completion];
}

- (void)loadGridPath:(NSString *)path params:(NSDictionary *)params fields:(NSDictionary *)fields saved:(BOOL)saved
          completion:(void (^)(IGFeedPage *, NSError *))completion {
    void (^parse)(NSDictionary *,NSHTTPURLResponse *,NSError *) = ^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error || ![json[@"items"] isKindOfClass:[NSArray class]]) {
            completion(nil, error ?: IGProfileFailure());
            return;
        }
        NSMutableArray *items = [NSMutableArray array];
        for (NSDictionary *item in json[@"items"]) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *raw = item[@"media"] ?: item;
            if (![raw isKindOfClass:[NSDictionary class]]) continue;
            IGMedia *media = [IGMedia mediaFromJSON:raw];
            if (saved) media.saved = YES;
            if (media.pk.length) [items addObject:media];
        }
        IGFeedPage *page = [[IGFeedPage alloc] init];
        page.medias = items;
        NSDictionary *paging = [json[@"paging_info"] isKindOfClass:[NSDictionary class]] ? json[@"paging_info"] : nil;
        id cursor = paging[@"max_id"] ?: json[@"next_max_id"];
        if (!([cursor isKindOfClass:[NSString class]] && [cursor length])) cursor = json[@"max_id"];
        page.nextMaxId = [cursor isKindOfClass:[NSString class]] ? cursor : @"";
        completion(page, nil);
    };
    if (fields) [self performMethod:@"POST" endpoint:path params:nil data:fields signed:YES extraHeaders:nil completion:parse];
    else [self performMethod:@"GET" endpoint:path params:params data:nil signed:NO extraHeaders:nil completion:parse];
}

- (void)postProfilePath:(NSString *)path fields:(NSDictionary *)fields completion:(void (^)(NSError *))completion {
    IGSession *session = [IGSession sharedSession];
    NSMutableDictionary *data = [fields mutableCopy];
    data[@"_uuid"] = session.uuid;
    data[@"device_id"] = session.androidDeviceId;
    [self performMethod:@"POST" endpoint:path params:nil data:data signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        completion(error ?: ([json[@"status"] isEqual:@"ok"] ? nil : IGProfileFailure()));
    }];
}

- (void)updateProfileBiography:(NSString *)text completion:(void (^)(NSError *))completion {
    NSString *uid = [IGSession sharedSession].dsUserId;
    if (!uid.length || !text.length) { completion(IGProfileFailure()); return; }
    [self postProfilePath:@"accounts/set_biography/"
                   fields:@{@"raw_text": text, @"logged_in_uids": IGProfileJSON(@[uid])} completion:completion];
}

- (void)setSaved:(BOOL)saved media:(IGMedia *)media completion:(void (^)(NSError *))done {
    NSString *uid = [IGSession sharedSession].dsUserId;
    if (!uid.length || !media.pk.length || [media.pk rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location != NSNotFound) {
        done(IGProfileFailure()); return;
    }
    NSString *path = [NSString stringWithFormat:@"media/%@/%@/", media.pk, saved ? @"save" : @"unsave"];
    [self postProfilePath:path fields:@{@"_uid":uid, @"module_name":@"feed_timeline", @"radio_type":@"wifi-none"}
        completion:^(NSError *error) { if (!error) media.saved = saved; done(error); }];
}

- (void)repostMedia:(IGMedia *)media completion:(void (^)(NSError *))done {
    IGSession *session = [IGSession sharedSession];
    if (!media.canReshare || !media.mediaId.length || !session.dsUserId.length) { done(IGProfileFailure()); return; }
    NSDictionary *data = @{@"media_id":media.mediaId, @"note_style":@"13", @"audience":@"7",
        @"text":@"", @"_uuid":session.uuid, @"event_source":@"ufi", @"carousel_index":@"-1",
        @"media_client_position":@"0", @"container_module":media.isVideo ? @"clips_viewer_clips_tab" : @"feed_timeline"};
    [self performMethod:@"POST" endpoint:@"media/create_note/v2/" params:nil data:data signed:NO extraHeaders:nil
        completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
            done(error ?: ([json[@"status"] isEqual:@"ok"] ? nil : IGProfileFailure()));
        }];
}

- (void)uploadProfilePhoto:(NSData *)jpeg story:(BOOL)story width:(NSInteger)width height:(NSInteger)height
                completion:(void (^)(NSError *))completion {
    IGSession *session = [IGSession sharedSession];
    NSUInteger generation = session.accountGeneration;
    NSString *uid = session.dsUserId;
    if (!uid.length || !jpeg.length || width <= 0 || height <= 0) { completion(IGProfileFailure()); return; }
    [self uploadPhotoData:jpeg completion:^(NSString *uploadId, NSError *error) {
        if (error || !uploadId.length || ![uid isEqualToString:session.dsUserId]) {
            completion(error ?: IGProfileFailure());
            return;
        }
        if (!story) {
            [self postProfilePath:@"accounts/change_profile_picture/"
                           fields:@{@"upload_id": uploadId, @"use_fbuploader": @(YES)} completion:completion];
            return;
        }
        NSString *now = [NSString stringWithFormat:@"%.0f", [[NSDate date] timeIntervalSince1970]];
        NSDictionary *transform = @{@"width": [@(width) stringValue], @"height": [@(height) stringValue],
            @"x_transform": @"0", @"y_transform": @"0", @"zoom": @"1.0", @"rotation": @"0.0", @"background_coverage": @"0.0"};
        NSDictionary *fields = @{
            @"upload_id": uploadId, @"_uid": uid, @"configure_mode": @"1", @"source_type": @"4",
            @"creation_surface": @"camera", @"capture_type": @"normal", @"original_media_type": @"photo",
            @"camera_session_id": session.clientSessionId, @"composition_id": [[NSUUID UUID] UUIDString],
            @"timezone_offset": [session timezoneOffsetString], @"client_timestamp": now, @"client_shared_at": now,
            @"device": @{@"model": @"SM-G991B", @"manufacturer": @"samsung"},
            @"media_transformation_info": IGProfileJSON(transform),
            @"edits": @{@"crop_original_size": @[@(width), @(height)], @"filter_type": @0, @"filter_strength": @1},
            @"extra": @{@"source_width": @(width), @"source_height": @(height)}
        };
        // Allow processing time; never replay a publish after an ambiguous response.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (generation != session.accountGeneration || ![uid isEqualToString:session.dsUserId]) { completion(IGProfileFailure()); return; }
            [self postProfilePath:@"media/configure_to_story/" fields:fields completion:completion];
        });
    }];
}
@end
