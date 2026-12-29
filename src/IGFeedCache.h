#import <Foundation/Foundation.h>

/// A bounded, account-scoped snapshot. Image bytes live in IGImageLoader.
@interface IGFeedCache : NSObject
+ (instancetype)sharedCache;
- (void)readForAccount:(NSString *)accountID completion:(void (^)(NSArray *posts))completion;
- (void)savePosts:(NSArray *)posts forAccount:(NSString *)accountID;
- (void)removeAccount:(NSString *)accountID;
@end
