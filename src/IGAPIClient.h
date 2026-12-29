#import <Foundation/Foundation.h>
#import "IGModels.h"

/// Error kinds (NSError userInfo[IGErrorKindKey]):
/// rate_limited, checkpoint, two_factor, login_required, bad_password,
/// challenge, api_error, network.
extern NSString *const IGErrorKindKey;
extern NSString *const IGAPIDomain;

@interface IGAPIClient : NSObject

+ (instancetype)sharedClient;
- (void)sessionDidChange;
@property (nonatomic) BOOL connectedReels;
- (void)fetchNotes:(void (^)(NSArray *,NSError *))done;
- (void)publishNote:(NSString *)text audience:(NSInteger)audience completion:(void (^)(NSError *))done;
- (void)checkPhoneApproval:(NSString *)username completion:(void (^)(NSError *))done;

/// Password login via the legacy accounts endpoint (instagrapi login_legacy
/// field layout + #PWD_INSTAGRAM:4 encryption). Pass a 2FA code on retry
/// when the server answers with the two_factor kind.
- (void)loginWithUsername:(NSString *)username
                 password:(NSString *)password
         verificationCode:(NSString *)verificationCode
               completion:(void (^)(NSError *error))completion;

- (void)validateSessionWithCompletion:(void (^)(NSError *error))completion;

/// Imports a sessionid string or an authorization_data JSON string
/// ({"ds_user_id": "...", "sessionid": "..."}), validates it against the
/// private API, and only then persists it to the Keychain.
- (void)loginWithSessionValue:(NSString *)value
                   completion:(void (^)(NSError *error))completion;
- (void)logoutWithCompletion:(void (^)(NSError *error))completion;

- (void)fetchFeedWithMaxId:(NSString *)maxId
                completion:(void (^)(IGFeedPage *page, NSError *error))completion;
- (void)fetchReelsWithMaxId:(NSString *)maxId
                 completion:(void (^)(NSArray *medias, NSString *nextMaxId, NSError *error))completion;
- (void)fetchUserById:(NSString *)userId
           completion:(void (^)(IGUser *user, NSError *error))completion;
- (void)fetchUserByUsername:(NSString *)username
                 completion:(void (^)(IGUser *user, NSError *error))completion;
- (void)fetchUserMediasForUserId:(NSString *)userId
                          maxId:(NSString *)maxId
                     completion:(void (^)(IGFeedPage *page, NSError *error))completion;
- (void)searchUsersForQuery:(NSString *)query
                 completion:(void (^)(NSArray *users, NSError *error))completion;

- (void)setFollowing:(BOOL)following userId:(NSString *)userId
          completion:(void (^)(NSError *error))completion;
- (void)setLiked:(BOOL)liked mediaId:(NSString *)mediaId
      completion:(void (^)(NSError *error))completion;

- (void)fetchDirectInboxWithCompletion:(void (^)(NSArray *threads, NSError *error))completion;
- (void)fetchDirectThread:(NSString *)threadId
               completion:(void (^)(NSArray *messages, NSError *error))completion;
- (void)sendDirectText:(NSString *)text
              threadId:(NSString *)threadId
            completion:(void (^)(NSError *error))completion;

- (void)fetchCommentsForMediaId:(NSString *)mediaId minId:(NSString *)minId
                   completion:(void (^)(NSArray *comments, NSString *nextMinId, NSError *error))completion;
- (void)postComment:(NSString *)text mediaId:(NSString *)mediaId
         completion:(void (^)(NSError *error))completion;
- (void)setCommentLiked:(BOOL)liked mediaId:(NSString *)mediaId commentId:(NSString *)commentId
             completion:(void (^)(NSError *error))completion;

- (void)fetchNotificationsWithMaxId:(NSString *)maxId
                         completion:(void (^)(NSArray *items, NSString *nextMaxId, NSError *error))completion;
- (void)fetchFollowersForUserId:(NSString *)userId maxId:(NSString *)maxId
                     completion:(void (^)(NSArray *users, NSString *nextMaxId, NSError *error))completion;
- (void)fetchFollowingForUserId:(NSString *)userId maxId:(NSString *)maxId
                     completion:(void (^)(NSArray *users, NSString *nextMaxId, NSError *error))completion;
- (void)fetchFollowingStateForUserId:(NSString *)userId
                          completion:(void (^)(BOOL following, NSError *error))completion;

- (void)fetchHashtagMedias:(NSString *)tag maxId:(NSString *)maxId
                completion:(void (^)(NSArray *medias, NSString *nextMaxId, NSError *error))completion;
- (void)fetchReelsTrayWithCompletion:(void (^)(NSArray *trayItems, NSError *error))completion;
- (void)fetchReelItemsForTrayId:(NSString *)trayId
                     completion:(void (^)(NSArray *items, NSError *error))completion;
- (void)fetchHighlightsForUserId:(NSString *)userId
                      completion:(void (^)(NSArray *highlights, NSError *error))completion;

/// Uploads JPEG data via rupload_igphoto, then media/configure (retried
/// while the server processes the upload). Callback error is nil on success.
- (void)publishPhotoData:(NSData *)jpegData width:(NSInteger)width height:(NSInteger)height
                 caption:(NSString *)caption
              completion:(void (^)(NSError *error))completion;
/// Messenger-image rupload + broadcast/photo_attachment to an existing thread.
- (void)sendDirectPhotoData:(NSData *)jpegData threadId:(NSString *)threadId
                 completion:(void (^)(NSError *error))completion;
/// Shares an existing media into a Direct thread (broadcast/media_share).
- (void)shareMediaId:(NSString *)mediaId isVideo:(BOOL)isVideo threadId:(NSString *)threadId
          completion:(void (^)(NSError *error))completion;

@end
