"""End-to-end API, resolution, download, auth, and HTTP Range streaming tests."""

from __future__ import annotations

import json
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import ProxyHandler, Request, build_opener

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from cadence_server.config import ServerConfig
from cadence_server.identifier import HttpClient
from cadence_server.server import create_server
from test_sources import make_synthetic_flac

SAMPLE_FLAC = make_synthetic_flac(sample_rate=96000, channels=2, bit_depth=24, total_samples=96000 * 10)
SAMPLE_PNG = b"\x89PNG\r\n\x1a\n" + (b"\x00" * 128)


class _LocalTestHttpClient(HttpClient):
    """Test HttpClient that avoids routing local in-process 127.0.0.1 mocks via env HTTP_PROXY."""

    def __init__(self, timeout_sec: float = 10.0) -> None:
        super().__init__(timeout_sec=timeout_sec)
        self._opener = build_opener(ProxyHandler({}))

    def open_stream(self, url: str, headers: dict[str, str] | None = None):
        if "127.0.0.1" in url or "localhost" in url:
            req = Request(url, headers=headers or {})
            return self._opener.open(req, timeout=self.timeout_sec)
        return super().open_stream(url, headers=headers)


class _MockUpstreamSourceHandler(BaseHTTPRequestHandler):
    def log_message(self, format: str, *args) -> None:  # noqa: A002
        return

    def do_GET(self) -> None:  # noqa: N802
        if self.path.startswith("/api/search"):
            payload = json.dumps(
                {
                    "results": [
                        {
                            "title": "Midnight Pulse",
                            "artist": "Solaris",
                            "album": "Atmosphere",
                            "format": "flac",
                            "lossless": True,
                            "sample_rate": 96000,
                            "bit_depth": 24,
                            "duration": 10.0,
                            "url": f"http://127.0.0.1:{self.server.server_port}/media/midnight.flac",
                            "artwork_url": f"http://127.0.0.1:{self.server.server_port}/media/cover.png",
                        }
                    ]
                }
            ).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            return

        if self.path == "/media/midnight.flac":
            self.send_response(200)
            self.send_header("Content-Type", "audio/flac")
            self.send_header("Content-Length", str(len(SAMPLE_FLAC)))
            self.end_headers()
            self.wfile.write(SAMPLE_FLAC)
            return

        if self.path == "/media/cover.png":
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(SAMPLE_PNG)))
            self.end_headers()
            self.wfile.write(SAMPLE_PNG)
            return

        self.send_response(404)
        self.end_headers()


class CompanionServerApiTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.mock_source_httpd = ThreadingHTTPServer(("127.0.0.1", 0), _MockUpstreamSourceHandler)
        self.mock_source_port = self.mock_source_httpd.server_port
        self.mock_thread = threading.Thread(target=self.mock_source_httpd.serve_forever, daemon=True)
        self.mock_thread.start()

        cfg = ServerConfig(
            host="127.0.0.1",
            port=0,
            data_dir=Path(self.tmp_dir.name),
            api_token="test-secret-token",
            allow_video_audio_extraction=False,
        )
        self.httpd, self.app = create_server(cfg, http_client=_LocalTestHttpClient(), quiet_logs=True)
        self.port = self.httpd.server_port
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()
        self._test_opener = build_opener(ProxyHandler({}))

        # Disable online Internet Archive during deterministic offline unit tests
        self.app.db.update_source_fields("internet_archive", {"enabled": False})

    def tearDown(self) -> None:
        self.httpd.shutdown()
        self.httpd.server_close()
        self.app.close()
        self.mock_source_httpd.shutdown()
        self.mock_source_httpd.server_close()
        self.tmp_dir.cleanup()

    def _req(self, path: str, method: str = "GET", body: dict | None = None, token: str | None = "test-secret-token", headers: dict[str, str] | None = None):
        url = f"http://127.0.0.1:{self.port}{path}"
        req_headers: dict[str, str] = {}
        if token:
            req_headers["Authorization"] = f"Bearer {token}"
        if headers:
            req_headers.update(headers)
        data = None
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            req_headers["Content-Type"] = "application/json"
        req = Request(url, data=data, headers=req_headers, method=method)
        with self._test_opener.open(req, timeout=10) as resp:
            return resp.status, dict(resp.headers), resp.read()

    def test_health_and_auth_enforcement(self) -> None:
        status, _, raw = self._req("/api/v1/health", token=None)
        self.assertEqual(status, 200)
        health = json.loads(raw)
        self.assertEqual(health["status"], "ok")
        self.assertTrue(health["auth_required"])

        with self.assertRaises(HTTPError) as ctx:
            self._req("/api/v1/sources", token=None)
        self.assertEqual(ctx.exception.code, 401)
        ctx.exception.close()

    def test_source_crud_and_sync_flac_resolve_and_range_stream(self) -> None:
        # 1. Add user's custom free FLAC source
        status, _, raw = self._req(
            "/api/v1/sources",
            method="POST",
            body={
                "id": "my_free_flac",
                "name": "My Free FLAC Mirror",
                "kind": "custom_json",
                "enabled": True,
                "priority": 5,
                "base_url": f"http://127.0.0.1:{self.mock_source_port}/api/search",
            },
        )
        self.assertEqual(status, 201)

        # 2. Submit resolve using hint/text query with sync=True
        status, _, raw = self._req(
            "/api/v1/resolve",
            method="POST",
            body={
                "input": "Solaris - Midnight Pulse",
                "hint_title": "Midnight Pulse",
                "hint_artist": "Solaris",
                "auto_download": True,
                "prefer_lossless": True,
                "sync": True,
            },
        )
        self.assertEqual(status, 200)
        job = json.loads(raw)
        self.assertEqual(job["status"], "completed")
        self.assertEqual(job["format_ext"], "flac")
        self.assertTrue(job["is_lossless"])
        self.assertTrue(job["is_true_lossless"])
        self.assertEqual(job["sample_rate_hz"], 96000)
        self.assertEqual(job["bit_depth"], 24)
        self.assertTrue(job["has_file"])
        self.assertTrue(job["has_artwork"])

        # 3. Verify library listing includes track
        _, _, lib_raw = self._req("/api/v1/library")
        tracks = json.loads(lib_raw)["tracks"]
        self.assertEqual(len(tracks), 1)
        self.assertEqual(tracks[0]["id"], job["id"])

        # 4. Download full file and verify HTTP Range 206 partial request
        _, dl_headers, dl_bytes = self._req(job["download_endpoint"])
        self.assertEqual(dl_bytes, SAMPLE_FLAC)
        self.assertEqual(dl_headers.get("Accept-Ranges"), "bytes")

        r_status, r_headers, r_bytes = self._req(
            job["download_endpoint"],
            headers={"Range": "bytes=0-15"},
        )
        self.assertEqual(r_status, 206)
        self.assertEqual(r_bytes, SAMPLE_FLAC[:16])
        self.assertEqual(r_headers.get("Content-Range"), f"bytes 0-15/{len(SAMPLE_FLAC)}")


if __name__ == "__main__":
    unittest.main()
