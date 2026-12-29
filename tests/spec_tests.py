import base64, json, sys, unittest
sys.path.insert(0, "tools")
import igproto

class TestPureLogic(unittest.TestCase):
    def test_jazoest_sums_phone_id(self):
        # instagrapi generate_jazoest: "2" + sum(ord(c) for c in symbols)
        self.assertEqual(igproto.jazoest("abc"), "2" + str(97 + 98 + 99))

    def test_quote_plus_space_and_slash(self):
        self.assertEqual(igproto.quote_plus("a b/c"), "a+b%2Fc")

    def test_signed_body_shape(self):
        self.assertEqual(igproto.signed_body("{}"), "signed_body=SIGNATURE.%7B%7D")

    def test_build_authorization_roundtrip(self):
        data = {"ds_user_id": "123", "sessionid": "abc"}
        header = igproto.build_authorization(data)
        self.assertTrue(header.startswith("Bearer IGT:2:"))
        self.assertEqual(igproto.parse_authorization(header), data)

    def test_parse_authorization_known_vector(self):
        raw = base64.b64encode(json.dumps({"ds_user_id": "42"}).encode()).decode()
        self.assertEqual(igproto.parse_authorization("Bearer IGT:2:" + raw), {"ds_user_id": "42"})

    def test_classify_checkpoint(self):
        obj = {"error_type": "checkpoint_required", "status": "fail", "message": "checkpoint"}
        self.assertEqual(igproto.classify_error(obj, 400), "checkpoint")

    def test_classify_two_factor(self):
        obj = {"error_type": "two_factor_required", "status": "fail"}
        self.assertEqual(igproto.classify_error(obj, 400), "two_factor")

    def test_classify_login_required(self):
        obj = {"error_type": "login_required", "status": "fail"}
        self.assertEqual(igproto.classify_error(obj, 401), "login_required")

    def test_classify_rate_limit_by_status(self):
        self.assertEqual(igproto.classify_error({}, 429), "rate_limited")

    def test_classify_bad_password(self):
        obj = {"error_type": "bad_password", "status": "fail"}
        self.assertEqual(igproto.classify_error(obj, 400), "bad_password")

    def test_flatten_media_picks_largest_image_le_1080(self):
        media = {
            "pk": 111, "id": "111_222", "like_count": 5,
            "caption": {"text": "hi"},
            "user": {"pk": 222, "username": "bob", "profile_pic_url": "http://x/p.jpg"},
            "image_versions2": {"candidates": [
                {"width": 320, "height": 320, "url": "http://x/320.jpg"},
                {"width": 1080, "height": 1080, "url": "http://x/1080.jpg"},
                {"width": 2000, "height": 2000, "url": "http://x/2000.jpg"},
            ]},
        }
        flat = igproto.flatten_media(media)
        self.assertEqual(flat["pk"], "111")
        self.assertEqual(flat["username"], "bob")
        self.assertEqual(flat["image_url"], "http://x/1080.jpg")
        self.assertEqual(flat["caption"], "hi")
        self.assertFalse(flat["is_video"])

    def test_flatten_video_media(self):
        media = {
            "pk": "9", "media_type": 2,
            "user": {"pk": 1, "username": "ann"},
            "image_versions2": {"candidates": [{"width": 640, "height": 640, "url": "http://x/a.jpg"}]},
            "video_versions": [{"width": 640, "height": 640, "url": "http://x/v.mp4", "type": 101}],
        }
        flat = igproto.flatten_media(media)
        self.assertTrue(flat["is_video"])
        self.assertEqual(flat["video_url"], "http://x/v.mp4")

    def test_flatten_user_short(self):
        u = igproto.flatten_user({"pk": 7, "username": "zed", "full_name": "Zed Z", "profile_pic_url": "http://x/z.jpg"})
        self.assertEqual(u, {"pk": "7", "username": "zed", "full_name": "Zed Z", "profile_pic_url": "http://x/z.jpg"})

    def test_flatten_direct_thread(self):
        th = {
            "thread_id": "t1", "thread_title": "",
            "users": [{"pk": 5, "username": "kim"}],
            "last_permanent_item": {"text": "yo", "item_type": "text", "timestamp": 1893456000000},
        }
        flat = igproto.flatten_direct_thread(th)
        self.assertEqual(flat["thread_id"], "t1")
        self.assertEqual(flat["title"], "kim")
        self.assertEqual(flat["last_text"], "yo")

    def test_classify_nested_checkpoint(self):
        obj = {"status": "fail", "two_factor_info": {"checkpoint": "x checkpoint_required"}}
        self.assertIn(igproto.classify_error(obj, 400), ("checkpoint", "api_error"))
        obj2 = {"status": "fail", "error": {"type": "checkpoint_required"}}
        self.assertEqual(igproto.classify_error(obj2, 400), "checkpoint")

    def test_extract_two_factor_identifier_nested(self):
        obj = {"status": "fail", "two_factor_info": {"two_factor_identifier": "ABC123"}}
        self.assertEqual(igproto.extract_two_factor_identifier(obj), "ABC123")
        self.assertEqual(igproto.extract_two_factor_identifier({"a": [{"b": "x"}]}), "")

    def test_flatten_media_null_fields_do_not_crash(self):
        media = {
            "pk": None, "id": "555_9", "like_count": None, "caption": None,
            "user": {"pk": None, "id": 9, "username": None},
            "image_versions2": {"candidates": [
                {"width": None, "height": None, "url": "http://x/bad.jpg"},
                {"width": 640, "height": 640, "url": "http://x/ok.jpg"},
            ]},
            "video_versions": [{"url": None, "type": None}],
        }
        flat = igproto.flatten_media(media)
        self.assertEqual(flat["pk"], "555")
        self.assertEqual(flat["image_url"], "http://x/ok.jpg")
        self.assertEqual(flat["like_count"], 0)
        self.assertEqual(flat["username"], "")

    def test_flatten_direct_thread_null_username_skipped(self):
        th = {"thread_id": "t", "users": [{"username": None}, {"username": "kim"}],
              "last_permanent_item": {"text": None}}
        flat = igproto.flatten_direct_thread(th)
        self.assertEqual(flat["title"], "kim")
        self.assertEqual(flat["last_text"], "")

    def test_timeline_feed_payload_shape(self):
        payload = igproto.timeline_feed_payload(reason="pull_to_refresh", max_id=None,
                                                 uuid="u1", phone_id="p1", timezone_offset="-14400",
                                                 timezone_name="America/New_York",
                                                 client_session_id="s1", request_id="r1",
                                                 bloks_versioning_id="b1", now_ms="1893456000000")
        self.assertEqual(payload["reason"], "pull_to_refresh")
        self.assertEqual(payload["is_pull_to_refresh"], "1")
        self.assertEqual(payload["device_id"], "u1")
        self.assertNotIn("max_id", payload)
        page2 = igproto.timeline_feed_payload(reason="pagination", max_id="M1",
                                              uuid="u1", phone_id="p1", timezone_offset="-14400",
                                              timezone_name="America/New_York",
                                              client_session_id="s1", request_id="r1",
                                              bloks_versioning_id="b1", now_ms="1893456000000")
        self.assertEqual(page2["reason"], "pagination")
        self.assertEqual(page2["max_id"], "M1")
        self.assertEqual(page2["is_pull_to_refresh"], "0")

class AppContracts(unittest.TestCase):
    def test_feed_lookahead(self):
        feed = self.source("FeedViewController")
        self.assertTrue("insertRowsAtIndexPaths:" in feed)
        self.assertTrue("self.batchTarget" in feed)
        self.assertTrue("prefetchAfterRow:" in feed)
        self.assertFalse("remaining < 600" in feed)
        self.assertFalse("One page per explicit tap" in feed)

    def test_avatar_isolation(self):
        self.assertTrue("maxPixel <= 128" in self.source("ImageLoader"))
        self.assertTrue("loadVisibleAvatars" in self.source("FeedViewController"))

    def test_timeline_sends_cursor_as_form_field(self):
        api = self.source("APIClient")
        timeline = api.split("- (void)fetchFeedWithMaxId:", 1)[1].split("- (void)completeUserFetch", 1)[0]
        self.assertTrue('endpoint:@"feed/timeline/" params:nil data:data signed:NO' in timeline)
        self.assertFalse("bodyOverride:" in timeline)
        self.assertTrue('data[@"max_id"] = maxId' in timeline)
        self.assertTrue('data[@"seen_posts"]' in timeline)

    def test_feed_footer(self):
        self.assertTrue("tableFooterView" in self.source("FeedViewController"))

    def source(self, name):
        with open("src/IG" + name + ".m", encoding="utf8") as f:
            return f.read()

    def test_feed_progress(self):
        feed = self.source("FeedViewController")
        self.assertTrue("[seen addObject:key]" in feed)
        self.assertTrue("self.emptyPages >= 2" in feed)
        self.assertFalse("isEqualToString:self.nextMaxId" in feed)

    def test_clips(self):
        viewer = self.source("StoryViewerViewController")
        for token in ("DirectionUp", "DirectionDown", "fetchReelsWithMaxId:", "self.loading", "[self.moviePlayer stop]", "[player play]"):
            self.assertTrue(token in viewer, token)

    def test_story_navigation(self):
        viewer = self.source("StoryViewerViewController")
        self.assertTrue("initWithTrayItems:" in self.source("FeedViewController"))
        self.assertTrue("weakSelf.generation != generation" in viewer)
        self.assertTrue("initWithTrayItem:" in viewer)

    def test_direct_lifecycle(self):
        chat = self.source("DirectViewControllers")
        for token in ("TimeInterval:30", "UIApplicationStateActive", "[self.messageTimer invalidate]", "reloadPending", "followBottom"):
            self.assertTrue(token in chat, token)

    def test_release(self):
        self.assertFalse("insta9-creds" in self.source("LoginViewController"))
        for name in ("DirectViewControllers", "MediaDetailViewController"):
            self.assertFalse(".log\"" in self.source(name))
        source = self.source("AppDelegate") + self.source("APIClient")
        for token in ("insta9-shot", "insta9-try", "insta9-sendresp", "insta9-reels.json", "caaLog:", "insta9-import.log"):
            self.assertFalse(token in source, token)
        self.assertTrue("UIApplicationDidReceiveMemoryWarningNotification" in self.source("ImageLoader"))

    def test_ios6_bar_guards(self):
        for name in ("AppDelegate", "SearchViewController", "Theme"):
            for line in self.source(name).splitlines():
                if ".barTintColor =" in line or " setBarTintColor:" in line:
                    self.assertTrue("Selector:" in line, line)

    def test_reels_single_owner(self):
        reels = self.source("ReelsViewController")
        self.assertTrue("pendingSelection" in reels)
        self.assertFalse("isEqualToString:self.nextMaxId" in reels)

    def test_chat_transient_error(self):
        self.assertTrue("NSURLErrorDomain" in self.source("DirectViewControllers"))

if __name__ == "__main__":
    unittest.main()
