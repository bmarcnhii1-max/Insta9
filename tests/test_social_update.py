import unittest
from pathlib import Path

def code(name):
    return (Path(__file__).resolve().parents[1]/'src'/('IG'+name+'.m')).read_text(encoding='utf8')

class Social(unittest.TestCase):
    def tokens(self,name,*items):
        for token in items:
            self.assertTrue(token in code(name), token)

    def test_audience(self):
        self.tokens('Models','has_besties_media','audience','has_liked')
        self.tokens('FeedViewController','item.closeFriends')

    def test_mixed_audience(self):
        self.assertNotIn(': self.trayItem.closeFriends',code('StoryViewerViewController'))
        self.tokens('FeedCache','@"can_reshare":@(media.canReshare)','@"has_viewer_saved":@(media.saved)')
        self.tokens('Models','can_reshare','is_besties')

    def test_gestures(self):
        self.tokens('StoryViewerViewController','swipeStoryVertical:', 'self.authors.count > 1','showStoryViewers')

    def test_story_safety(self):
        self.tokens('StoryActions','list_reel_media_viewer','send_story_like','unsend_story_like')
        self.assertNotIn('composeReply:@"❤️"',code('StoryViewerViewController'))

    def test_direct(self):
        self.tokens('DirectViewControllers','IGChatImage','inputAccessoryView','attachment.media')
        self.tokens('AttachmentViewer','viewForZoomingInScrollView','maximumZoomScale')

    def test_recent(self):
        self.tokens('SearchViewController','recentKey','dsUserId','clearRecent','rangeOfString:')

    def test_reels(self):
        self.tokens('ReelsViewController','showReelDetails:', 'startFullscreen')
        self.assertNotIn('self.autoOpen = YES;',code('ReelsViewController').split('- (void)viewDidAppear')[0])

    def test_repost(self):
        self.tokens('ProfileAPI','media/create_note/v2/','media/configure_to_story/','unsave')
        self.assertNotIn('reshared_media_id',code('ProfileAPI'))
        self.tokens('MediaDetailViewController','confirmRepost','accountGeneration','Репост в профиль')
        for name in ('MediaDetailViewController','FeedViewController','ReelsViewController','StoryViewerViewController'):
            self.tokens(name,'IGRepostPanel')
            for token in ('storyReposted','Добавить в историю','@"В историю"', 'openRepost'):
                self.assertFalse(token in code(name),name)
