#import "IGCloseFriendsAPI.h"
#import "IGSession.h"

@interface IGAPIClient (IGCloseFriendsTransport)
- (void)performMethod:(NSString *)method endpoint:(NSString *)endpoint params:(NSDictionary *)params
                 data:(NSDictionary *)data signed:(BOOL)isSigned extraHeaders:(NSDictionary *)headers
           completion:(void (^)(NSDictionary *, NSHTTPURLResponse *, NSError *))completion;
@end

static NSError *IGCloseFriendsError(void) {
    return [NSError errorWithDomain:IGAPIDomain code:-1 userInfo:@{
        NSLocalizedDescriptionKey: @"Instagram не подтвердил список близких друзей."
    }];
}

// Missing membership must never count as confirmation of removal.
static NSNumber *IGBestieFlag(NSDictionary *json, NSString *userId) {
    NSDictionary *states = json[@"friendship_statuses"];
    if (![json[@"status"] isEqual:@"ok"] || ![states isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *status = states[userId];
    if (![status isKindOfClass:[NSDictionary class]]) return nil;
    NSNumber *flag = status[@"is_bestie"];
    return ([flag isEqual:@0] || [flag isEqual:@1]) ? flag : nil;
}

@implementation IGAPIClient (IGCloseFriends)
- (void)fetchCloseFriendsWithToken:(NSString *)token maxId:(NSString *)cursor
                        completion:(void (^)(NSArray *, NSString *, NSError *))completion {
    NSMutableDictionary *params = [@{@"rank_token": token} mutableCopy];
    if (cursor.length) params[@"max_id"] = cursor;
    [self performMethod:@"GET" endpoint:@"friendships/besties" params:params data:nil signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error || ![json[@"status"] isEqual:@"ok"] || ![json[@"users"] isKindOfClass:[NSArray class]]) {
            completion(nil, nil, error ?: IGCloseFriendsError());
            return;
        }
        NSMutableArray *users = [NSMutableArray array];
        for (NSDictionary *item in json[@"users"]) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            IGUser *user = [IGUser userFromJSON:item];
            if (user.pk.length && user.username.length) [users addObject:user];
        }
        if (users.count != [json[@"users"] count]) { completion(nil, nil, IGCloseFriendsError()); return; }
        id next = json[@"next_max_id"];
        if ([next isKindOfClass:[NSNumber class]]) next = [next stringValue];
        completion(users, [next isKindOfClass:[NSString class]] ? next : nil, nil);
    }];
}

- (void)closeFriendFlagsForIds:(NSArray *)ids completion:(void (^)(NSDictionary *, NSError *))completion {
    if (!ids.count) { completion(@{}, nil); return; }
    NSDictionary *data = @{@"user_ids": [ids componentsJoinedByString:@","], @"_uuid": [IGSession sharedSession].uuid};
    [self performMethod:@"POST" endpoint:@"friendships/show_many/" params:nil data:data signed:NO extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSMutableDictionary *flags = [NSMutableDictionary dictionary];
        for (NSString *userId in ids) {
            NSNumber *flag = IGBestieFlag(json, userId);
            if (flag) flags[userId] = flag;
        }
        completion(flags, flags.count ? nil : IGCloseFriendsError());
    }];
}

- (void)setCloseFriend:(BOOL)add userId:(NSString *)userId completion:(void (^)(NSError *))completion {
    IGSession *session = [IGSession sharedSession];
    if (!session.dsUserId.length || !userId.length || [userId isEqual:session.dsUserId]) {
        completion(IGCloseFriendsError());
        return;
    }
    NSDictionary *data = @{
        @"block_on_empty_thread_creation": @"false", @"module": @"CLOSE_FRIENDS_V2_SEARCH",
        @"source": @"audience_manager", @"_uid": session.dsUserId, @"_uuid": session.uuid,
        @"add": add ? @[userId] : @[], @"remove": add ? @[] : @[userId]
    };
    [self performMethod:@"POST" endpoint:@"friendships/set_besties/" params:nil data:data signed:YES extraHeaders:nil
             completion:^(NSDictionary *json, NSHTTPURLResponse *response, NSError *error) {
        NSNumber *flag = IGBestieFlag(json, userId);
        completion(error ?: ((flag && flag.boolValue == add) ? nil : IGCloseFriendsError()));
    }];
}
@end
