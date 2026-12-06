"""Tests for FLAC inspection, source connectors, and candidate scoring."""

from __future__ import annotations

import struct
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from cadence_server.audio_inspect import inspect_flac_header, verify_audio_magic
from cadence_server.models import SourceCandidate, SourceConfig, SourceKind, TrackIdentity
from cadence_server.sources import SourceRegistry, score_candidate


def make_synthetic_flac(sample_rate: int = 96000, channels: int = 2, bit_depth: int = 24, total_samples: int = 96000 * 12) -> bytes:
    """Build a valid minimal FLAC stream with fLaC + STREAMINFO metadata block."""
    # STREAMINFO is 34 bytes:
    # min_block(2), max_block(2), min_frame(3), max_frame(3),
    # packed 64-bit [sr:20 | ch-1:3 | bps-1:5 | total_samples:36], md5(16)
    packed = (
        ((sample_rate & 0xFFFFF) << 44)
        | (((channels - 1) & 0x7) << 41)
        | (((bit_depth - 1) & 0x1F) << 36)
        | (total_samples & 0xFFFFFFFFF)
    )
    streaminfo = (
        struct.pack(">HH", 4096, 4096)
        + b"\x00\x00\x00"
        + b"\x00\x00\x00"
        + struct.pack(">Q", packed)
        + (b"\x00" * 16)
    )
    block_header = bytes([0x80, 0x00, 0x00, 34])  # is_last=1, type=0 (STREAMINFO), len=34
    return b"fLaC" + block_header + streaminfo + (b"\xff" * 64)


class FakeSourceHttp:
    def __init__(self, json_map: dict[str, Any]) -> None:
        self.json_map = json_map

    def get_json(self, url: str, headers: dict[str, str] | None = None) -> Any:  # noqa: ARG002
        for key, val in self.json_map.items():
            if key in url:
                return val
        raise RuntimeError(f"Unmocked URL: {url}")


class SourcesTests(unittest.TestCase):
    def test_synthetic_flac_header_inspection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            flac_path = Path(tmp) / "Artist - Song.flac"
            flac_path.write_bytes(make_synthetic_flac(96000, 2, 24, 96000 * 15))
            self.assertTrue(verify_audio_magic(flac_path, "flac"))
            insp = inspect_flac_header(flac_path)
            self.assertIsNotNone(insp)
            assert insp is not None
            self.assertEqual(insp.sample_rate_hz, 96000)
            self.assertEqual(insp.bit_depth, 24)
            self.assertEqual(insp.channels, 2)
            self.assertAlmostEqual(insp.duration_sec or 0.0, 15.0, places=2)

    def test_scoring_prefers_true_lossless_hi_res(self) -> None:
        ident = TrackIdentity(title="Instant Crush", artist="Daft Punk", duration_sec=337.0)
        mp3_cand = SourceCandidate(
            id="1",
            source_id="s1",
            source_name="S1",
            source_type="custom_json",
            title="Instant Crush",
            artist="Daft Punk",
            format_ext="mp3",
            is_lossless=False,
            is_true_lossless=False,
            duration_sec=337.0,
        )
        flac_cand = SourceCandidate(
            id="2",
            source_id="s2",
            source_name="S2",
            source_type="custom_json",
            title="Instant Crush",
            artist="Daft Punk",
            format_ext="flac",
            is_lossless=True,
            is_true_lossless=True,
            sample_rate_hz=96000,
            bit_depth=24,
            duration_sec=337.0,
        )
        self.assertGreater(score_candidate(ident, flac_cand, True), score_candidate(ident, mp3_cand, True))

    def test_local_folder_and_custom_json_and_subsonic_sources(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            lib_dir = Path(tmp)
            (lib_dir / "Nujabes - Feather.flac").write_bytes(make_synthetic_flac(44100, 2, 16, 44100 * 180))

            fake_http = FakeSourceHttp(
                {
                    "custom.example/search": {
                        "results": [
                            {
                                "title": "Feather",
                                "artist": "Nujabes",
                                "album": "Modal Soul",
                                "format": "flac",
                                "lossless": True,
                                "sample_rate": 96000,
                                "bit_depth": 24,
                                "url": "https://custom.example/files/feather.flac",
                            }
                        ]
                    },
                    "navidrome.local/rest/search3.view": {
                        "subsonic-response": {
                            "status": "ok",
                            "searchResult3": {
                                "song": [
                                    {
                                        "id": "tr-42",
                                        "title": "Feather",
                                        "artist": "Nujabes",
                                        "album": "Modal Soul",
                                        "suffix": "flac",
                                        "bitDepth": 16,
                                        "samplingRate": 44100,
                                        "duration": 175,
                                    }
                                ]
                            },
                        }
                    },
                }
            )
            registry = SourceRegistry(lib_dir, http=fake_http)  # type: ignore[arg-type]
            sources = [
                SourceConfig(id="loc", name="Local", kind=SourceKind.LOCAL_FOLDER, enabled=True, priority=10),
                SourceConfig(
                    id="cust",
                    name="My Custom Free API",
                    kind=SourceKind.CUSTOM_JSON,
                    enabled=True,
                    priority=20,
                    base_url="https://custom.example/search",
                ),
                SourceConfig(
                    id="sub",
                    name="Home Navidrome",
                    kind=SourceKind.SUBSONIC,
                    enabled=True,
                    priority=30,
                    base_url="https://navidrome.local",
                    username="eryx",
                    password="secret",
                ),
            ]
            ident = TrackIdentity(title="Feather", artist="Nujabes", duration_sec=175.0)
            candidates = registry.search_all(ident, sources, prefer_lossless=True)
            self.assertEqual(len(candidates), 3)
            self.assertTrue(all(c.format_ext == "flac" for c in candidates))
            self.assertGreaterEqual(candidates[0].match_score, 0.9)


if __name__ == "__main__":
    unittest.main()
