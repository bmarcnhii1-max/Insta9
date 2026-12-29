"""Offline source contracts; UIKit behavior requires a device."""
from pathlib import Path
import unittest

SRC = Path(__file__).resolve().parents[1] / "src"
MODEL = (SRC / "IGModels.m").read_text(encoding="utf8").split("@implementation IGMedia")[1].split("@end")[0]
DETAIL = (SRC / "IGMediaDetailViewController.m").read_text(encoding="utf8")


class CarouselTests(unittest.TestCase):
    def test_ordered_children_and_feed_cover(self):
        for token in ('IGArr(media[@"carousel_media"])', 'includeChildren:NO',
                      '[items addObject:child]', 'm.imageURL = cover.imageURL',
                      'm.previewURL = cover.previewURL', 'w < bestWidth'):
            self.assertIn(token, MODEL, token)

    def test_swipe_preserves_zoom_and_rejects_stale_images(self):
        for token in ('UISwipeGestureRecognizerDirectionLeft', 'UISwipeGestureRecognizerDirectionRight',
                      'zoomScale > 1.01', 'currentItem == item', 'self.counter.text',
                      'self.currentItem.videoURL'):
            self.assertIn(token, DETAIL, token)

    def test_link_uses_post_and_save_uses_selection(self):
        for token in ('self.media.code', 'https://www.instagram.com/p/%@/',
                      'generalPasteboard', 'IGMedia *item = self.currentItem',
                      'UIImageWriteToSavedPhotosAlbum', 'UIVideoAtPathIsCompatibleWithSavedPhotosAlbum',
                      'UISaveVideoAtPathToSavedPhotosAlbum', 'removeItemAtPath:',
                      'didFinishSavingWithError:', 'Настройки'):
            self.assertIn(token, DETAIL, token)


if __name__ == "__main__":
    unittest.main()
