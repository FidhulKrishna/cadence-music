"""HTTP REST API server with HTTP Range streaming for Cadence Companion."""

from __future__ import annotations

import hmac
import json
import mimetypes
import re
import uuid
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, unquote, urlparse

from . import __version__
from .config import ServerConfig, detect_capabilities
from .db import Database
from .downloader import JobOrchestrator
from .identifier import HttpClient
from .models import SourceConfig, SourceKind

RANGE_RE = re.compile(r"bytes=(\d*)-(\d*)")


class CadenceServerApp:
    """Shared application state attached to ThreadingHTTPServer."""

    def __init__(self, config: ServerConfig, http_client: HttpClient | None = None) -> None:
        self.config = config
        self.config.ensure_dirs()
        self.db = Database(config.db_path)
        self.orchestrator = JobOrchestrator(config, self.db, http=http_client)

    def close(self) -> None:
        self.db.close()


class CadenceRequestHandler(BaseHTTPRequestHandler):
    server_version = f"CadenceCompanion/{__version__}"

    @property
    def app(self) -> CadenceServerApp:
        return self.server.app  # type: ignore[attr-defined]

    def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
        # Keep test output clean unless verbose logging is enabled
        if getattr(self.server, "quiet_logs", False):
            return
        super().log_message(format, *args)

    def _send_json(self, status: int, payload: Any) -> None:
        body = json.dumps(payload, indent=2).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, PATCH, DELETE, OPTIONS")
        self.end_headers()
        self.wfile.write(body)

    def _read_json_body(self) -> dict[str, Any]:
        length = int(self.headers.get("Content-Length") or "0")
        if length <= 0:
            return {}
        raw = self.rfile.read(min(length, 2 * 1024 * 1024))
        return json.loads(raw.decode("utf-8"))

    def _is_authorized(self) -> bool:
        expected = self.app.config.api_token
        if not expected:
            return True
        auth = self.headers.get("Authorization", "")
        if auth.startswith("Bearer "):
            token = auth[7:].strip()
            return hmac.compare_digest(token, expected)
        parsed = urlparse(self.path)
        query_token = (parse_qs(parsed.query).get("token") or [""])[0]
        return bool(query_token and hmac.compare_digest(query_token, expected))

    def _require_auth(self) -> bool:
        if self._is_authorized():
            return True
        self._send_json(HTTPStatus.UNAUTHORIZED, {"error": "Missing or invalid Bearer token"})
        return False

    def do_OPTIONS(self) -> None:  # noqa: N802
        self.send_response(HTTPStatus.NO_CONTENT)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, PATCH, DELETE, OPTIONS")
        self.end_headers()

    def do_GET(self) -> None:  # noqa: N802
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/") or "/"

        if path == "/api/v1/health":
            caps = detect_capabilities()
            completed = self.app.db.list_jobs(limit=200, completed_only=True)
            self._send_json(
                HTTPStatus.OK,
                {
                    "status": "ok",
                    "service": "cadence-companion",
                    "version": __version__,
                    "auth_required": bool(self.app.config.api_token),
                    "capabilities": caps,
                    "allow_video_audio_extraction": self.app.config.allow_video_audio_extraction,
                    "completed_tracks": len(completed),
                },
            )
            return

        if not self._require_auth():
            return

        if path == "/api/v1/sources":
            sources = [s.to_public_dict() for s in self.app.db.list_sources()]
            self._send_json(HTTPStatus.OK, {"sources": sources})
            return

        if path == "/api/v1/jobs":
            qs = parse_qs(parsed.query)
            limit = int((qs.get("limit") or ["50"])[0])
            jobs = [j.to_dict() for j in self.app.db.list_jobs(limit=max(1, min(limit, 200)))]
            self._send_json(HTTPStatus.OK, {"jobs": jobs})
            return

        if path == "/api/v1/library":
            jobs = [j.to_dict() for j in self.app.db.list_jobs(limit=200, completed_only=True)]
            self._send_json(HTTPStatus.OK, {"tracks": jobs})
            return

        if path.startswith("/api/v1/jobs/"):
            job_id = unquote(path[len("/api/v1/jobs/") :])
            job = self.app.db.get_job(job_id)
            if not job:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "Job not found"})
                return
            self._send_json(HTTPStatus.OK, job.to_dict())
            return

        if path.startswith("/api/v1/downloads/"):
            parts = path[len("/api/v1/downloads/") :].split("/")
            if len(parts) == 2 and parts[1] in {"file", "artwork"}:
                job_id, kind = unquote(parts[0]), parts[1]
                job = self.app.db.get_job(job_id)
                if not job:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Job not found"})
                    return
                target = job.local_file_path if kind == "file" else job.artwork_file_path
                if not target or not Path(target).exists():
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": f"{kind.title()} not found"})
                    return
                download_name = job.file_name if kind == "file" else Path(target).name
                self._serve_file(Path(target), download_name=download_name)
                return

        self._send_json(HTTPStatus.NOT_FOUND, {"error": "Endpoint not found"})

    def do_POST(self) -> None:  # noqa: N802
        if not self._require_auth():
            return
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/")

        try:
            body = self._read_json_body()
        except json.JSONDecodeError:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid JSON body"})
            return

        if path == "/api/v1/resolve":
            raw_input = str(body.get("input") or "").strip()
            if not raw_input:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Field 'input' is required"})
                return
            auto_download = bool(body.get("auto_download", True))
            prefer_lossless = bool(body.get("prefer_lossless", True))
            mode = str(body.get("mode", "smart"))
            hint_title = body.get("hint_title")
            hint_artist = body.get("hint_artist")
            wait_sync = bool(body.get("sync", False))
            job = self.app.orchestrator.submit_resolve(
                raw_input=raw_input,
                auto_download=auto_download,
                prefer_lossless=prefer_lossless,
                mode=mode,
                hint_title=hint_title,
                hint_artist=hint_artist,
                run_async=not wait_sync,
            )
            status = HTTPStatus.OK if wait_sync else HTTPStatus.ACCEPTED
            self._send_json(status, job.to_dict())
            return

        if path.startswith("/api/v1/jobs/") and path.endswith("/download"):
            job_id = unquote(path[len("/api/v1/jobs/") : -len("/download")].strip("/"))
            candidate_id = str(body.get("candidate_id") or "").strip()
            if not candidate_id:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Field 'candidate_id' is required"})
                return
            wait_sync = bool(body.get("sync", False))
            job = self.app.orchestrator.start_candidate_download(job_id, candidate_id, run_async=not wait_sync)
            if not job:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "Job or candidate not found"})
                return
            self._send_json(HTTPStatus.OK if wait_sync else HTTPStatus.ACCEPTED, job.to_dict())
            return

        if path == "/api/v1/sources":
            try:
                kind = SourceKind(str(body.get("kind") or "custom_json"))
            except ValueError:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Unsupported source kind"})
                return
            name = str(body.get("name") or "").strip()
            if not name:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Field 'name' is required"})
                return
            src = SourceConfig(
                id=str(body.get("id") or f"src-{uuid.uuid4().hex[:8]}"),
                name=name,
                kind=kind,
                enabled=bool(body.get("enabled", True)),
                priority=int(body.get("priority", 50)),
                base_url=str(body.get("base_url") or "").strip(),
                api_key=str(body.get("api_key") or "").strip(),
                username=str(body.get("username") or "").strip(),
                password=str(body.get("password") or ""),
                extra=body.get("extra") if isinstance(body.get("extra"), dict) else {},
            )
            saved = self.app.db.upsert_source(src)
            self._send_json(HTTPStatus.CREATED, saved.to_public_dict())
            return

        self._send_json(HTTPStatus.NOT_FOUND, {"error": "Endpoint not found"})

    def do_PATCH(self) -> None:  # noqa: N802
        if not self._require_auth():
            return
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/")
        if not path.startswith("/api/v1/sources/"):
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "Endpoint not found"})
            return
        source_id = unquote(path[len("/api/v1/sources/") :])
        try:
            body = self._read_json_body()
        except json.JSONDecodeError:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid JSON body"})
            return
        updated = self.app.db.update_source_fields(source_id, body)
        if not updated:
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "Source not found"})
            return
        self._send_json(HTTPStatus.OK, updated.to_public_dict())

    def do_DELETE(self) -> None:  # noqa: N802
        if not self._require_auth():
            return
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/")
        if path.startswith("/api/v1/sources/"):
            source_id = unquote(path[len("/api/v1/sources/") :])
            if self.app.db.delete_source(source_id):
                self._send_json(HTTPStatus.OK, {"deleted": True, "id": source_id})
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "Source not found"})
            return
        if path.startswith("/api/v1/jobs/"):
            job_id = unquote(path[len("/api/v1/jobs/") :])
            deleted = self.app.db.delete_job(job_id)
            if not deleted:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "Job not found"})
                return
            for p in (deleted.local_file_path, deleted.artwork_file_path):
                if p:
                    Path(p).unlink(missing_ok=True)
            self._send_json(HTTPStatus.OK, {"deleted": True, "id": job_id})
            return
        self._send_json(HTTPStatus.NOT_FOUND, {"error": "Endpoint not found"})

    def _serve_file(self, path: Path, download_name: str | None = None) -> None:
        size = path.stat().st_size
        mime_type, _ = mimetypes.guess_type(str(path))
        if path.suffix.lower() == ".flac":
            mime_type = "audio/flac"
        elif path.suffix.lower() in {".m4a", ".alac"}:
            mime_type = "audio/mp4"
        mime_type = mime_type or "application/octet-stream"

        range_header = self.headers.get("Range")
        start, end = 0, size - 1
        status = HTTPStatus.OK
        if range_header:
            m = RANGE_RE.match(range_header.strip())
            if m:
                start_s, end_s = m.group(1), m.group(2)
                if start_s:
                    start = int(start_s)
                elif end_s:
                    start = max(0, size - int(end_s))
                if end_s and start_s:
                    end = min(size - 1, int(end_s))
                if start >= size or start > end:
                    self.send_response(HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE)
                    self.send_header("Content-Range", f"bytes */{size}")
                    self.end_headers()
                    return
                status = HTTPStatus.PARTIAL_CONTENT

        chunk_len = (end - start) + 1
        self.send_response(status)
        self.send_header("Content-Type", mime_type)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(chunk_len))
        if status == HTTPStatus.PARTIAL_CONTENT:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        if download_name:
            safe_disp = download_name.replace('"', "")
            self.send_header("Content-Disposition", f'inline; filename="{safe_disp}"')
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()

        with path.open("rb") as f:
            f.seek(start)
            remaining = chunk_len
            while remaining > 0:
                buf = f.read(min(65536, remaining))
                if not buf:
                    break
                self.wfile.write(buf)
                remaining -= len(buf)


def create_server(
    config: ServerConfig,
    http_client: HttpClient | None = None,
    quiet_logs: bool = False,
) -> tuple[ThreadingHTTPServer, CadenceServerApp]:
    """Instantiate configured ThreadingHTTPServer and app state."""
    app = CadenceServerApp(config, http_client=http_client)
    httpd = ThreadingHTTPServer((config.host, config.port), CadenceRequestHandler)
    httpd.app = app  # type: ignore[attr-defined]
    httpd.quiet_logs = quiet_logs  # type: ignore[attr-defined]
    return httpd, app
