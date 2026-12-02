#!/usr/bin/env python3
"""Offline checks for immich-takeout.py's sidecar pairing (no Immich call).

Run: python3 home/modules/local-llm/immich-takeout.test.py
"""
import importlib.util
import os
import unittest

spec = importlib.util.spec_from_file_location(
    "takeout", os.path.join(os.path.dirname(os.path.abspath(__file__)), "immich-takeout.py")
)
t = importlib.util.module_from_spec(spec)
spec.loader.exec_module(t)


class Pairing(unittest.TestCase):
    def test_sidecar_names(self):
        self.assertEqual(t.sidecar_parts("IMG_1.JPG.supplemental-metadata.json"), ("IMG_1.JPG", 0))
        self.assertEqual(t.sidecar_parts("IMG_1.JPG.supplemental-metadata(2).json"), ("IMG_1.JPG", 2))
        self.assertEqual(t.sidecar_parts("IMG_1.JPG.supplemental-me.json"), ("IMG_1.JPG", 0))
        self.assertEqual(t.sidecar_parts("IMG_1.JPG.s.json"), ("IMG_1.JPG", 0))
        self.assertEqual(t.sidecar_parts("IMG_1.JPG(1).json"), ("IMG_1.JPG", 1))
        self.assertEqual(t.sidecar_parts("IMG_1.JPG.json"), ("IMG_1.JPG", 0))
        self.assertIsNone(t.sidecar_parts("metadata.json"))
        self.assertIsNone(t.sidecar_parts("IMG_1.JPG"))

    def test_media_names(self):
        self.assertEqual(t.media_parts("IMG_1(1).JPG"), ("IMG_1.JPG", 1))
        self.assertEqual(t.media_parts("IMG_1-edited.JPG"), ("IMG_1.JPG", 0))
        self.assertEqual(t.media_parts("IMG_1.JPG"), ("IMG_1.JPG", 0))

    def test_pair(self):
        long = "PXL_20210704_123456789.PORTRAIT-01.COVER_long_name"
        media = [
            "IMG_1.JPG", "IMG_1-edited.JPG", "IMG_1(1).JPG", "IMG_2.HEIC", "IMG_2.MP4",
            long + ".jpg", "IMG_3.JPG", "IMG_10.JPG",
        ]
        sides = [
            "IMG_1.JPG.supplemental-metadata.json",
            "IMG_1.JPG.supplemental-metadata(1).json",
            "IMG_2.HEIC.supplemental-metadata.json",
            (long + ".jpg.supplemental-metadata.json")[:46] + ".json",
            "IMG_1.json",  # must not take IMG_10.JPG over IMG_1.JPG
            "metadata.json",
        ]
        got = t.pair(media, sides)
        self.assertEqual(got["IMG_1.JPG"], sides[0])
        self.assertEqual(got["IMG_1-edited.JPG"], sides[0])
        self.assertEqual(got["IMG_1(1).JPG"], sides[1])
        self.assertEqual(got["IMG_2.HEIC"], sides[2])
        self.assertEqual(got["IMG_2.MP4"], sides[2])  # live photo video
        self.assertEqual(got[long + ".jpg"], sides[3])
        self.assertNotIn("IMG_3.JPG", got)
        self.assertNotIn("IMG_10.JPG", got)

    def test_excluded(self):
        for path in ("Google Photos/Bin/IMG_1.JPG", "Google Photos/Trash/a.mp4",
                     "Google Photos/Photos from 2024/Screenshot_2024.jpg",
                     "Google Photos/Photos from 2024/Screen_Recording_1.mp4",
                     "Google Photos/Photos from 2024/Screen Shot 2024.png"):
            self.assertTrue(t.EXCLUDED.search(path), path)
        for path in ("Google Photos/Binoculars trip/IMG_1.JPG",
                     "Google Photos/Photos from 2024/IMG_1.JPG",
                     "Google Photos/Cabin/IMG_2.JPG"):
            self.assertFalse(t.EXCLUDED.search(path), path)

    def test_geo(self):
        self.assertIsNone(t.geo({"geoData": {"latitude": 0.0, "longitude": 0.0}}))
        self.assertEqual(t.geo({"geoData": {"latitude": 1.5, "longitude": 2.5}}), (1.5, 2.5))
        self.assertEqual(
            t.geo({"geoData": {"latitude": 0, "longitude": 0},
                   "geoDataExif": {"latitude": -6.2, "longitude": 106.8}}),
            (-6.2, 106.8),
        )


if __name__ == "__main__":
    unittest.main()
