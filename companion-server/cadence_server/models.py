"""Data models for Cadence Companion Server."""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
from enum import Enum
from typing import Any


class Platform(str, Enum):
    YOUTUBE = "youtube"
    INSTAGRAM = "instagram"
    SPOTIFY = "spotify"
    APPLE_MUSIC = "apple_music"
    SOUNDCLOUD = "soundcloud"
    BANDCAMP = "bandcamp"
    TIKTOK = "tiktok"
    DIRECT_AUDIO = "direct_audio"
    TEXT_QUERY = "text_query"
    UNKNOWN = "unknown"


class JobStatus(str, Enum):
    QUEUED = "queued"
    IDENTIFYING = "identifying"
    SEARCHING = "searching"
    AWAITING_SELECTION = "awaiting_selection"
    DOWNLOADING = "downloading"
    TAGGING = "tagging"
    COMPLETED = "completed"
    FAILED = "failed"


class SourceKind(str, Enum):
    INTERNET_ARCHIVE = "internet_archive"
    JAMENDO = "jamendo"
    SUBSONIC = "subsonic"
    CUSTOM_JSON = "custom_json"
    LOCAL_FOLDER = "local_folder"


@dataclass
class ParsedShare:
    raw_input: str
    url: str | None
    platform: Platform
    external_id: str | None = None
    cleaned_query: str | None = None

    def to_dict(self) -> dict[str, Any]:
        data = asdict(self)
        data["platform"] = self.platform.value
        return data


@dataclass
class TrackIdentity:
    title: str
    artist: str = ""
    album: str = ""
    duration_sec: float | None = None
    isrc: str | None = None
    artwork_url: str | None = None
    release_year: int | None = None
    confidence: float = 0.0
    source_platform: str = "unknown"
    raw_title: str = ""

    def search_query(self) -> str:
        parts = [p.strip() for p in (self.artist, self.title) if p and p.strip()]
        return " - ".join(parts) if parts else self.raw_title.strip()

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any] | None) -> TrackIdentity | None:
        if not data:
            return None
        return cls(**{k: data.get(k) for k in cls.__dataclass_fields__})


@dataclass
class SourceCandidate:
    id: str
    source_id: str
    source_name: str
    source_type: str
    title: str
    artist: str
    album: str = ""
    format_ext: str = "flac"
    quality_label: str = "Lossless FLAC"
    is_lossless: bool = True
    is_true_lossless: bool = True
    sample_rate_hz: int | None = None
    bit_depth: int | None = None
    size_bytes: int | None = None
    duration_sec: float | None = None
    download_url: str = ""
    artwork_url: str | None = None
    match_score: float = 0.0
    provenance: str = ""
    headers: dict[str, str] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        data = asdict(self)
        # Never expose raw auth headers back over public list endpoints unnecessarily,
        # keep only non-secret indicator.
        data["has_headers"] = bool(self.headers)
        data.pop("headers", None)
        return data

    def to_storage_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> SourceCandidate:
        return cls(
            id=data["id"],
            source_id=data["source_id"],
            source_name=data["source_name"],
            source_type=data["source_type"],
            title=data["title"],
            artist=data.get("artist", ""),
            album=data.get("album", ""),
            format_ext=data.get("format_ext", "flac"),
            quality_label=data.get("quality_label", "Audio"),
            is_lossless=bool(data.get("is_lossless", False)),
            is_true_lossless=bool(data.get("is_true_lossless", data.get("is_lossless", False))),
            sample_rate_hz=data.get("sample_rate_hz"),
            bit_depth=data.get("bit_depth"),
            size_bytes=data.get("size_bytes"),
            duration_sec=data.get("duration_sec"),
            download_url=data.get("download_url", ""),
            artwork_url=data.get("artwork_url"),
            match_score=float(data.get("match_score", 0.0)),
            provenance=data.get("provenance", ""),
            headers=dict(data.get("headers") or {}),
        )


@dataclass
class SourceConfig:
    id: str
    name: str
    kind: SourceKind
    enabled: bool = True
    priority: int = 100
    base_url: str = ""
    api_key: str = ""
    username: str = ""
    password: str = ""
    extra: dict[str, Any] = field(default_factory=dict)

    def to_public_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "name": self.name,
            "kind": self.kind.value,
            "enabled": self.enabled,
            "priority": self.priority,
            "base_url": self.base_url,
            "has_api_key": bool(self.api_key),
            "username": self.username,
            "has_password": bool(self.password),
            "extra": self.extra,
        }


@dataclass
class AudioInspection:
    format_ext: str
    is_lossless: bool
    sample_rate_hz: int | None = None
    bit_depth: int | None = None
    channels: int | None = None
    duration_sec: float | None = None
    size_bytes: int | None = None


@dataclass
class ResolveJob:
    id: str
    raw_input: str
    platform: str
    mode: str
    auto_download: bool
    prefer_lossless: bool
    status: JobStatus
    progress: float = 0.0
    message: str = ""
    identity: TrackIdentity | None = None
    candidates: list[SourceCandidate] = field(default_factory=list)
    selected_candidate_id: str | None = None
    local_file_path: str | None = None
    artwork_file_path: str | None = None
    file_name: str | None = None
    format_ext: str | None = None
    is_lossless: bool = False
    is_true_lossless: bool = False
    sample_rate_hz: int | None = None
    bit_depth: int | None = None
    size_bytes: int | None = None
    duration_sec: float | None = None
    provenance: str | None = None
    error: str | None = None
    created_at: float = 0.0
    updated_at: float = 0.0

    def to_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "raw_input": self.raw_input,
            "platform": self.platform,
            "mode": self.mode,
            "auto_download": self.auto_download,
            "prefer_lossless": self.prefer_lossless,
            "status": self.status.value,
            "progress": round(self.progress, 3),
            "message": self.message,
            "identity": self.identity.to_dict() if self.identity else None,
            "candidates": [c.to_dict() for c in self.candidates],
            "selected_candidate_id": self.selected_candidate_id,
            "file_name": self.file_name,
            "format_ext": self.format_ext,
            "is_lossless": self.is_lossless,
            "is_true_lossless": self.is_true_lossless,
            "sample_rate_hz": self.sample_rate_hz,
            "bit_depth": self.bit_depth,
            "size_bytes": self.size_bytes,
            "duration_sec": self.duration_sec,
            "provenance": self.provenance,
            "has_file": bool(self.local_file_path),
            "has_artwork": bool(self.artwork_file_path),
            "download_endpoint": f"/api/v1/downloads/{self.id}/file" if self.local_file_path else None,
            "artwork_endpoint": f"/api/v1/downloads/{self.id}/artwork" if self.artwork_file_path else None,
            "error": self.error,
            "created_at": self.created_at,
            "updated_at": self.updated_at,
        }
