#import "IGAPIClient.h"

@interface IGAPIClient (IGProfile)
- (void)profileMedia:(NSString *)uid clips:(BOOL)clips maxId:(NSString *)cursor completion:(void (^)(IGFeedPage *, NSError *))done;
- (void)profileConversation:(NSString *)uid completion:(void (^)(NSString *, NSError *))done;
- (void)followProfile:(IGUser *)user following:(BOOL)target completion:(void (^)(NSError *))done;
- (void)storyTrackTitles:(void (^)(NSArray *, NSError *))done;
- (void)setSaved:(BOOL)saved media:(IGMedia *)media completion:(void (^)(NSError *))done;
- (void)repostMedia:(IGMedia *)media completion:(void (^)(NSError *))done;
- (void)fetchProfileArchive:(BOOL)archive maxId:(NSString *)maxId
                 completion:(void (^)(IGFeedPage *, NSError *))completion;
- (void)updateProfileBiography:(NSString *)text completion:(void (^)(NSError *))completion;
- (void)uploadProfilePhoto:(NSData *)jpeg story:(BOOL)story width:(NSInteger)width height:(NSInteger)height
                completion:(void (^)(NSError *))completion;
@end
