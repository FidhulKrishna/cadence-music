"""Configuration & capability detection for Cadence Companion Server."""

from __future__ import annotations

import os
import shutil
from dataclasses import dataclass, field
from pathlib import Path


@dataclass
class ServerConfig:
    host: str = "0.0.0.0"
    port: int = 8742
    data_dir: Path = field(default_factory=lambda: Path("./data"))
    api_token: str = ""
    allow_video_audio_extraction: bool = True
    prefer_lossless_transcode_for_video: bool = False
    http_timeout_sec: float = 15.0
    max_download_bytes: int = 350 * 1024 * 1024  # 350 MB safety cap per track
    yt_dlp_cookies_file: str = ""
    acoustid_api_key: str = ""

    @property
    def db_path(self) -> Path:
        return self.data_dir / "cadence.sqlite3"

    @property
    def downloads_dir(self) -> Path:
        return self.data_dir / "downloads"

    @property
    def artwork_dir(self) -> Path:
        return self.data_dir / "artwork"

    @property
    def local_library_dir(self) -> Path:
        return self.data_dir / "local_library"

    def ensure_dirs(self) -> None:
        self.data_dir.mkdir(parents=True, exist_ok=True)
        self.downloads_dir.mkdir(parents=True, exist_ok=True)
        self.artwork_dir.mkdir(parents=True, exist_ok=True)
        self.local_library_dir.mkdir(parents=True, exist_ok=True)

    @classmethod
    def from_env(cls, base_dir: Path | None = None) -> ServerConfig:
        default_data = (base_dir or Path.cwd()) / "data"
        return cls(
            host=os.environ.get("CADENCE_HOST", "0.0.0.0"),
            port=int(os.environ.get("CADENCE_PORT", "8742")),
            data_dir=Path(os.environ.get("CADENCE_DATA_DIR", str(default_data))),
            api_token=os.environ.get("CADENCE_API_TOKEN", "").strip(),
            allow_video_audio_extraction=os.environ.get("CADENCE_ALLOW_VIDEO_AUDIO", "1")
            .strip()
            .lower()
            in {"1", "true", "yes", "on"},
            prefer_lossless_transcode_for_video=os.environ.get("CADENCE_VIDEO_TO_FLAC", "0")
            .strip()
            .lower()
            in {"1", "true", "yes", "on"},
            http_timeout_sec=float(os.environ.get("CADENCE_HTTP_TIMEOUT", "15.0")),
            yt_dlp_cookies_file=os.environ.get("CADENCE_YTDLP_COOKIES", "").strip(),
            acoustid_api_key=os.environ.get("CADENCE_ACOUSTID_KEY", "").strip(),
        )


def detect_capabilities() -> dict[str, bool]:
    """Check which optional media tools are installed on this host."""
    has_mutagen = False
    try:
        __import__("mutagen")
        has_mutagen = True
    except ImportError:
        pass

    return {
        "yt_dlp": shutil.which("yt-dlp") is not None,
        "ffmpeg": shutil.which("ffmpeg") is not None,
        "ffprobe": shutil.which("ffprobe") is not None,
        "fpcalc": shutil.which("fpcalc") is not None,
        "mutagen": has_mutagen,
    }
