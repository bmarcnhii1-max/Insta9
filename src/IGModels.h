#import <Foundation/Foundation.h>

@interface IGUser : NSObject
@property (nonatomic, copy) NSString *pk;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *fullName;
@property (nonatomic, copy) NSString *profilePicURL;
@property (nonatomic, copy) NSString *biography;
@property (nonatomic, assign) NSInteger followerCount;
@property (nonatomic, assign) NSInteger followingCount;
@property (nonatomic, assign) NSInteger mediaCount;
@property (nonatomic, assign) BOOL following;
@property (nonatomic, assign) BOOL followingKnown;
@property (nonatomic) BOOL privateProfile, outgoingRequest;
+ (instancetype)userFromJSON:(NSDictionary *)json;
@end

@interface IGNote : NSObject
@property (nonatomic, strong) IGUser *author;
@property (nonatomic, copy) NSString *text;
@property (nonatomic) long long expires;
+ (NSArray *)notesFromJSON:(NSDictionary *)json now:(long long)now;
@end

@interface IGMedia : NSObject
@property (nonatomic, strong) NSNumber *repostCount, *shareCount, *saveCount;
@property (nonatomic) BOOL reposted, followingAuthor;
@property (nonatomic) BOOL saved;
@property (nonatomic) BOOL canReshare;
@property (nonatomic, copy) NSString *pk;
@property (nonatomic, copy) NSString *mediaId;
@property (nonatomic, copy) NSArray *carouselItems; // IGMedia children in display order
@property (nonatomic, copy) NSString *previewURL;
@property (nonatomic, copy) NSString *code;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *userPk;
@property (nonatomic, copy) NSString *profilePicURL;
@property (nonatomic, copy) NSString *imageURL;
@property (nonatomic, assign) NSInteger width;
@property (nonatomic, assign) NSInteger height;
@property (nonatomic, copy) NSString *caption;
@property (nonatomic, assign) NSInteger likeCount;
@property (nonatomic, assign) BOOL isVideo;
@property (nonatomic, assign) BOOL userLiked;
@property (nonatomic, copy) NSString *videoURL;
@property (nonatomic, assign) NSInteger commentCount;
+ (instancetype)mediaFromJSON:(NSDictionary *)json;
@end

@interface IGDirectThread : NSObject
+ (NSArray *)shareRecipients:(NSArray *)threads;
@property (nonatomic, copy) NSArray *participants;
@property (nonatomic, copy) NSString *threadId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *lastText;
@property (nonatomic, assign) long long lastTimestamp; // milliseconds as returned by API
+ (instancetype)threadFromJSON:(NSDictionary *)json;
@end

@interface IGDirectMessage : NSObject
@property (nonatomic, copy) NSString *messageId;
@property (nonatomic, copy) NSString *userPk;
@property (nonatomic, copy) NSString *profilePicURL;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *itemType;
@property (nonatomic, assign) long long timestamp;
+ (instancetype)messageFromJSON:(NSDictionary *)json;
@end

@interface IGComment : NSObject
@property (nonatomic, copy) NSString *pk;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *userPk;
@property (nonatomic, copy) NSString *profilePicURL;
@property (nonatomic, assign) NSInteger likeCount;
@property (nonatomic, assign) BOOL hasLiked;
@property (nonatomic, assign) long long createdAt; // seconds
+ (instancetype)commentFromJSON:(NSDictionary *)json;
@end

@interface IGNotificationItem : NSObject
@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, assign) NSInteger type;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *userPk;
@property (nonatomic, copy) NSString *profilePicURL;
@property (nonatomic, copy) NSString *mediaImageURL;
@property (nonatomic, copy) NSString *mediaId;
@property (nonatomic, assign) long long timestamp; // seconds
+ (instancetype)notificationFromJSON:(NSDictionary *)json;
@end

@interface IGStoryViewerRow : NSObject
@property (nonatomic, strong) IGUser *user;
@property (nonatomic) BOOL liked;
+ (instancetype)storyViewerFromJSON:(NSDictionary *)row;
@end

@interface IGStoryItem : NSObject
@property (nonatomic) BOOL canComment;
@property (nonatomic, copy) NSArray *publicComments;
@property (nonatomic) NSInteger viewerCount;
@property (nonatomic) BOOL closeFriends;
@property (nonatomic) BOOL liked;
@property (nonatomic) BOOL hasAudience;
@property (nonatomic, copy) NSString *pk;
@property (nonatomic, copy) NSString *imageURL;
@property (nonatomic, copy) NSString *videoURL;
@property (nonatomic, assign) BOOL isVideo;
+ (instancetype)storyItemFromJSON:(NSDictionary *)json;
@end

@interface IGStoryTrayItem : NSObject
@property (nonatomic) BOOL closeFriends;
@property (nonatomic, copy) NSString *trayId;
@property (nonatomic, copy) NSString *userPk;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *profilePicURL;
+ (instancetype)trayItemFromJSON:(NSDictionary *)json;
@end

@interface IGHighlight : NSObject
@property (nonatomic, copy) NSString *highlightId; // "highlight:{pk}"
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *coverURL;
+ (instancetype)highlightFromJSON:(NSDictionary *)json;
@end

@interface IGFeedPage : NSObject
+ (NSString *)nextReelCursor:(NSDictionary *)json current:(NSString *)current;
@property (nonatomic, strong) NSArray *medias; // IGMedia, in feed order
@property (nonatomic, copy) NSString *nextMaxId;
@end
