import unittest
from pathlib import Path

src = Path(__file__).resolve().parents[1] / "src"
ui = (src / "IGProfileViewController.m").read_text(encoding="utf8")
api = "".join(p.read_text(encoding="utf8") for p in src.glob("IGProfileAPI.m"))


class ProfileTests(unittest.TestCase):
    def test_follow_state_refresh(self):
        client = (src/'IGAPIClient.m').read_text(encoding='utf8').split('- (void)completeUserFetchWithUser:')[1].split('- (void)fetchReelsWithMaxId:')[0]
        self.assertTrue('user.outgoingRequest' in client and 'user.followingKnown' in client)
        self.assertTrue('self.user.followingKnown' in ui)

    def test_theme_visits_presented_screen_once(self):
        app = (src/'IGAppDelegate.m').read_text(encoding='utf8')
        self.assertTrue('presentingViewController == controller' in app)
    def test_inline_sections(self):
        for token in ('@"Изменить профиль"', 'openFriends', 'createTapped', 'statButtons', 'selectSection:',
                      'request != weakSelf.gridRequest', 'accountGeneration', 'isCurrentOwner'):
            self.assertTrue(token in ui, token)
        self.assertFalse('IGOwnerMenu' in ui)

    def test_guest_sections(self):
        for token in ('clips/user/', 'usertags/%@/feed/', 'paging_info','get_by_participants/', 'is_group'):
            self.assertTrue(token in api, token)
        for token in ('@"Написать"', 'openConversation', 'outgoingRequest', 'privateProfile', '@"Отметки"'):
            self.assertTrue(token in ui, token)
        self.assertFalse('sendDirect' in ui)

    def test_theme_hidden_tabs(self):
        app = (src / 'IGAppDelegate.m').read_text(encoding='utf8').split('- (void)themeDidChange')[1].split('- (void)sessionDidChange')[0]
        for token in ('isViewLoaded','childViewControllers','presentedViewController'):
            self.assertTrue(token in app, token)
        self.assertFalse('showMainInterface' in app)
        self.assertFalse('green:0.068' in (src/'IGTheme.m').read_text(encoding='utf8'))
    def test_profile_scrolls_as_one_grid(self):
        for token in ("UICollectionElementKindSectionHeader", "headerReferenceSize", "selfStrong.profileHeader addSubview:strip", "bioHeight", "sizeThatFits:"):
            self.assertTrue(token in ui, token)
        self.assertFalse("grid.origin.y += 96" in ui)
        self.assertFalse("size.height - top" in ui)

    def test_phone_tab_routes(self):
        app = (src / 'IGAppDelegate.m').read_text(encoding='utf8')
        self.assertTrue("UIUserInterfaceIdiomPhone" in app)
        self.assertTrue("openActivity" in app)
        self.assertFalse("tabs.viewControllers[2]" in app)
        self.assertTrue("@[homeNav, searchNav, reelsNav, directNav, profileNav]" in app)
    def test_private_grids(self):
        for token in ("feed/saved/posts/", "feed/only_me_feed/", 'item[@"media"]',
                      'json[@"max_id"]', 'json[@"next_max_id"]', 'performMethod:@"GET"'):
            self.assertIn(token, api)
        self.assertIn("fetchProfileArchive:", ui)

    def test_bio_only(self):
        self.assertIn("accounts/set_biography/", api)
        self.assertIn('"raw_text"', api)
        self.assertNotIn("accounts/edit_profile/", api)

    def test_confirm_upload(self):
        for key in ("accounts/change_profile_picture/", "media/configure_to_story/",
                    "uploadPhotoData:", "use_fbuploader", "media_transformation_info"):
            self.assertIn(key, api)
        handler = ui.partition("didDismissWithButtonIndex:")[2]
        self.assertIn("uploadProfilePhoto:", handler)
        before = handler.split("uploadProfilePhoto:")[0]
        self.assertIn("cancelButtonIndex", before)
        self.assertIn("isCurrentOwner", before)
