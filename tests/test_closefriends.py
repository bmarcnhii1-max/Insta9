"""Offline source contracts for the legacy Objective-C client."""
import unittest
from pathlib import Path

src = Path(__file__).resolve().parents[1] / "src"


def source(name):
    path = src / ("IGCloseFriends" + name + ".m")
    return path.read_text(encoding="utf8") if path.exists() else ""


class CloseFriendsTests(unittest.TestCase):
    def test_list_cursor_and_stale_pages(self):
        api = source("API")
        for part in ('endpoint:@"friendships/besties"', '@"rank_token"', 'params[@"max_id"]',
                     'json[@"next_max_id"]', 'json[@"users"]', 'userFromJSON:'):
            self.assertIn(part, api)
        ui = source("ViewController")
        self.assertIn("generation != self.generation", ui)
        self.assertIn("isEqualToString:cursor", ui)

    def test_search_checks_server_membership(self):
        self.assertIn("searchUsersForQuery:", source("ViewController"))
        api = source("API")
        self.assertIn('endpoint:@"friendships/show_many/"', api)
        self.assertIn('componentsJoinedByString:@","', api)
        self.assertIn('status[@"is_bestie"]', api)

    def test_confirm_and_require_matching_server_state(self):
        ui = source("ViewController")
        self.assertIn("UIAlertView", ui)
        self.assertLess(ui.index("cancelButtonIndex"), ui.index("setCloseFriend:"))
        api = source("API")
        for part in ('endpoint:@"friendships/set_besties/"', 'signed:YES',
                     'CLOSE_FRIENDS_V2_SEARCH', 'audience_manager',
                     '@"add": add ? @[userId] : @[]', '@"remove": add ? @[] : @[userId]',
                     'json[@"friendship_statuses"]', 'flag && flag.boolValue == add'):
            self.assertIn(part, api)
