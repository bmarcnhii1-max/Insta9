#import "IGFeedCache.h"
#import "IGModels.h"

static const NSUInteger IGSnapshotLimit = 30;

// Only keep display fields. Never serialize an API response, cookies or a device profile.
static NSDictionary *IGPostRecord(IGMedia *media, BOOL includeChildren) {
    NSMutableArray *images = [NSMutableArray array];
    if (media.imageURL.length) {
        [images addObject:@{@"url": media.imageURL, @"width": @(media.width), @"height": @(media.height)}];
    }
    NSMutableArray *children = [NSMutableArray array];
    if (includeChildren) {
        for (IGMedia *child in media.carouselItems) {
            if (children.count == 20) break;
            [children addObject:IGPostRecord(child, NO)];
        }
    }
    return @{@"pk":media.pk ?: @"", @"id":media.mediaId ?: @"", @"code":media.code ?: @"",
             @"user":@{@"pk":media.userPk ?: @"", @"username":media.username ?: @"",
                       @"profile_pic_url":media.profilePicURL ?: @""},
             @"caption":@{@"text":media.caption ?: @""}, @"like_count":@(media.likeCount),
             @"comment_count":@(media.commentCount), @"has_liked":@(media.userLiked),
             @"can_reshare":@(media.canReshare), @"has_viewer_saved":@(media.saved),
             @"media_type":@(children.count ? 8 : (media.isVideo ? 2 : 1)),
             @"image_versions2":@{@"candidates":images}, @"preview":media.previewURL ?: @"",
             @"video_versions":media.videoURL.length ? @[@{@"url":media.videoURL}] : @[],
             @"carousel_media":children};
}

@implementation IGFeedCache {
    dispatch_queue_t _io;
    NSString *_directory;
}

+ (instancetype)sharedCache {
    static IGFeedCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [self new]; });
    return cache;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _io = dispatch_queue_create("local.insta9.feed-cache", DISPATCH_QUEUE_SERIAL);
        NSString *root = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) firstObject];
        _directory = [root stringByAppendingPathComponent:@"insta9-timeline-v1"];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(clearAll:) name:@"IGClearFeedCache" object:nil];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (NSString *)pathForAccount:(NSString *)accountID {
    if (!accountID.length || accountID.length > 32 ||
        [accountID rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location != NSNotFound) return nil;
    return [_directory stringByAppendingPathComponent:accountID];
}

- (void)clearAll:(NSNotification *)note {
    dispatch_async(_io, ^{ [[NSFileManager defaultManager] removeItemAtPath:_directory error:nil]; });
}

- (void)removeAccount:(NSString *)accountID {
    NSString *path = [self pathForAccount:accountID];
    if (path) dispatch_async(_io, ^{ [[NSFileManager defaultManager] removeItemAtPath:path error:nil]; });
}

- (void)readForAccount:(NSString *)accountID completion:(void (^)(NSArray *))completion {
    NSString *path = [self pathForAccount:accountID];
    dispatch_async(_io, ^{
        NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
        id records = data.length && data.length <= 4194304 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSMutableArray *posts = [NSMutableArray array];
        if ([records isKindOfClass:[NSArray class]]) {
            for (NSDictionary *record in records) {
                if (![record isKindOfClass:[NSDictionary class]]) continue;
                IGMedia *post = [IGMedia mediaFromJSON:record];
                if ([record[@"preview"] isKindOfClass:[NSString class]]) post.previewURL = record[@"preview"];
                if (post.pk.length) [posts addObject:post];
                if (posts.count == IGSnapshotLimit) break;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(posts); });
    });
}

- (void)savePosts:(NSArray *)posts forAccount:(NSString *)accountID {
    NSString *path = [self pathForAccount:accountID];
    if (!path || !posts.count) return;
    NSMutableArray *records = [NSMutableArray array];
    for (IGMedia *post in posts) {
        [records addObject:IGPostRecord(post, YES)];
        if (records.count == IGSnapshotLimit) break;
    }
    dispatch_async(_io, ^{
        NSData *data = [NSJSONSerialization dataWithJSONObject:records options:0 error:nil];
        if (!data.length || data.length > 4194304) return;
        [[NSFileManager defaultManager] createDirectoryAtPath:_directory withIntermediateDirectories:YES attributes:nil error:nil];
        [data writeToFile:path options:NSDataWritingAtomic | NSDataWritingFileProtectionComplete error:nil];
    });
}
@end
