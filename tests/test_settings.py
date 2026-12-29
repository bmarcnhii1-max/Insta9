"""Offline source contracts; UIKit execution requires an iOS target."""
from pathlib import Path
import unittest

SRC = Path(__file__).resolve().parents[1] / "src"
settings = (SRC / "IGSettingsViewController.m").read_text(encoding="utf8")
loader = (SRC / "IGImageLoader.m").read_text(encoding="utf8")
theme = (SRC / "IGTheme.m").read_text(encoding="utf8")


class SettingsContracts(unittest.TestCase):
    def test_classic_selection_preserves_old_dark_preference(self):
        self.assertIn("2013", settings)
        self.assertIn("setThemeMode:", settings)
        self.assertIn('@"insta9.darkMode"', theme)
        self.assertIn("IGThemeModeClassic", theme)
        self.assertIn("postNotificationName:IGThemeDidChangeNotification", theme)

    def test_switch_and_notifications(self):
        self.assertIn('setBool:sender.on forKey:@"IGDataSaver"', settings)
        self.assertIn('boolForKey:@"IGDataSaver"', settings)
        for event in ("IGShowAccounts", "IGClearFeedCache"):
            self.assertIn(f'postNotificationName:@"{event}"', settings)

    def test_clear_refresh_waits_for_disk(self):
        self.assertIn("clearCachesWithCompletion:", settings)
        self.assertNotIn("dispatch_after", settings)
        self.assertIn("trimDiskCache", loader)
        self.assertIn("self.diskBytes > IGDiskLimit", loader)
        self.assertIn("self.fileCount > IGFileLimit", loader)
        self.assertIn("NSFileModificationDate", loader)
        self.assertIn("generation ==", loader)

    def test_download_measurement_excludes_cache_hits(self):
        self.assertIn("downloadSpeed", settings)
        start = loader.index("systemUptime")
        request = loader.index("sendSynchronousRequest:")
        self.assertLess(loader.index("dataWithContentsOfFile:"), start)
        self.assertLess(start, request)
        self.assertIn("systemUptime", loader[request:])
        self.assertNotIn("NSLog", loader)
