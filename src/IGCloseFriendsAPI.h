#import "IGAPIClient.h"

@interface IGAPIClient (IGCloseFriends)
- (void)fetchCloseFriendsWithToken:(NSString *)token maxId:(NSString *)cursor
                        completion:(void (^)(NSArray *, NSString *, NSError *))completion;
- (void)closeFriendFlagsForIds:(NSArray *)ids completion:(void (^)(NSDictionary *, NSError *))completion;
- (void)setCloseFriend:(BOOL)add userId:(NSString *)userId completion:(void (^)(NSError *))completion;
@end
