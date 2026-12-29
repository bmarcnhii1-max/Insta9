#import "IGStoryActions.h"
#import "IGSession.h"

@interface IGAPIClient (IGStoryTransport)
- (void)performMethod:(NSString *)method endpoint:(NSString *)endpoint params:(NSDictionary *)params
                 data:(NSDictionary *)data signed:(BOOL)isSigned extraHeaders:(NSDictionary *)headers
           completion:(void (^)(NSDictionary *, NSHTTPURLResponse *, NSError *))completion;
@end

@implementation IGAPIClient (IGStoryActions)
- (void)storyViewers:(NSString *)story cursor:(NSString *)cursor completion:(void (^)(NSArray *, NSString *, NSError *))done {
    NSString *pk = [[story componentsSeparatedByString:@"_"] firstObject];
    NSError *invalid = [NSError errorWithDomain:@"IGStoryActions" code:3 userInfo:nil];
    if (!pk.length || [pk rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location != NSNotFound) {
        done(nil,nil,invalid); return;
    }
    NSString *path = [NSString stringWithFormat:@"media/%@/list_reel_media_viewer/",pk];
    [self performMethod:@"GET" endpoint:path params:cursor.length ? @{@"max_id":cursor} : nil data:nil signed:NO extraHeaders:nil
        completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        NSArray *rows = json[@"viewers"] ?: json[@"users"];
        if (error || ![rows isKindOfClass:[NSArray class]]) { done(nil,nil,error ?: invalid); return; }
        NSMutableArray *viewers = [NSMutableArray array];
        for (id row in rows) {
            if (![row isKindOfClass:[NSDictionary class]]) continue;
            IGStoryViewerRow *viewer = [IGStoryViewerRow storyViewerFromJSON:row];
            if (viewer) [viewers addObject:viewer];
        }
        NSString *next = json[@"next_max_id"];
        done(viewers,[next isKindOfClass:[NSString class]] && ![next isEqual:cursor] ? next : nil,nil);
    }];
}

- (void)likeStory:(NSString *)story author:(NSString *)author liked:(BOOL)liked completion:(void (^)(NSError *))done {
    IGSession *s = [IGSession sharedSession];
    NSString *pk = [[story componentsSeparatedByString:@"_"] firstObject];
    NSError *invalid = [NSError errorWithDomain:@"IGStoryActions" code:4 userInfo:nil];
    if (!pk.length || !author.length || !s.dsUserId.length || [author isEqual:s.dsUserId]) { done(invalid); return; }
    NSDictionary *data = @{@"media_id":[NSString stringWithFormat:@"%@_%@",pk,author], @"_uid":s.dsUserId,
        @"_uuid":s.uuid, @"source_of_like":@"button", @"tray_session_id":s.clientSessionId,
        @"viewer_session_id":s.clientSessionId, @"container_module":@"reel_feed_timeline"};
    [self performMethod:@"POST" endpoint:liked ? @"story_interactions/send_story_like" : @"story_interactions/unsend_story_like"
        params:nil data:data signed:YES extraHeaders:nil completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        done(error ?: ([json[@"status"] isEqual:@"ok"] ? nil : invalid));
    }];
}
- (void)replyToStory:(NSString *)storyId author:(NSString *)author text:(NSString *)text
          completion:(void (^)(NSError *))completion {
    IGSession *session = [IGSession sharedSession];
    NSString *pk = [[storyId componentsSeparatedByString:@"_"] firstObject];
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
    if (!author.length || !pk.length || !text.length || !session.dsUserId.length ||
        [author rangeOfCharacterFromSet:invalid].location != NSNotFound ||
        [pk rangeOfCharacterFromSet:invalid].location != NSNotFound) {
        completion([NSError errorWithDomain:@"IGStoryActions" code:1 userInfo:nil]);
        return;
    }
    NSString *token = [[NSUUID UUID] UUIDString];
    NSDictionary *data = @{
        @"action": @"send_item", @"client_context": token, @"mutation_token": token,
        @"offline_threading_id": token, @"device_id": session.androidDeviceId ?: @"",
        @"_uuid": session.uuid, @"_uid": session.dsUserId,
        @"recipient_users": [NSString stringWithFormat:@"[[%@]]", author],
        @"media_id": [NSString stringWithFormat:@"%@_%@", pk, author],
        @"reel_id": author, @"text": text, @"entry": @"reel"
    };
    [self performMethod:@"POST" endpoint:@"direct_v2/threads/broadcast/reel_share/"
                 params:nil data:data signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (!error && ![json[@"status"] isEqual:@"ok"])
            error = [NSError errorWithDomain:@"IGStoryActions" code:2 userInfo:nil];
        completion(error);
    }];
}
@end
