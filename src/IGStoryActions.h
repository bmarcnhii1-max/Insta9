#import "IGAPIClient.h"

@interface IGAPIClient (IGStoryActions)
- (void)storyViewers:(NSString *)story cursor:(NSString *)cursor completion:(void (^)(NSArray *, NSString *, NSError *))done;
- (void)likeStory:(NSString *)story author:(NSString *)author liked:(BOOL)liked completion:(void (^)(NSError *))done;
- (void)replyToStory:(NSString *)storyId author:(NSString *)author text:(NSString *)text
          completion:(void (^)(NSError *error))completion;
@end
