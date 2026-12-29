from pathlib import Path
import unittest


def source(name):
    return Path("src", "IG" + name + ".m").read_text(encoding="utf8")


class OfflineFeed(unittest.TestCase):
    def test_profile_rotation_and_safe_logout(self):
        profile = source("ProfileViewController")
        self.assertTrue("viewDidLayoutSubviews" in profile)
        self.assertTrue("invalidateLayout" in profile)
        self.assertFalse("logoutWithCompletion:" in profile)
        self.assertTrue("logoutWithCompletion:" in source("SettingsViewController"))

    def test_skip_redundant_keychain_updates(self):
        session = source("Session").split("- (void)updateMid:", 1)[1]
        self.assertTrue("isEqualToString:mid" in session)
        self.assertTrue("isEqualToString:rur" in session)
        self.assertTrue("isEqualToString:claim" in session)

    def test_photo_library_uses_popover_on_ipad(self):
        for name in ("ProfileViewController", "DirectViewControllers"):
            self.assertTrue("IGPhotoPicker" in source(name))
        picker = source("PhotoPicker")
        self.assertTrue("UIUserInterfaceIdiomPad" in picker)
        self.assertTrue("presentPopoverFromRect:" in picker)
        self.assertTrue("dismissPopoverAnimated:" in picker)

    def test_followers_resolved_in_one_batch(self):
        self.assertTrue("friendships/show_many/" in source("APIClient"))
        users = source("UserListViewController")
        self.assertTrue("mutualOnly" in users)
        self.assertFalse("fetchFollowingStateForUserId:" in users)

    def test_session_only_cookies(self):
        api = source("APIClient")
        self.assertFalse("NSHTTPCookieExpires:" in api)
        self.assertTrue("accountGeneration" in api)

    def test_detail_starts_on_selected_slide(self):
        self.assertTrue("initialSlide" in source("MediaDetailViewController"))
        self.assertTrue("initialSlide" in source("FeedViewController"))

    def test_account_scoped_cache(self):
        feed = source("FeedViewController")
        self.assertIn("IGFeedCache", feed)
        cache = source("FeedCache")
        for name in ("NSDataWritingFileProtectionComplete", "NSDataWritingAtomic",
                     "NSCachesDirectory", "IGClearFeedCache", "accountID", "30"):
            self.assertIn(name, cache)
        for name in ("authorizationData", "sessionid", "NSKeyedUnarchiver"):
            self.assertNotIn(name, cache)

    def test_preview_and_landscape(self):
        feed = source("FeedViewController")
        for item in ("previewURL", "IGDataSaver", "viewDidLayoutSubviews", "carouselItems",
                     "UIViewAnimationOptionTransitionCrossDissolve", "loadingPlaceholder"):
            self.assertTrue(item in feed, item)

    def test_no_cross_account_retries(self):
        api = source("APIClient")
        self.assertTrue("sessionGeneration" in api)
        self.assertFalse("|| http.statusCode == 429" in api)
        self.assertFalse("|| tlsStatus == 429" in api)

    def test_login_start_does_not_duplicate_feed_validation(self):
        app = source("AppDelegate")
        self.assertFalse("validateSessionWithCompletion:" in app)
        self.assertTrue("IGShowAccounts" in app)
        self.assertFalse("/tmp/insta9-session.json" in app)

    def test_import_reports_failure_without_exposing_server_text(self):
        app = source("AppDelegate").split("- (void)importSessionFileIfPresent")[1].split("- (void)themeDidChange")[0]
        self.assertIn("beginSessionImport", app)
        self.assertIn("finishSessionImport:", app)
        self.assertIn("!error", app)
        login = source("LoginViewController").split("- (void)finishSessionImport:")[1].split("\n}")[0]
        self.assertIn("setBusy:NO", login)
        self.assertNotIn("localizedDescription", login)
        self.assertIn("keychain", login)


if __name__ == "__main__":
    unittest.main()
