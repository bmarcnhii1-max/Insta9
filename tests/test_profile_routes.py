from pathlib import Path
import unittest

def source(name):
    return (Path(__file__).parents[1]/'src'/('IG'+name+'.m')).read_text(encoding='utf8')

class Routes(unittest.TestCase):
    def test_direct_profiles(self):
        self.assertTrue('t.participants =' in source('Models'))
        ui = source('DirectViewControllers')
        self.assertTrue('self.navigationItem.titleView =' in ui)
        self.assertTrue('IGProfileViewController alloc' in ui)
        self.assertTrue('item.sharedProfile' in ui)
        self.assertTrue('raw[@"profile"]' in source('DirectExtras'))
    def test_profile(self):
        self.assertTrue('user[@"pk_id"]' in source('Models'))
        self.assertTrue('Профиль недоступен' in source('APIClient'))

    def test_stories(self):
        lookup = source('ProfileViewController').split('self.userId = user.pk;')[1].split('}];')[0]
        self.assertTrue('[self loadHighlights]' in lookup)
        self.assertTrue('avatarRing addGestureRecognizer:' in source('ProfileViewController'))
        self.assertTrue('json[@"reels_media"]' in source('APIClient'))
        self.assertTrue('hasPrefix:@"highlight:"' in source('ProfileViewController'))

    def test_friends(self):
        self.assertTrue('IGCloseFriendsViewController alloc' in source('ProfileViewController'))
        self.assertTrue('self.owner isEqual:[IGSession sharedSession].dsUserId' in source('CloseFriendsViewController'))

    def test_reel(self):
        for field in ('preview_url_mime_type','media_id','video_url'):
            self.assertTrue(field in source('DirectAttachment'), field)
