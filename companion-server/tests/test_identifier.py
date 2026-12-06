"""Tests for intelligent track identification across platforms."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from cadence_server.identifier import TrackIdentifier, clean_music_title, split_artist_title
from cadence_server.link_parser import parse_share_input


class FakeHttpClient:
    def __init__(self, json_map: dict[str, Any] | None = None, text_map: dict[str, str] | None = None) -> None:
        self.json_map = json_map or {}
        self.text_map = text_map or {}

    def get_json(self, url: str, headers: dict[str, str] | None = None) -> Any:  # noqa: ARG002
        for prefix, payload in self.json_map.items():
            if prefix in url:
                return payload
        raise RuntimeError(f"Unmocked JSON URL: {url}")

    def get_text(self, url: str, headers: dict[str, str] | None = None) -> tuple[str, str]:  # noqa: ARG002
        for prefix, html in self.text_map.items():
            if prefix in url:
                return html, url
        raise RuntimeError(f"Unmocked text URL: {url}")

    def get_bytes(self, url: str, headers: dict[str, str] | None = None) -> tuple[bytes, str]:  # noqa: ARG002
        return b"", url


class IdentifierTests(unittest.TestCase):
    def test_clean_music_title_and_split(self) -> None:
        self.assertEqual(
            clean_music_title("Daft Punk - Instant Crush (Official Video) [4K]"),
            "Daft Punk - Instant Crush",
        )
        artist, title = split_artist_title("Midnight City (Official Music Video)", fallback_artist="M83 - Topic")
        self.assertEqual(artist, "M83")
        self.assertEqual(title, "Midnight City")

    def test_identify_spotify_with_enrichment(self) -> None:
        fake_http = FakeHttpClient(
            json_map={
                "open.spotify.com/oembed": {
                    "title": "Instant Crush",
                    "thumbnail_url": "https://i.scdn.co/image/small",
                },
                "itunes.apple.com/search": {
                    "results": [
                        {
                            "trackName": "Instant Crush (feat. Julian Casablancas)",
                            "artistName": "Daft Punk",
                            "collectionName": "Random Access Memories",
                            "trackTimeMillis": 337560,
                            "artworkUrl100": "https://is1-ssl.mzstatic.com/image/100x100bb.jpg",
                            "releaseDate": "2013-05-17T07:00:00Z",
                        }
                    ]
                },
            },
            text_map={
                "open.spotify.com/track": """
                <html>
                  <head>
                    <meta property="og:title" content="Instant Crush" />
                    <meta property="og:description" content="Daft Punk · Song · 2013" />
                    <meta property="og:image" content="https://i.scdn.co/image/large" />
                  </head>
                </html>
                """
            },
        )
        identifier = TrackIdentifier(http=fake_http)  # type: ignore[arg-type]
        parsed = parse_share_input("https://open.spotify.com/track/2cGxRwrMyEAp8dEbuZaVv6?si=123")
        ident = identifier.identify(parsed)
        self.assertEqual(ident.artist, "Daft Punk")
        self.assertIn("Instant Crush", ident.title)
        self.assertEqual(ident.album, "Random Access Memories")
        self.assertEqual(ident.release_year, 2013)
        self.assertEqual(ident.artwork_url, "https://is1-ssl.mzstatic.com/image/1000x1000bb.jpg")

    def test_identify_youtube_oembed(self) -> None:
        fake_http = FakeHttpClient(
            json_map={
                "youtube.com/oembed": {
                    "title": "Tame Impala - Let It Happen (Official Audio)",
                    "author_name": "TameImpalaVEVO",
                    "thumbnail_url": "https://i.ytimg.com/vi/abc/hqdefault.jpg",
                },
                "itunes.apple.com/search": {"results": []},
            }
        )
        identifier = TrackIdentifier(http=fake_http)  # type: ignore[arg-type]
        parsed = parse_share_input("https://youtu.be/pFptt7Cargc")
        ident = identifier.identify(parsed)
        self.assertEqual(ident.artist, "Tame Impala")
        self.assertEqual(ident.title, "Let It Happen")
        self.assertEqual(ident.source_platform, "youtube")

    def test_identify_instagram_reel_audio_tag(self) -> None:
        fake_http = FakeHttpClient(
            json_map={"itunes.apple.com/search": {"results": []}},
            text_map={
                "instagram.com/reel": """
                <html><head>
                <meta property="og:title" content="Nujabes · Feather" />
                <meta property="og:description" content="Reel audio clip" />
                </head></html>
                """
            },
        )
        identifier = TrackIdentifier(http=fake_http)  # type: ignore[arg-type]
        parsed = parse_share_input("https://www.instagram.com/reel/XYZ123/?igsh=1")
        ident = identifier.identify(parsed)
        self.assertEqual(ident.artist, "Nujabes")
        self.assertEqual(ident.title, "Feather")
        self.assertEqual(ident.source_platform, "instagram")


if __name__ == "__main__":
    unittest.main()
