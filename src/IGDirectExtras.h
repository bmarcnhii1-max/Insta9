#import "IGAPIClient.h"
#import "IGDirectAttachment.h"

@interface IGChatItem : IGDirectMessage
@property (nonatomic, copy) NSString *senderAvatar;
@property (nonatomic, strong) IGUser *sharedProfile;
@property (nonatomic, copy) NSString *context;
@property (nonatomic, copy) NSString *ownEmoji;
@property (nonatomic, copy) NSString *displayText;
@property (nonatomic, strong) NSURL *playURL;
@property (nonatomic, strong) IGDirectAttachment *attachment;
@end

@interface IGAPIClient (IGDirectExtras)
- (void)directInboxCursor:(NSString *)cursor completion:(void (^)(NSArray *, NSSet *, NSString *, NSError *))done;
- (void)createGroup:(NSArray *)users title:(NSString *)title completion:(void (^)(NSString *,NSError *))done;
- (void)directItems:(NSString *)thread completion:(void (^)(NSArray *, NSError *))done;
- (void)resolveSharedPost:(NSString *)postID completion:(void (^)(IGMedia *media))done;
- (void)directAction:(IGChatItem *)item thread:(NSString *)thread reply:(NSString *)reply completion:(void (^)(NSError *))done;
- (void)directUpload:(NSData *)bytes thread:(NSString *)thread metadata:(NSDictionary *)metadata
           waveform:(NSArray *)waveform completion:(void (^)(NSError *))done;
@end
