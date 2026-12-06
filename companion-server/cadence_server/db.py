"""SQLite persistence layer for Cadence Companion Server."""

from __future__ import annotations

import json
import sqlite3
import threading
import time
from pathlib import Path
from typing import Any

from .models import JobStatus, ResolveJob, SourceCandidate, SourceConfig, SourceKind, TrackIdentity


class Database:
    """Thread-safe SQLite store for resolve jobs and user-configured free sources."""

    def __init__(self, db_path: Path) -> None:
        self.db_path = db_path
        self._lock = threading.RLock()
        self._conn = sqlite3.connect(str(db_path), check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        self._init_schema()
        self._seed_default_sources()

    def close(self) -> None:
        with self._lock:
            self._conn.close()

    def _init_schema(self) -> None:
        with self._lock:
            cur = self._conn.cursor()
            cur.execute(
                """
                CREATE TABLE IF NOT EXISTS sources (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    enabled INTEGER NOT NULL DEFAULT 1,
                    priority INTEGER NOT NULL DEFAULT 100,
                    base_url TEXT NOT NULL DEFAULT '',
                    api_key TEXT NOT NULL DEFAULT '',
                    username TEXT NOT NULL DEFAULT '',
                    password TEXT NOT NULL DEFAULT '',
                    extra_json TEXT NOT NULL DEFAULT '{}'
                )
                """
            )
            cur.execute(
                """
                CREATE TABLE IF NOT EXISTS jobs (
                    id TEXT PRIMARY KEY,
                    raw_input TEXT NOT NULL,
                    platform TEXT NOT NULL,
                    mode TEXT NOT NULL,
                    auto_download INTEGER NOT NULL,
                    prefer_lossless INTEGER NOT NULL,
                    status TEXT NOT NULL,
                    progress REAL NOT NULL DEFAULT 0.0,
                    message TEXT NOT NULL DEFAULT '',
                    identity_json TEXT,
                    candidates_json TEXT NOT NULL DEFAULT '[]',
                    selected_candidate_id TEXT,
                    local_file_path TEXT,
                    artwork_file_path TEXT,
                    file_name TEXT,
                    format_ext TEXT,
                    is_lossless INTEGER NOT NULL DEFAULT 0,
                    is_true_lossless INTEGER NOT NULL DEFAULT 0,
                    sample_rate_hz INTEGER,
                    bit_depth INTEGER,
                    size_bytes INTEGER,
                    duration_sec REAL,
                    provenance TEXT,
                    error TEXT,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                )
                """
            )
            self._conn.commit()

    def _seed_default_sources(self) -> None:
        with self._lock:
            count = self._conn.execute("SELECT COUNT(*) FROM sources").fetchone()[0]
            if count > 0:
                return
            defaults = [
                SourceConfig(
                    id="local_library",
                    name="Local Companion Library",
                    kind=SourceKind.LOCAL_FOLDER,
                    enabled=True,
                    priority=10,
                    base_url="",
                    extra={"description": "FLAC/lossless files stored on this companion server"},
                ),
                SourceConfig(
                    id="internet_archive",
                    name="Internet Archive (Open FLAC)",
                    kind=SourceKind.INTERNET_ARCHIVE,
                    enabled=True,
                    priority=30,
                    base_url="https://archive.org",
                    extra={"description": "Public domain & Live Music Archive lossless FLAC catalog"},
                ),
                SourceConfig(
                    id="jamendo_cc",
                    name="Jamendo Creative Commons",
                    kind=SourceKind.JAMENDO,
                    enabled=False,
                    priority=40,
                    base_url="https://api.jamendo.com/v3.0",
                    extra={"description": "Open CC music API (add your free Jamendo client_id as API Key)"},
                ),
            ]
            for src in defaults:
                self.upsert_source(src)

    def list_sources(self, enabled_only: bool = False) -> list[SourceConfig]:
        with self._lock:
            sql = "SELECT * FROM sources"
            if enabled_only:
                sql += " WHERE enabled = 1"
            sql += " ORDER BY priority ASC, name ASC"
            rows = self._conn.execute(sql).fetchall()
            return [self._row_to_source(r) for r in rows]

    def get_source(self, source_id: str) -> SourceConfig | None:
        with self._lock:
            row = self._conn.execute("SELECT * FROM sources WHERE id = ?", (source_id,)).fetchone()
            return self._row_to_source(row) if row else None

    def upsert_source(self, source: SourceConfig) -> SourceConfig:
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO sources (id, name, kind, enabled, priority, base_url, api_key, username, password, extra_json)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    kind = excluded.kind,
                    enabled = excluded.enabled,
                    priority = excluded.priority,
                    base_url = excluded.base_url,
                    api_key = CASE WHEN excluded.api_key != '' THEN excluded.api_key ELSE sources.api_key END,
                    username = excluded.username,
                    password = CASE WHEN excluded.password != '' THEN excluded.password ELSE sources.password END,
                    extra_json = excluded.extra_json
                """,
                (
                    source.id,
                    source.name,
                    source.kind.value,
                    1 if source.enabled else 0,
                    source.priority,
                    source.base_url,
                    source.api_key,
                    source.username,
                    source.password,
                    json.dumps(source.extra or {}),
                ),
            )
            self._conn.commit()
            return self.get_source(source.id)  # type: ignore[return-value]

    def update_source_fields(self, source_id: str, fields: dict[str, Any]) -> SourceConfig | None:
        existing = self.get_source(source_id)
        if not existing:
            return None
        if "name" in fields:
            existing.name = str(fields["name"])
        if "enabled" in fields:
            existing.enabled = bool(fields["enabled"])
        if "priority" in fields:
            existing.priority = int(fields["priority"])
        if "base_url" in fields:
            existing.base_url = str(fields["base_url"]).strip()
        if "api_key" in fields:
            existing.api_key = str(fields["api_key"]).strip()
        if "username" in fields:
            existing.username = str(fields["username"]).strip()
        if "password" in fields:
            existing.password = str(fields["password"])
        if "extra" in fields and isinstance(fields["extra"], dict):
            existing.extra = fields["extra"]
        with self._lock:
            self._conn.execute(
                """
                UPDATE sources
                SET name=?, enabled=?, priority=?, base_url=?, api_key=?, username=?, password=?, extra_json=?
                WHERE id=?
                """,
                (
                    existing.name,
                    1 if existing.enabled else 0,
                    existing.priority,
                    existing.base_url,
                    existing.api_key,
                    existing.username,
                    existing.password,
                    json.dumps(existing.extra),
                    source_id,
                ),
            )
            self._conn.commit()
        return self.get_source(source_id)

    def delete_source(self, source_id: str) -> bool:
        with self._lock:
            cur = self._conn.execute("DELETE FROM sources WHERE id = ?", (source_id,))
            self._conn.commit()
            return cur.rowcount > 0

    def _row_to_source(self, row: sqlite3.Row) -> SourceConfig:
        extra: dict[str, Any] = {}
        try:
            extra = json.loads(row["extra_json"] or "{}")
        except json.JSONDecodeError:
            extra = {}
        return SourceConfig(
            id=row["id"],
            name=row["name"],
            kind=SourceKind(row["kind"]),
            enabled=bool(row["enabled"]),
            priority=int(row["priority"]),
            base_url=row["base_url"],
            api_key=row["api_key"],
            username=row["username"],
            password=row["password"],
            extra=extra,
        )

    def save_job(self, job: ResolveJob) -> ResolveJob:
        now = time.time()
        if not job.created_at:
            job.created_at = now
        job.updated_at = now
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO jobs (
                    id, raw_input, platform, mode, auto_download, prefer_lossless,
                    status, progress, message, identity_json, candidates_json,
                    selected_candidate_id, local_file_path, artwork_file_path,
                    file_name, format_ext, is_lossless, is_true_lossless,
                    sample_rate_hz, bit_depth, size_bytes, duration_sec,
                    provenance, error, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    platform=excluded.platform,
                    mode=excluded.mode,
                    auto_download=excluded.auto_download,
                    prefer_lossless=excluded.prefer_lossless,
                    status=excluded.status,
                    progress=excluded.progress,
                    message=excluded.message,
                    identity_json=excluded.identity_json,
                    candidates_json=excluded.candidates_json,
                    selected_candidate_id=excluded.selected_candidate_id,
                    local_file_path=excluded.local_file_path,
                    artwork_file_path=excluded.artwork_file_path,
                    file_name=excluded.file_name,
                    format_ext=excluded.format_ext,
                    is_lossless=excluded.is_lossless,
                    is_true_lossless=excluded.is_true_lossless,
                    sample_rate_hz=excluded.sample_rate_hz,
                    bit_depth=excluded.bit_depth,
                    size_bytes=excluded.size_bytes,
                    duration_sec=excluded.duration_sec,
                    provenance=excluded.provenance,
                    error=excluded.error,
                    updated_at=excluded.updated_at
                """,
                (
                    job.id,
                    job.raw_input,
                    job.platform,
                    job.mode,
                    1 if job.auto_download else 0,
                    1 if job.prefer_lossless else 0,
                    job.status.value,
                    job.progress,
                    job.message,
                    json.dumps(job.identity.to_dict()) if job.identity else None,
                    json.dumps([c.to_storage_dict() for c in job.candidates]),
                    job.selected_candidate_id,
                    job.local_file_path,
                    job.artwork_file_path,
                    job.file_name,
                    job.format_ext,
                    1 if job.is_lossless else 0,
                    1 if job.is_true_lossless else 0,
                    job.sample_rate_hz,
                    job.bit_depth,
                    job.size_bytes,
                    job.duration_sec,
                    job.provenance,
                    job.error,
                    job.created_at,
                    job.updated_at,
                ),
            )
            self._conn.commit()
        return job

    def get_job(self, job_id: str) -> ResolveJob | None:
        with self._lock:
            row = self._conn.execute("SELECT * FROM jobs WHERE id = ?", (job_id,)).fetchone()
            return self._row_to_job(row) if row else None

    def list_jobs(self, limit: int = 50, completed_only: bool = False) -> list[ResolveJob]:
        with self._lock:
            sql = "SELECT * FROM jobs"
            if completed_only:
                sql += " WHERE status = 'completed' AND local_file_path IS NOT NULL"
            sql += " ORDER BY created_at DESC LIMIT ?"
            rows = self._conn.execute(sql, (limit,)).fetchall()
            return [self._row_to_job(r) for r in rows]

    def delete_job(self, job_id: str) -> ResolveJob | None:
        existing = self.get_job(job_id)
        if not existing:
            return None
        with self._lock:
            self._conn.execute("DELETE FROM jobs WHERE id = ?", (job_id,))
            self._conn.commit()
        return existing

    def _row_to_job(self, row: sqlite3.Row) -> ResolveJob:
        identity_data = json.loads(row["identity_json"]) if row["identity_json"] else None
        candidates_raw = json.loads(row["candidates_json"] or "[]")
        return ResolveJob(
            id=row["id"],
            raw_input=row["raw_input"],
            platform=row["platform"],
            mode=row["mode"],
            auto_download=bool(row["auto_download"]),
            prefer_lossless=bool(row["prefer_lossless"]),
            status=JobStatus(row["status"]),
            progress=float(row["progress"]),
            message=row["message"],
            identity=TrackIdentity.from_dict(identity_data),
            candidates=[SourceCandidate.from_dict(c) for c in candidates_raw],
            selected_candidate_id=row["selected_candidate_id"],
            local_file_path=row["local_file_path"],
            artwork_file_path=row["artwork_file_path"],
            file_name=row["file_name"],
            format_ext=row["format_ext"],
            is_lossless=bool(row["is_lossless"]),
            is_true_lossless=bool(row["is_true_lossless"]),
            sample_rate_hz=row["sample_rate_hz"],
            bit_depth=row["bit_depth"],
            size_bytes=row["size_bytes"],
            duration_sec=row["duration_sec"],
            provenance=row["provenance"],
            error=row["error"],
            created_at=float(row["created_at"]),
            updated_at=float(row["updated_at"]),
        )
