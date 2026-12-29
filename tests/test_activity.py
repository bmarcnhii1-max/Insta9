import unittest
from test_social_update import code

class Activity(unittest.TestCase):
    def test_expiry_without_network(self):
        header = code('NotesHeader')
        self.assertIn('selector:@selector(expireNotes:)',header)
        self.assertIn('note.expires > now',header)
        self.assertIn('UIApplicationDidBecomeActiveNotification',header)
    def test_story_scroll(self):
        source = code('StoryAudienceController')
        for token in ('scrollViewDidEndDecelerating:', 'scrollViewDidEndDragging:', 'generation != self->_generation', '_table.tableFooterView = nil', 'Пока нет просмотров'):
            self.assertIn(token, source)

    def test_notes(self):
        self.assertIn('notesFromJSON:', code('Models'))
        self.assertIn('xdt_create_inbox_tray_item', code('APIClient'))
        self.assertIn('accountGeneration', code('NotesHeader'))
        self.assertEqual(code('DirectViewControllers').count('self.visibleThreads[indexPath.row]'), 2)
    def test_phone_approval_requires_server_session(self):
        self.assertTrue('checkPhoneApproval' in code('LoginViewController'))
        api = code('APIClient')
        self.assertTrue('has_been_allowed.async' in api)
        check = api.split('- (void)checkPhoneApproval')[1].split('- (void)resolveTwoStep')[0]
        self.assertTrue('parseAuthorizationHeader:' in check and 'sessionid' in check)
        self.assertFalse('authDataFromLoginJSON:' in check)
        self.assertFalse('password:' in check)
    def test_visible_reposts(self):
        for name in ('FeedViewController','ReelsViewController','StoryViewerViewController'):
            self.assertTrue('@"Репост"' in code(name), name)
        self.assertTrue('IGRepostPanel show:self.media' in code('MediaDetailViewController'))
    def test_viewer_rows(self):
        self.assertTrue('IGStoryAudienceController' in code('StoryViewerViewController'))
        self.assertFalse('alert.tag == -1' in code('StoryViewerViewController'))
        self.assertTrue('storyViewerFromJSON' in code('StoryActions'))
        self.assertTrue('row[@"has_liked"]' in code('Models'))

    def test_inbox_pages(self):
        for token in ('oldest_cursor','page_scroll','@"older"','has_older'):
            self.assertTrue(token in code('DirectExtras'),token)
        self.assertTrue('loadOlderThreads' in code('DirectViewControllers'))

    def test_groups(self):
        self.assertTrue('create_group_thread/' in code('DirectExtras'))
        self.assertTrue('IGGroupComposer' in code('DirectViewControllers'))

    def test_avatars(self):
        self.assertTrue('profile_pic_url_hd' in code('Models'))
        self.assertTrue('senderAvatar' in code('DirectViewControllers'))

    def test_publish(self):
        self.assertTrue('IGStoryEditor' in code('ProfileViewController'))
        self.assertTrue('addStory' in code('ProfileViewController'))
        self.assertTrue('dismiss:picker completion:' in code('ProfileViewController'))

    def test_song_titles_only(self):
        self.assertTrue('music/trending/' in code('ProfileAPI'))
        self.assertFalse('progressive_download_url' in code('ProfileAPI'))
