// Offline standalone tool, linked with the production model and cache.
#import <Foundation/Foundation.h>
#import "IGFeedCache.h"
#import "IGModels.h"
#import "IGDirectAttachment.h"

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL line %d\n", __LINE__); exit(1); } } while (0)

int main(void) {
    @autoreleasepool {
        NSDictionary *video = @{@"video_versions":@[@{@"url":@"https://fixture.cdninstagram.com/test.mp4"}]};
        NSDictionary *photo = @{@"image_versions2":@{@"candidates":@[@{@"url":@"https://fixture.fbcdn.net/photo.jpg", @"width":@640}]}};
        IGDirectAttachment *reel = [IGDirectAttachment fromMessage:@{@"clip":@{@"clip":video}}];
        CHECK([reel.media.videoURL hasSuffix:@"test.mp4"]);
        IGUser *profile = [IGUser userFromJSON:@{@"user":@{@"pk_id":@123}}];
        CHECK([profile.pk isEqual:@"123"]);
        IGStoryTrayItem *friends = [IGStoryTrayItem trayItemFromJSON:@{@"has_besties_media":@1}];
        IGStoryItem *publicItem = [IGStoryItem storyItemFromJSON:@{@"audience":@"everyone"}];
        IGStoryItem *privateItem = [IGStoryItem storyItemFromJSON:@{@"audience":@"besties",@"has_liked":@1}];
        CHECK(friends.closeFriends && publicItem.hasAudience && !publicItem.closeFriends);
        CHECK(privateItem.closeFriends && privateItem.liked);
        NSDictionary *storyData = @{@"pk":@5,@"can_comment":@1,@"story_comments":@[@{@"text":@"public",@"user":@{@"username":@"viewer"}}],@"reply_text":@"private"};
        IGStoryItem *withComments = [IGStoryItem storyItemFromJSON:storyData];
        CHECK(withComments.canComment && withComments.publicComments.count == 1);
        CHECK([[(IGComment *)withComments.publicComments[0] text] isEqual:@"public"]);
        CHECK(![IGStoryItem storyItemFromJSON:@{@"comments_disabled":@1}].canComment);
        IGMedia *counts = [IGMedia mediaFromJSON:@{@"repost_count":@44,@"reshare_count":@123}];
        CHECK(counts.repostCount.integerValue == 44 && counts.shareCount.integerValue == 123 && !counts.saveCount);
        IGDirectThread *one = [IGDirectThread new], *two = [IGDirectThread new];
        one.threadId = @"111";
        two.threadId = @"222";
        NSArray *recipients = [IGDirectThread shareRecipients:@[one,two,one]];
        CHECK(recipients.count == 2 && recipients[0] == one && recipients[1] == two);
        two.threadId = @"222,333";
        CHECK((![IGDirectThread shareRecipients:@[one,two]]));
        NSDictionary *event = @{@"args":@{@"text":@"demo liked", @"profile_id":@42, @"profile_image":@"avatar", @"timestamp":@123}};
        IGNotificationItem *activity = [IGNotificationItem notificationFromJSON:event];
        CHECK([activity.text isEqual:@"demo liked"]);
        NSString *rich = @"{demo_1|000000|1|user?id=123|none}, {test.2|000000|1|user?id=456|none} and 12 others liked your story.";
        NSDictionary *likesEvent = @{@"args":@{@"rich_text":rich}};
        CHECK([[IGNotificationItem notificationFromJSON:likesEvent].text isEqual:@"demo_1, test.2 and 12 others liked your story."]);
        CHECK([[IGNotificationItem notificationFromJSON:@{@"text":@"{a|b} · 42"}].text isEqual:@"{a|b} · 42"]);
        CHECK([activity.userPk isEqual:@"42"] && [activity.profilePicURL isEqual:@"avatar"] && activity.timestamp == 123);
        NSDictionary *noteItem = @{@"note_dict":@{@"author_id":@7,@"note_id":@"a",@"text":@"hi",@"created_at":@100},
            @"pog_info":@{@"pog_users":@[@{@"id":@7,@"username":@"demo"}]}};
        NSDictionary *tray = @{@"data":@{@"tray":@{@"inbox_tray_items":@[noteItem,noteItem,[NSNull null]]}}};
        NSArray *notes = [IGNote notesFromJSON:tray now:200];
        CHECK(notes.count == 1 && [[(IGNote *)notes[0] author].username isEqual:@"demo"]);
        CHECK([IGNote notesFromJSON:tray now:86500].count == 0);
        CHECK(![IGNote notesFromJSON:@{} now:200]);
        CHECK([[IGNotificationItem notificationFromJSON:@{@"args":@[@{@"text":@"legacy"}]}].text isEqual:@"legacy"]);
        NSDictionary *nextPage = @{@"paging_info":@{@"max_id":@5678}};
        CHECK([[IGFeedPage nextReelCursor:nextPage current:@"123"] isEqual:@"5678"]);
        CHECK(![IGFeedPage nextReelCursor:nextPage current:@"5678"].length);
        CHECK([[IGFeedPage nextReelCursor:@{@"next_max_id":@"next"} current:@""] isEqual:@"next"]);
        NSDictionary *lastPage = @{@"more_available":@0,@"next_max_id":@"end"};
        CHECK(![IGFeedPage nextReelCursor:lastPage current:@""].length);
        IGStoryViewerRow *likedRow = [IGStoryViewerRow storyViewerFromJSON:@{@"user":@{@"username":@"demo", @"profile_pic_url_hd":@"test"},@"has_liked":@1}];
        CHECK(likedRow.liked && [likedRow.user.profilePicURL isEqual:@"test"]);
        CHECK(![IGStoryViewerRow storyViewerFromJSON:@{@"username":@"unknown"}].liked);
        IGMedia *restricted = [IGMedia mediaFromJSON:@{@"user":@{@"is_private":@1},@"has_viewer_saved":@1}];
        CHECK(restricted.saved && !restricted.canReshare);
        IGUser *pending = [IGUser userFromJSON:@{@"pk":@"123",@"is_private":@1,@"friendship_status":@{@"following":@0,@"outgoing_request":@1}}];
        CHECK(pending.privateProfile && pending.outgoingRequest && !pending.following);
        NSDictionary *profileOnly = @{@"user":@{@"is_private":@0},@"can_reshare":@1,@"can_reshare_to_story":@0};
        CHECK([IGMedia mediaFromJSON:profileOnly].canReshare);
        NSDictionary *cropped = @{@"cover_media":@{@"cropped_image_version":@{@"url":@"https://example.org/crop"}}};
        CHECK([[IGHighlight highlightFromJSON:cropped].coverURL isEqual:@"https://example.org/crop"]);
        NSDictionary *pvp = @{@"cover_media_cropped_pvp":@{@"url":@"https://example.org/pvp"}};
        CHECK([[IGHighlight highlightFromJSON:pvp].coverURL isEqual:@"https://example.org/pvp"]);
        NSDictionary *fallbackCover = @{@"cover_media":[NSNull null],@"items":@[@{@"image_versions2":@{@"candidates":@[@{@"url":@"https://example.org/first",@"width":@150}]}}]};
        CHECK([[IGHighlight highlightFromJSON:fallbackCover].coverURL isEqual:@"https://example.org/first"]);
        puts("PASS: story audience, liked, private reshare guard and saved state");
        IGDirectThread *group = [IGDirectThread threadFromJSON:@{@"thread_title":@"Demo", @"users":@[
            @{@"pk_id":@123, @"username":@"alice"}, [NSNull null], @{@"pk":@456, @"username":@"bob"}]}];
        CHECK(group.participants.count == 2 && [group.title isEqual:@"Demo"]);
        CHECK([[(IGUser *)group.participants[1] pk] isEqual:@"456"]);
        IGDirectAttachment *partial = [IGDirectAttachment fromMessage:@{@"clip":@{@"clip":@{@"id":@"123_42"}}}];
        CHECK([partial.postID isEqual:@"123"]);
        IGDirectAttachment *movie = [IGDirectAttachment fromMessage:@{@"xma_clip":@[@{@"preview_url":@"https://fixture.fbcdn.net/stream", @"preview_url_mime_type":@"video/mp4"}]}];
        CHECK([movie.media.videoURL hasSuffix:@"/stream"]);
        IGDirectAttachment *single = [IGDirectAttachment fromMessage:@{@"media":photo}];
        CHECK([single.media.imageURL hasSuffix:@"photo.jpg"]);
        IGDirectAttachment *shared = [IGDirectAttachment fromMessage:@{@"media_share":@{@"carousel_media":@[photo,video]}}];
        CHECK(shared.media.carouselItems.count == 2);
        IGDirectAttachment *linked = [IGDirectAttachment fromMessage:@{@"xma_clip":@[@{@"target_url":@"https://www.instagram.com/reel/BA/?test=1"}]}];
        CHECK([linked.postID isEqual:@"64"]);
        CHECK(![IGDirectAttachment fromMessage:@{@"visual_media":@{@"media":photo}}]);
        CHECK(![IGDirectAttachment fromMessage:@{@"text":@"test"}]);
        CHECK(![IGDirectAttachment fromMessage:@{@"xma_clip":@[@{@"target_url":@"https://example.invalid/reel/BA/"}]}]);
        puts("PASS: Direct photo, nested Reel, album, shortcode, private and invalid cases");
        IGFeedCache *cache = [IGFeedCache sharedCache];
        NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
        [cache setValue:directory forKey:@"directory"];
        NSDictionary *images = @{@"candidates":@[
            @{@"url":@"https://example.invalid/full", @"width":@1080, @"height":@1350},
            @{@"url":@"https://example.invalid/small", @"width":@480, @"height":@600}]};
        NSDictionary *album = @{@"pk":@"42", @"code":@"fixture", @"media_type":@8,
            @"user":@{@"pk":@"10", @"username":@"test"}, @"carousel_media":@[
                @{@"pk":@"7", @"image_versions2":images},
                @{@"pk":@"8", @"media_type":@2, @"video_versions":@[@{@"url":@"https://example.invalid/movie"}]}]};
        IGMedia *post = [IGMedia mediaFromJSON:album];
        CHECK(post.carouselItems.count == 2 && [post.previewURL hasSuffix:@"/small"]);
        CHECK([post.imageURL hasSuffix:@"/full"] && [post.mediaId isEqual:@"42_10"]);
        NSMutableArray *posts = [NSMutableArray arrayWithObject:post];
        for (int i = 1; i <= 35; i++) [posts addObject:[IGMedia mediaFromJSON:@{@"pk":@(100 + i), @"image_versions2":images}]];
        [cache savePosts:posts forAccount:@"101"];
        [cache savePosts:@[post] forAccount:@"102"];
        [cache readForAccount:@"101" completion:^(NSArray *restored) {
            CHECK(restored.count == 30);
            IGMedia *first = restored[0];
            CHECK([first.code isEqual:@"fixture"] && first.carouselItems.count == 2);
            CHECK([first.previewURL hasSuffix:@"/small"]);
            IGMedia *second = first.carouselItems[1];
            CHECK(second.isVideo && [second.pk isEqual:@"8"]);
            [cache removeAccount:@"101"];
            [cache readForAccount:@"101" completion:^(NSArray *removed) { CHECK(!removed.count); }];
            [cache readForAccount:@"102" completion:^(NSArray *other) {
                CHECK(other.count == 1);
                [[NSNotificationCenter defaultCenter] postNotificationName:@"IGClearFeedCache" object:nil];
                [cache readForAccount:@"102" completion:^(NSArray *cleared) {
                    CHECK(!cleared.count && ![[NSFileManager defaultManager] fileExistsAtPath:directory]);
                    puts("PASS: carousel, 30 post limit, account separation, removal, clear");
                    exit(0);
                }];
            }];
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ exit(2); });
    }
    dispatch_main();
}
