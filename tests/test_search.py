"""Offline source checks; UIKit is unavailable on the host."""
import unittest
from pathlib import Path

ui = (Path(__file__).resolve().parents[1] / "src" / "IGSearchViewController.m").read_text(encoding="utf8")


class SearchTests(unittest.TestCase):
    def test_handle_and_name_routes(self):
        submit = ui.split("- (void)searchBarSearchButtonClicked:")[1].split("\n}")[0]
        for token in ("whitespaceAndNewlineCharacterSet", 'hasPrefix:@"@"',
                      "substringFromIndex:1", "fetchUserByUsername:query",
                      "searchUsersForQuery:query", "initWithTag:query"):
            self.assertIn(token, submit)

    def test_invalidate_on_edit_mode_and_resubmit(self):
        for selector in ("textDidChange:", "- (void)modeChanged", "- (void)searchBarSearchButtonClicked:"):
            self.assertIn("[self resetResults]", ui.split(selector)[-1].split("\n}")[0])
        reset = ui.split("- (void)resetResults")[1].split("\n}")[0]
        self.assertIn("self.searchGeneration++", reset)
        self.assertIn("self.results = @[]", reset)
        self.assertIn("generation != self.searchGeneration", ui)

    def test_profile_identity(self):
        self.assertIn("if (!user.username.length) continue", ui)
        self.assertIn('characterSetWithCharactersInString:@"0123456789"', ui)
        select = ui.split("didSelectRowAtIndexPath:")[1]
        self.assertLess(select.index("self.results.count"), select.index("self.results[indexPath.row]"))
        self.assertIn("initWithUserId:userId username:user.username", select)
        self.assertIn("pushViewController:profile", select)
