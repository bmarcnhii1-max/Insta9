"""Offline source contracts; no iOS runtime or real credentials required."""
from pathlib import Path
import unittest

SRC = Path(__file__).resolve().parents[1] / "src"
SESSION = (SRC / "IGSession.m").read_text(encoding="utf-8")


class Accounts(unittest.TestCase):
    def test_migrate_in_place_and_restore(self):
        self.assertTrue("restoreSavedSession" in SESSION)
        self.assertTrue("SecItemUpdate" in SESSION)
        self.assertTrue("kSecMatchLimitAll" in SESSION)
        self.assertTrue("kSecAttrAccessibleWhenUnlockedThisDeviceOnly" in SESSION)

    def test_private_material_never_written_to_defaults(self):
        for line in SESSION.splitlines():
            if "setObject:" in line and "defaults" in line.lower():
                self.assertNotRegex(line, "private_key|ig_www_claim|ig_u_rur|session.mid|authorizationData")

    def test_logout_scoped_to_committed_account(self):
        logout = SESSION.partition("- (void)clearAuthorization {")[2].split("\n}", 1)[0]
        self.assertTrue("_activeAccount" in logout and "SecItemDelete" in logout)
        self.assertTrue("restoreSavedSession" in logout)

    def test_switch_and_add_do_not_delete_credentials(self):
        path = SRC / "IGAccountsViewController.m"
        self.assertTrue(path.exists())
        ui = path.read_text(encoding="utf-8")
        for marker in ("beginAddingAccount", "switchToAccount:", "IGSessionDidLoginNotification",
                       "IGSessionDidLogoutNotification"):
            self.assertIn(marker, ui)
        self.assertNotRegex(ui, "clearAuthorization|logoutWithCompletion")

    def test_switch_validates_before_reset_and_restores_session_only_cookies(self):
        switch = SESSION.partition("- (BOOL)switchToAccount:")[2].split("\n}", 1)[0]
        self.assertTrue("isEqualToString:userId" in switch)
        self.assertLess(switch.index("isEqualToString:userId"), switch.index("[self resetAccount]"))
        self.assertIn("cookie.isSessionOnly", switch)
        self.assertNotIn("NSHTTPCookieExpires", switch)


if __name__ == "__main__":
    unittest.main()
