"""Offline source contracts; native execution requires the iOS target."""
import unittest
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "src"
UI = (SRC / "IGDirectViewControllers.m").read_text(encoding="utf-8")
API = "\n".join(p.read_text(encoding="utf-8") for p in SRC.glob("IGDirect*.m"))


class Direct(unittest.TestCase):
    def check(self, source, *tokens):
        for token in tokens:
            self.assertTrue(token in source, token)

    def test_reply_retains_target_and_context(self):
        self.check(API, "replied_to_item_id", "replied_to_client_context", "replied_to_message")
        self.check(UI, "replyTarget", "cancelReply", "sendDirectText:")

    def test_remove_own_reaction(self):
        self.check(API, "broadcast/reaction/", "sender_id", "original_message_client_context",
                   '@"deleted"', '@"created"')
        self.check(UI, "ownEmoji")

    def test_no_outgoing_receipts(self):
        self.check(API, "last_seen_at")
        for token in ("mark_seen", "/items/%@/seen/", "directSeen:", "markVisible"):
            self.assertFalse(token in API, token)
        self.assertTrue("controller.isViewLoaded && controller.view.window" in UI)

    def test_received_media_viewer(self):
        self.check(API, "media_share", "clip", "xma_clip", "carouselItems", "IGDirectAttachment")
        self.check(UI, "IGAttachmentViewer", "item.attachment")
        viewer = (SRC / "IGAttachmentViewer.m").read_text(encoding="utf8")
        for token in ("directAction", "IGAPIClient", "shareMediaId", "setLiked", "mark_seen"):
            self.assertFalse(token in viewer, token)

    def test_foreground_badge(self):
        self.check(UI, "pollInbox", "badgeValue", "fetchingInbox", "UIApplicationStateActive")
        self.check(API, 'Dict(raw[@"last_seen_at"])[viewer]', 'last[@"timestamp"]')

    def test_attachment_protocol(self):
        self.check(API, "/messenger_audio/", "/messenger_video/", "x-entity-length",
                   "offset", "attachment_fbid", "voice_attachment/", "raven_attachment/?video=1",
                   "waveform_sampling_frequency_hz", "video_result")
        self.assertNotIn("broadcast/configure_video/", API)

    def test_media_limits_and_cleanup(self):
        self.check(API, "recordForDuration:", "requestRecordPermission:", "AVFileTypeMPEG4",
                   "removeItemAtURL:", "UIApplicationWillResignActiveNotification",
                   "audio_src", "presentMoviePlayerViewControllerAnimated:")
        self.check(API, "IGMedia mediaFromJSON:", "media.videoURL")
        self.check((SRC / "IGModels.m").read_text(encoding="utf8"), "video_versions")
        self.check(UI, "attachmentError", "showAttachmentError")
