"""Tests for universal share input & URL parser."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from cadence_server.link_parser import parse_share_input
from cadence_server.models import Platform


class LinkParserTests(unittest.TestCase):
    def test_youtube_watch_and_shorts_and_youtu_be(self) -> None:
        p1 = parse_share_input("https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc123&feature=share")
        self.assertEqual(p1.platform, Platform.YOUTUBE)
        self.assertEqual(p1.external_id, "dQw4w9WgXcQ")
        self.assertEqual(p1.url, "https://www.youtube.com/watch?v=dQw4w9WgXcQ")

        p2 = parse_share_input("Check this out! https://youtu.be/abcXYZ987?si=trackme")
        self.assertEqual(p2.platform, Platform.YOUTUBE)
        self.assertEqual(p2.external_id, "abcXYZ987")
        self.assertEqual(p2.url, "https://youtu.be/abcXYZ987")

        p3 = parse_share_input("https://youtube.com/shorts/shortID123?feature=shared")
        self.assertEqual(p3.platform, Platform.YOUTUBE)
        self.assertEqual(p3.external_id, "shortID123")

    def test_instagram_reel_with_caption(self) -> None:
        raw = "Watch this reel https://www.instagram.com/reel/C8xYz99AbCd/?igsh=MzRlODBiNWFlZA=="
        parsed = parse_share_input(raw)
        self.assertEqual(parsed.platform, Platform.INSTAGRAM)
        self.assertEqual(parsed.external_id, "C8xYz99AbCd")
        self.assertEqual(parsed.url, "https://www.instagram.com/reel/C8xYz99AbCd/")

    def test_spotify_url_and_uri(self) -> None:
        p1 = parse_share_input(
            "Listening to https://open.spotify.com/intl-en/track/4uLU6hMCjMI75M1A2tKUQC?si=999"
        )
        self.assertEqual(p1.platform, Platform.SPOTIFY)
        self.assertEqual(p1.external_id, "4uLU6hMCjMI75M1A2tKUQC")
        self.assertEqual(p1.url, "https://open.spotify.com/intl-en/track/4uLU6hMCjMI75M1A2tKUQC")

        p2 = parse_share_input("spotify:track:4uLU6hMCjMI75M1A2tKUQC")
        self.assertEqual(p2.platform, Platform.SPOTIFY)
        self.assertEqual(p2.external_id, "4uLU6hMCjMI75M1A2tKUQC")
        self.assertEqual(p2.url, "https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC")

    def test_apple_music_and_direct_flac_and_text_query(self) -> None:
        am = parse_share_input("https://music.apple.com/us/album/random-access/123456?i=789012")
        self.assertEqual(am.platform, Platform.APPLE_MUSIC)
        self.assertEqual(am.external_id, "789012")

        fl = parse_share_input("https://example.org/audio/track01.flac")
        self.assertEqual(fl.platform, Platform.DIRECT_AUDIO)

        tq = parse_share_input("Daft Punk - Instant Crush")
        self.assertEqual(tq.platform, Platform.TEXT_QUERY)
        self.assertEqual(tq.cleaned_query, "Daft Punk - Instant Crush")


if __name__ == "__main__":
    unittest.main()
