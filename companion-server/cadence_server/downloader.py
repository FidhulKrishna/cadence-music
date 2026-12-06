"""Background resolution & download orchestrator for Cadence Companion Server."""

from __future__ import annotations

import re
import shutil
import subprocess
import threading
import uuid
from pathlib import Path
from urllib.parse import unquote, urlparse

from .audio_inspect import inspect_audio_file, verify_audio_magic
from .config import ServerConfig
from .db import Database
from .identifier import HttpClient, TrackIdentifier
from .link_parser import parse_share_input
from .models import JobStatus, Platform, ResolveJob, SourceCandidate, TrackIdentity
from .sources import SourceRegistry

SAFE_FILENAME_RE = re.compile(r"[^A-Za-z0-9._ -]+")


def _safe_filename(artist: str, title: str, ext: str, job_id: str) -> str:
    base = f"{artist} - {title}".strip(" -") if artist else title.strip()
    if not base:
        base = f"track-{job_id}"
    clean = SAFE_FILENAME_RE.sub("", base).strip()
    clean = re.sub(r"\s+", " ", clean)[:96].strip() or f"track-{job_id}"
    return f"{clean}.{ext.lstrip('.')}"


class JobOrchestrator:
    """Coordinates song identification, free-source search, download, and tagging."""

    def __init__(
        self,
        config: ServerConfig,
        db: Database,
        http: HttpClient | None = None,
    ) -> None:
        self.config = config
        self.db = db
        self.http = http or HttpClient(timeout_sec=config.http_timeout_sec)
        self.identifier = TrackIdentifier(
            http=self.http,
            yt_dlp_cookies_file=config.yt_dlp_cookies_file,
            acoustid_api_key=config.acoustid_api_key,
        )
        self.sources = SourceRegistry(config.local_library_dir, http=self.http)
        self._threads: list[threading.Thread] = []

    def submit_resolve(
        self,
        raw_input: str,
        auto_download: bool = True,
        prefer_lossless: bool = True,
        mode: str = "smart",
        hint_title: str | None = None,
        hint_artist: str | None = None,
        run_async: bool = True,
    ) -> ResolveJob:
        parsed = parse_share_input(raw_input)
        job = ResolveJob(
            id=uuid.uuid4().hex[:12],
            raw_input=raw_input,
            platform=parsed.platform.value,
            mode=mode,
            auto_download=auto_download,
            prefer_lossless=prefer_lossless,
            status=JobStatus.QUEUED,
            progress=0.05,
            message="Queued for smart identification",
        )
        self.db.save_job(job)

        if run_async:
            t = threading.Thread(
                target=self._run_resolve_job,
                args=(job.id, hint_title, hint_artist),
                daemon=True,
            )
            t.start()
            self._threads.append(t)
        else:
            self._run_resolve_job(job.id, hint_title, hint_artist)
        return self.db.get_job(job.id) or job

    def start_candidate_download(self, job_id: str, candidate_id: str, run_async: bool = True) -> ResolveJob | None:
        job = self.db.get_job(job_id)
        if not job:
            return None
        candidate = next((c for c in job.candidates if c.id == candidate_id), None)
        if not candidate:
            return None
        job.selected_candidate_id = candidate_id
        job.status = JobStatus.DOWNLOADING
        job.progress = 0.45
        job.message = f"Downloading from {candidate.source_name}"
        job.error = None
        self.db.save_job(job)

        if run_async:
            t = threading.Thread(target=self._download_candidate_task, args=(job_id, candidate_id), daemon=True)
            t.start()
            self._threads.append(t)
        else:
            self._download_candidate_task(job_id, candidate_id)
        return self.db.get_job(job_id)

    def _run_resolve_job(self, job_id: str, hint_title: str | None, hint_artist: str | None) -> None:
        job = self.db.get_job(job_id)
        if not job:
            return

        try:
            parsed = parse_share_input(job.raw_input)

            # Direct audio file URLs can skip source search and download right away
            if parsed.platform == Platform.DIRECT_AUDIO and parsed.url:
                job.status = JobStatus.IDENTIFYING
                job.progress = 0.2
                job.message = "Reading direct audio link"
                self.db.save_job(job)

                identity = self.identifier.identify(parsed, hint_title=hint_title, hint_artist=hint_artist)
                ext = Path(urlparse(parsed.url).path).suffix.lstrip(".").lower() or "flac"
                direct_cand = SourceCandidate(
                    id=f"direct-{uuid.uuid4().hex[:10]}",
                    source_id="direct_url",
                    source_name="Direct Audio URL",
                    source_type="direct",
                    title=identity.title,
                    artist=identity.artist,
                    album=identity.album,
                    format_ext=ext,
                    quality_label=f"Direct {ext.upper()}",
                    is_lossless=ext in {"flac", "alac", "wav", "aiff"},
                    is_true_lossless=ext in {"flac", "alac", "wav", "aiff"},
                    download_url=parsed.url,
                    artwork_url=identity.artwork_url,
                    match_score=1.0,
                    provenance="Direct Audio Link",
                )
                job.identity = identity
                job.candidates = [direct_cand]
                self.db.save_job(job)
                if job.auto_download:
                    self._download_candidate_task(job.id, direct_cand.id)
                else:
                    job.status = JobStatus.AWAITING_SELECTION
                    job.progress = 0.5
                    job.message = "Ready to download direct audio"
                    self.db.save_job(job)
                return

            # 1. Identify song metadata
            job.status = JobStatus.IDENTIFYING
            job.progress = 0.2
            job.message = f"Identifying song from {parsed.platform.value.replace('_', ' ').title()}"
            self.db.save_job(job)

            identity = self.identifier.identify(parsed, hint_title=hint_title, hint_artist=hint_artist)
            job.identity = identity
            self.db.save_job(job)

            # 2. If user explicitly requested direct YouTube/video audio extraction
            if job.mode == "video_audio" and parsed.url and self.config.allow_video_audio_extraction:
                self._extract_via_ytdlp(job, parsed.url, identity)
                return

            # 3. Search user-configured Free Sources (Local, Subsonic, Internet Archive, Jamendo, Custom JSON)
            job.status = JobStatus.SEARCHING
            job.progress = 0.38
            job.message = f"Searching free sources for '{identity.search_query()}'"
            self.db.save_job(job)

            enabled_sources = self.db.list_sources(enabled_only=True)
            candidates = self.sources.search_all(identity, enabled_sources, prefer_lossless=job.prefer_lossless)
            job.candidates = candidates
            self.db.save_job(job)

            if job.mode == "identify_only" or (not job.auto_download and candidates):
                job.status = JobStatus.AWAITING_SELECTION
                job.progress = 0.55
                job.message = (
                    f"Found {len(candidates)} match(es)"
                    if candidates
                    else "Song identified; no source matches found yet"
                )
                self.db.save_job(job)
                return

            # Pick strong lossless or best match automatically
            best = candidates[0] if candidates else None
            if best and best.match_score >= 0.55:
                self._download_candidate_task(job.id, best.id)
                return

            # 4. Fallback for YouTube/video links when permitted & yt-dlp is installed
            if (
                parsed.platform in {Platform.YOUTUBE, Platform.SOUNDCLOUD, Platform.BANDCAMP}
                and parsed.url
                and self.config.allow_video_audio_extraction
                and shutil.which("yt-dlp")
            ):
                self._extract_via_ytdlp(job, parsed.url, identity)
                return

            if candidates:
                job.status = JobStatus.AWAITING_SELECTION
                job.progress = 0.55
                job.message = "Review candidate matches manually"
                self.db.save_job(job)
            else:
                job.status = JobStatus.FAILED
                job.progress = 1.0
                job.message = "No matching audio found in enabled sources"
                job.error = (
                    f"Identified '{identity.search_query()}', but no matching track was found in your configured free sources."
                )
                self.db.save_job(job)

        except Exception as exc:
            job = self.db.get_job(job_id)
            if job:
                job.status = JobStatus.FAILED
                job.progress = 1.0
                job.error = str(exc)
                job.message = "Resolution failed"
                self.db.save_job(job)

    def _download_candidate_task(self, job_id: str, candidate_id: str) -> None:
        job = self.db.get_job(job_id)
        if not job:
            return
        candidate = next((c for c in job.candidates if c.id == candidate_id), None)
        if not candidate:
            job.status = JobStatus.FAILED
            job.error = "Selected candidate not found"
            self.db.save_job(job)
            return

        try:
            job.selected_candidate_id = candidate.id
            job.status = JobStatus.DOWNLOADING
            job.progress = 0.55
            job.message = f"Downloading {candidate.quality_label} from {candidate.source_name}"
            self.db.save_job(job)

            identity = job.identity or TrackIdentity(title=candidate.title, artist=candidate.artist)
            target_name = _safe_filename(
                candidate.artist or identity.artist,
                candidate.title or identity.title,
                candidate.format_ext,
                job.id,
            )
            dest_path = self.config.downloads_dir / f"{job.id}_{target_name}"
            part_path = dest_path.with_suffix(dest_path.suffix + ".part")

            parsed_dl = urlparse(candidate.download_url)
            if parsed_dl.scheme == "file":
                src_path = Path(unquote(parsed_dl.path))
                if not src_path.exists():
                    raise FileNotFoundError(f"Local source file missing: {src_path}")
                shutil.copyfile(src_path, dest_path)
            else:
                self._stream_http_to_file(candidate.download_url, part_path, headers=candidate.headers)
                if not verify_audio_magic(part_path, candidate.format_ext):
                    part_path.unlink(missing_ok=True)
                    raise ValueError(f"Downloaded content is not a valid {candidate.format_ext.upper()} audio stream")
                part_path.replace(dest_path)

            artwork_url = candidate.artwork_url or identity.artwork_url
            artwork_path = self._download_artwork(job.id, artwork_url) if artwork_url else None

            job.status = JobStatus.TAGGING
            job.progress = 0.85
            job.message = "Inspecting lossless stream & embedding tags"
            self.db.save_job(job)

            self._embed_tags(dest_path, identity, candidate, artwork_path)
            insp = inspect_audio_file(dest_path)

            job.local_file_path = str(dest_path)
            job.artwork_file_path = str(artwork_path) if artwork_path else None
            job.file_name = target_name
            job.format_ext = insp.format_ext
            job.is_lossless = insp.is_lossless
            job.is_true_lossless = candidate.is_true_lossless and insp.is_lossless
            job.sample_rate_hz = insp.sample_rate_hz or candidate.sample_rate_hz
            job.bit_depth = insp.bit_depth or candidate.bit_depth
            job.size_bytes = insp.size_bytes
            job.duration_sec = insp.duration_sec or candidate.duration_sec or identity.duration_sec
            job.provenance = candidate.provenance or candidate.source_name
            job.status = JobStatus.COMPLETED
            job.progress = 1.0
            job.message = f"Ready ({candidate.quality_label})"
            self.db.save_job(job)

        except Exception as exc:
            job = self.db.get_job(job_id)
            if job:
                job.status = JobStatus.FAILED
                job.progress = 1.0
                job.error = str(exc)
                job.message = "Download failed"
                self.db.save_job(job)

    def _extract_via_ytdlp(self, job: ResolveJob, url: str, identity: TrackIdentity) -> None:
        if not shutil.which("yt-dlp"):
            raise RuntimeError("yt-dlp is not installed on the companion server")

        job.status = JobStatus.DOWNLOADING
        job.progress = 0.55
        job.message = "Extracting best audio stream via companion yt-dlp"
        self.db.save_job(job)

        target_fmt = "flac" if self.config.prefer_lossless_transcode_for_video else "m4a"
        base_stem = _safe_filename(identity.artist, identity.title, "tmp", job.id).rsplit(".", 1)[0]
        out_template = str(self.config.downloads_dir / f"{job.id}_{base_stem}.%(ext)s")

        cmd = [
            "yt-dlp",
            "-x",
            "--audio-format",
            target_fmt,
            "--audio-quality",
            "0",
            "--no-playlist",
            "--no-warnings",
            "-o",
            out_template,
        ]
        if self.config.yt_dlp_cookies_file:
            cmd.extend(["--cookies", self.config.yt_dlp_cookies_file])
        cmd.append(url)

        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=180, check=False)
        if proc.returncode != 0:
            raise RuntimeError(proc.stderr.strip() or "yt-dlp audio extraction failed")

        matches = sorted(self.config.downloads_dir.glob(f"{job.id}_{base_stem}.*"))
        audio_files = [m for m in matches if m.suffix.lower() not in {".part", ".ytdl", ".webp", ".jpg", ".png"}]
        if not audio_files:
            raise RuntimeError("yt-dlp finished without producing an audio file")

        dest_path = audio_files[0]
        artwork_path = self._download_artwork(job.id, identity.artwork_url) if identity.artwork_url else None
        self._embed_tags(dest_path, identity, None, artwork_path)
        insp = inspect_audio_file(dest_path)

        job.local_file_path = str(dest_path)
        job.artwork_file_path = str(artwork_path) if artwork_path else None
        job.file_name = _safe_filename(identity.artist, identity.title, insp.format_ext, job.id)
        job.format_ext = insp.format_ext
        job.is_lossless = insp.is_lossless
        # Be transparent: audio extracted from YouTube video is a lossy-source master even if stored as FLAC
        job.is_true_lossless = False
        job.sample_rate_hz = insp.sample_rate_hz
        job.bit_depth = insp.bit_depth
        job.size_bytes = insp.size_bytes
        job.duration_sec = insp.duration_sec or identity.duration_sec
        job.provenance = (
            "YouTube Video Audio (Transcoded FLAC)"
            if insp.format_ext == "flac"
            else f"Video Audio ({insp.format_ext.upper()})"
        )
        job.status = JobStatus.COMPLETED
        job.progress = 1.0
        job.message = f"Extracted {insp.format_ext.upper()} audio"
        self.db.save_job(job)

    def _stream_http_to_file(self, url: str, dest: Path, headers: dict[str, str] | None = None) -> None:
        total = 0
        with self.http.open_stream(url, headers=headers) as resp, dest.open("wb") as out:
            while True:
                chunk = resp.read(65536)
                if not chunk:
                    break
                total += len(chunk)
                if total > self.config.max_download_bytes:
                    raise ValueError("Download exceeded configured maximum file size")
                out.write(chunk)

    def _download_artwork(self, job_id: str, artwork_url: str | None) -> Path | None:
        if not artwork_url:
            return None
        try:
            data, _ = self.http.get_bytes(artwork_url)
            if not data or len(data) < 100:
                return None
            ext = ".png" if data[:4] == b"\x89PNG" else ".jpg"
            art_path = self.config.artwork_dir / f"{job_id}{ext}"
            art_path.write_bytes(data)
            return art_path
        except Exception:
            return None

    def _embed_tags(
        self,
        audio_path: Path,
        identity: TrackIdentity,
        candidate: SourceCandidate | None,
        artwork_path: Path | None,
    ) -> None:
        """Embed Vorbis/ID3/MP4 tags and artwork if mutagen is available."""
        try:
            mutagen = __import__("mutagen")
        except ImportError:
            return

        title = candidate.title if candidate and candidate.title else identity.title
        artist = candidate.artist if candidate and candidate.artist else identity.artist
        album = candidate.album if candidate and candidate.album else identity.album

        try:
            ext = audio_path.suffix.lower()
            if ext == ".flac":
                from mutagen.flac import FLAC, Picture

                audio = FLAC(str(audio_path))
                if title:
                    audio["title"] = title
                if artist:
                    audio["artist"] = artist
                if album:
                    audio["album"] = album
                if identity.release_year:
                    audio["date"] = str(identity.release_year)
                if artwork_path and artwork_path.exists():
                    pic = Picture()
                    pic.type = 3
                    pic.mime = "image/png" if artwork_path.suffix == ".png" else "image/jpeg"
                    pic.data = artwork_path.read_bytes()
                    audio.clear_pictures()
                    audio.add_picture(pic)
                audio.save()
            elif ext in {".m4a", ".alac", ".mp4"}:
                from mutagen.mp4 import MP4, MP4Cover

                audio = MP4(str(audio_path))
                if title:
                    audio["\xa9nam"] = [title]
                if artist:
                    audio["\xa9ART"] = [artist]
                if album:
                    audio["\xa9alb"] = [album]
                if artwork_path and artwork_path.exists():
                    fmt = MP4Cover.FORMAT_PNG if artwork_path.suffix == ".png" else MP4Cover.FORMAT_JPEG
                    audio["covr"] = [MP4Cover(artwork_path.read_bytes(), imageformat=fmt)]
                audio.save()
            else:
                audio = mutagen.File(str(audio_path), easy=True)
                if audio is not None:
                    if title:
                        audio["title"] = title
                    if artist:
                        audio["artist"] = artist
                    if album:
                        audio["album"] = album
                    audio.save()
        except Exception:
            pass
