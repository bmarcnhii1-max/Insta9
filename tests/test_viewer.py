"""Offline source contracts for the legacy UIKit viewer."""
import unittest
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "src"
viewer = (SRC / "IGStoryViewerViewController.m").read_text(encoding="utf8")
reels = (SRC / "IGReelsViewController.m").read_text(encoding="utf8")


class ViewerTests(unittest.TestCase):
    def test_reel_shortcuts(self):
        for token in ('numberOfTapsRequired = 2','!clip.userLiked','hideClip','IGHiddenReels','secondFile','prefetchOffset:2'):
            self.assertTrue(token in viewer, token)
        self.assertTrue('IGHiddenReels' in reels)
        direct = (SRC / 'IGDirectViewControllers.m').read_text(encoding='utf8')
        self.assertTrue('IGPinnedThreads' in direct and 'pinThread:' in direct)
    def test_first_visible_playable_clip_only(self):
        for token in ("viewDidAppear:", "openFirstClipIfReady", "self.autoOpen = NO",
                      "self.view.window", "initWithClips:playable"):
            self.assertTrue(token in reels, token)

    def test_prefetch_bounded_and_cancelled(self):
        self.assertEqual(viewer.count("[MPMoviePlayerController alloc]"), 1)
        for token in ('boolForKey:@"IGDataSaver"', "didReceiveMemoryWarning",
                      "cancelPrefetch", "expectedContentLength", "didReceiveData:"):
            self.assertTrue(token in viewer, token)

    def test_story_clock_and_hold(self):
        for token in ("UILongPressGestureRecognizer", "UIGestureRecognizerStateCancelled",
                      "currentPlaybackTime", "self.moviePlayer.duration", "segments",
                      "[self.advanceTimer invalidate]", "self.photoElapsed"):
            self.assertTrue(token in viewer, token)

    def test_actions(self):
        for token in ("setLiked:", "IGCommentsViewController", "IGSharePanel",
                      "replyToStory:", '@"highlight:'):
            self.assertTrue(token in viewer, token)
        panel = (SRC / "IGSharePanel.m").read_text(encoding="utf8")
        for token in ("directInboxCursor:", "shareMediaId:", "sendSelected", "UISearchBar", "UICollectionView", "accountGeneration"):
            self.assertTrue(token in panel,token)
        actions = (SRC / "IGStoryActions.m").read_text(encoding="utf8")
        for token in ("broadcast/reel_share/", "recipient_users", "media_id", "reel_id", "text"):
            self.assertTrue(token in actions, token)

    def test_return_from_modal_does_not_reopen_viewer(self):
        self.assertTrue("self.tabBarController.selectedViewController" in reels)
        self.assertTrue("self.returningFromComments = NO" in viewer)

    def test_reel_cursor_survives_overlap(self):
        api = (SRC / "IGAPIClient.m").read_text(encoding="utf8")
        self.assertIn('@"clips/connected/"',api)
        self.assertIn('@"clips/discover/"',api)
        self.assertIn('performMethod:@"POST" endpoint:reelPath',api)
        self.assertTrue("nextReelCursor" in api)
        self.assertNotIn("self.medias.count > before ? nextMaxId",reels)
        self.assertTrue("loadNextPage" in reels)

    def test_reel_controls(self):
        self.assertIn('shareRecipients:',(SRC / 'IGSharePanel.m').read_text(encoding='utf8'))
        self.assertIn('story.publicComments',(SRC / 'IGCommentsViewController.m').read_text(encoding='utf8'))
        for token in ('currentPlaybackRate','UISlider','seekEnd','IGRepostPanel','setSaved:', 'storyComments'):
            self.assertTrue(token in viewer,token)
        panel = (SRC / 'IGSharePanel.m').read_text(encoding='utf8')
        for token in ('sendNext','_chosen.count','_queue','_account !='):
            self.assertTrue(token in panel,token)

    def test_prefetch_cleanup_and_fallback(self):
        for token in ("data.length > self.expected - self.buffer.length",
                      "self.buffer.length == self.expected", "retryRemote",
                      "removeItemAtURL:self.cachedFile", "removeItemAtURL:self.playingFile"):
            self.assertTrue(token in viewer, token)
