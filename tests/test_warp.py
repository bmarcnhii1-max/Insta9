import unittest
from pathlib import Path

def src(name):
    path = Path("src", "IG" + name + ".m")
    return path.read_text(encoding="utf8") if path.exists() else ""

class Warp(unittest.TestCase):
    def test_local_media_exception(self):
        import plistlib
        ats = plistlib.loads(Path("Info.plist").read_bytes())["NSAppTransportSecurity"]
        self.assertEqual(ats, {"NSExceptionDomains": {"localhost": {"NSExceptionAllowsInsecureHTTPLoads": True}}})
        self.assertIn("http://localhost:", src("WarpMedia"))

    def test_private_transport(self):
        warp = src("Warp")
        for key in ("shiro_core_open(", "shiro_core_start(", "shiro_core_stop(", "SHIRO_UP",
                    "kSecAttrAccessibleWhenUnlockedThisDeviceOnly", "shiro_store_unpack", "shiro_wipe"):
            self.assertIn(key, warp)
        for key in ("shiro_core_start_packets", "utun", "shirod", "IGSession"):
            self.assertFalse(key in warp)

    def test_routes(self):
        self.assertTrue("IGWarpEnabled()" in src("APIClient"))
        self.assertTrue("IGWarpOpen(" in src("TLSClient"))
        for name in ("ImageLoader","AttachmentViewer","DirectViewControllers","MediaDetailViewController","StoryViewerViewController"):
            self.assertTrue("IGWarpMediaURL(" in src(name), name)
        self.assertTrue("INADDR_LOOPBACK" in src("WarpMedia"))

    def test_consent(self):
        for name in ("SettingsViewController","LoginViewController"):
            self.assertTrue("IGWarp" in src(name), name)
        self.assertTrue("Cloudflare" in src("WarpSettings"))
        self.assertFalse("logoutWithCompletion" in src("WarpSettings"))
