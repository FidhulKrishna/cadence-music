"""Pluggable 'My Free Sources' search & match ranking engine for Cadence."""

from __future__ import annotations

import hashlib
import re
import secrets
import uuid
from difflib import SequenceMatcher
from pathlib import Path
from typing import Any
from urllib.parse import quote, quote_plus, urlencode

from .audio_inspect import LOSSLESS_EXTENSIONS, inspect_audio_file
from .identifier import HttpClient, split_artist_title
from .models import SourceCandidate, SourceConfig, SourceKind, TrackIdentity

NORMALIZE_RE = re.compile(r"[^a-z0-9\s]+")
AUDIO_GLOBS = ("*.flac", "*.alac", "*.m4a", "*.wav", "*.aiff", "*.mp3", "*.opus")


def _normalize(text: str) -> str:
    cleaned = NORMALIZE_RE.sub(" ", (text or "").lower())
    return " ".join(cleaned.split())


def _text_similarity(a: str, b: str) -> float:
    na, nb = _normalize(a), _normalize(b)
    if not na or not nb:
        return 0.0
    if na == nb:
        return 1.0
    ratio = SequenceMatcher(None, na, nb).ratio()
    tokens_a = set(na.split())
    tokens_b = set(nb.split())
    overlap = len(tokens_a & tokens_b) / max(len(tokens_a), len(tokens_b), 1)
    return max(ratio, 0.85 * overlap + 0.15 * ratio)


def score_candidate(identity: TrackIdentity, candidate: SourceCandidate, prefer_lossless: bool = True) -> float:
    """Compute weighted match + audio quality score in [0.0, 1.0]."""
    title_sim = _text_similarity(identity.title, candidate.title)
    if identity.artist and candidate.artist:
        artist_sim = _text_similarity(identity.artist, candidate.artist)
        base = 0.56 * title_sim + 0.44 * artist_sim
    elif identity.artist:
        # Check if artist appears in candidate title
        artist_in_title = 0.7 if _normalize(identity.artist) in _normalize(candidate.title) else 0.0
        base = 0.72 * title_sim + 0.28 * artist_in_title
    else:
        base = title_sim

    duration_bonus = 0.0
    if identity.duration_sec and candidate.duration_sec:
        diff = abs(identity.duration_sec - candidate.duration_sec)
        if diff <= 3.0:
            duration_bonus = 0.06
        elif diff <= 10.0:
            duration_bonus = 0.02
        elif diff > 45.0:
            duration_bonus = -0.15

    quality_bonus = 0.0
    if prefer_lossless:
        if candidate.is_true_lossless and candidate.format_ext.lower() in {"flac", "alac", "wav"}:
            quality_bonus = 0.08
            if (candidate.bit_depth or 16) >= 24 or (candidate.sample_rate_hz or 44100) > 48000:
                quality_bonus += 0.02
        elif candidate.is_lossless:
            quality_bonus = 0.04

    final_score = max(0.0, min(1.0, (0.86 * base) + max(-0.15, duration_bonus) + quality_bonus))
    return round(final_score, 4)


def _format_quality_label(ext: str, is_lossless: bool, sample_rate: int | None, bit_depth: int | None) -> str:
    ext_u = ext.upper()
    if is_lossless:
        if bit_depth and sample_rate:
            khz = sample_rate / 1000.0
            khz_str = f"{khz:g}"
            return f"{bit_depth}-bit / {khz_str} kHz {ext_u}"
        return f"Lossless {ext_u}"
    return ext_u


class SourceRegistry:
    """Searches user-configured sources & open lossless catalogs in priority order."""

    def __init__(self, local_library_dir: Path, http: HttpClient | None = None) -> None:
        self.local_library_dir = local_library_dir
        self.http = http or HttpClient()

    def search_all(
        self,
        identity: TrackIdentity,
        sources: list[SourceConfig],
        prefer_lossless: bool = True,
    ) -> list[SourceCandidate]:
        all_candidates: list[SourceCandidate] = []
        for src in sources:
            if not src.enabled:
                continue
            try:
                found = self.search_source(identity, src)
                for cand in found:
                    cand.match_score = score_candidate(identity, cand, prefer_lossless=prefer_lossless)
                    all_candidates.append(cand)
            except Exception:
                # One failing or unreachable source should never break other sources
                continue

        all_candidates.sort(
            key=lambda c: (
                c.match_score,
                1 if (prefer_lossless and c.is_true_lossless) else 0,
                1 if c.format_ext.lower() == "flac" else 0,
            ),
            reverse=True,
        )
        return all_candidates

    def search_source(self, identity: TrackIdentity, src: SourceConfig) -> list[SourceCandidate]:
        if src.kind == SourceKind.LOCAL_FOLDER:
            return self._search_local_folder(identity, src)
        if src.kind == SourceKind.INTERNET_ARCHIVE:
            return self._search_internet_archive(identity, src)
        if src.kind == SourceKind.JAMENDO:
            return self._search_jamendo(identity, src)
        if src.kind == SourceKind.SUBSONIC:
            return self._search_subsonic(identity, src)
        if src.kind == SourceKind.CUSTOM_JSON:
            return self._search_custom_json(identity, src)
        return []

    def _search_local_folder(self, identity: TrackIdentity, src: SourceConfig) -> list[SourceCandidate]:
        root = Path(src.base_url) if src.base_url else self.local_library_dir
        if not root.exists():
            return []

        norm_title = _normalize(identity.title)
        norm_artist = _normalize(identity.artist)
        results: list[SourceCandidate] = []
        files: list[Path] = []
        for pattern in AUDIO_GLOBS:
            files.extend(root.rglob(pattern))

        for path in files[:500]:
            stem_norm = _normalize(path.stem)
            if norm_title and norm_title not in stem_norm and _text_similarity(identity.title, path.stem) < 0.45:
                if not (norm_artist and norm_artist in stem_norm):
                    continue
            artist, title = split_artist_title(path.stem)
            insp = inspect_audio_file(path)
            results.append(
                SourceCandidate(
                    id=f"local-{uuid.uuid4().hex[:10]}",
                    source_id=src.id,
                    source_name=src.name,
                    source_type=src.kind.value,
                    title=title or path.stem,
                    artist=artist or identity.artist,
                    format_ext=insp.format_ext,
                    quality_label=_format_quality_label(
                        insp.format_ext, insp.is_lossless, insp.sample_rate_hz, insp.bit_depth
                    ),
                    is_lossless=insp.is_lossless,
                    is_true_lossless=insp.is_lossless,
                    sample_rate_hz=insp.sample_rate_hz,
                    bit_depth=insp.bit_depth,
                    size_bytes=insp.size_bytes,
                    duration_sec=insp.duration_sec,
                    download_url=path.resolve().as_uri(),
                    provenance=f"Local Library ({src.name})",
                )
            )
        return results

    def _search_internet_archive(self, identity: TrackIdentity, src: SourceConfig) -> list[SourceCandidate]:
        base = (src.base_url or "https://archive.org").rstrip("/")
        terms = [p for p in (identity.artist, identity.title) if p]
        if not terms:
            return []
        query = " ".join(terms)
        # Prefer etree / audio collections with FLAC format
        q_param = f"({query}) AND mediatype:(audio OR etree)"
        search_url = (
            f"{base}/advancedsearch.php?"
            + urlencode(
                {
                    "q": q_param,
                    "fl[]": "identifier,title,creator,format",
                    "rows": "6",
                    "output": "json",
                }
            )
        )
        data = self.http.get_json(search_url)
        docs = (data.get("response") or {}).get("docs") or []

        candidates: list[SourceCandidate] = []
        for doc in docs[:5]:
            identifier = doc.get("identifier")
            if not identifier:
                continue
            try:
                meta = self.http.get_json(f"{base}/metadata/{quote(identifier)}")
            except Exception:
                continue

            files = meta.get("files") or []
            cover_file = next(
                (
                    f.get("name")
                    for f in files
                    if str(f.get("name", "")).lower().endswith((".jpg", ".jpeg", ".png"))
                ),
                None,
            )
            artwork_url = f"{base}/download/{quote(identifier)}/{quote(cover_file)}" if cover_file else None
            item_meta = meta.get("metadata") or {}
            creator = item_meta.get("creator") or doc.get("creator") or identity.artist
            if isinstance(creator, list):
                creator = ", ".join(str(x) for x in creator)
            album_title = item_meta.get("title") or doc.get("title") or ""
            if isinstance(album_title, list):
                album_title = str(album_title[0])

            # Pick audio files inside item, prioritizing .flac
            audio_files = [
                f
                for f in files
                if str(f.get("name", "")).lower().endswith((".flac", ".m4a", ".mp3", ".ogg"))
                and str(f.get("source", "original")).lower() in {"original", "derivative"}
            ]
            # Sort so .flac comes first
            audio_files.sort(key=lambda f: 0 if str(f.get("name", "")).lower().endswith(".flac") else 1)

            for f in audio_files[:8]:
                fname = str(f.get("name", ""))
                ext = Path(fname).suffix.lstrip(".").lower()
                is_lossless = ext in LOSSLESS_EXTENSIONS
                track_title = str(f.get("title") or Path(fname).stem)
                track_artist = str(f.get("artist") or creator or identity.artist)
                length_val = f.get("length")
                duration_sec = _parse_duration_str(length_val)
                size_bytes = int(f["size"]) if str(f.get("size", "")).isdigit() else None

                # Filter out completely unrelated tracks inside large concert items
                if _text_similarity(identity.title, track_title) < 0.35 and len(audio_files) > 2:
                    continue

                candidates.append(
                    SourceCandidate(
                        id=f"ia-{uuid.uuid4().hex[:10]}",
                        source_id=src.id,
                        source_name=src.name,
                        source_type=src.kind.value,
                        title=track_title,
                        artist=track_artist,
                        album=str(f.get("album") or album_title),
                        format_ext=ext,
                        quality_label=_format_quality_label(ext, is_lossless, None, None),
                        is_lossless=is_lossless,
                        is_true_lossless=is_lossless,
                        size_bytes=size_bytes,
                        duration_sec=duration_sec,
                        download_url=f"{base}/download/{quote(identifier)}/{quote(fname)}",
                        artwork_url=artwork_url,
                        provenance=f"Internet Archive ({identifier})",
                    )
                )
        return candidates

    def _search_jamendo(self, identity: TrackIdentity, src: SourceConfig) -> list[SourceCandidate]:
        if not src.api_key:
            return []
        base = (src.base_url or "https://api.jamendo.com/v3.0").rstrip("/")
        query = identity.search_query()
        url = (
            f"{base}/tracks/?"
            + urlencode(
                {
                    "client_id": src.api_key,
                    "format": "json",
                    "limit": "8",
                    "search": query,
                    "audioformat": "flac",
                    "include": "musicinfo",
                }
            )
        )
        data = self.http.get_json(url)
        tracks = data.get("results") or []
        results: list[SourceCandidate] = []
        for t in tracks:
            dl_url = t.get("audiodownload") or t.get("audio")
            if not dl_url:
                continue
            audiodownload_allowed = t.get("audiodownload_allowed", True)
            if not audiodownload_allowed and not t.get("audio"):
                continue
            ext = "flac" if "flac" in dl_url.lower() else "mp3"
            is_lossless = ext == "flac"
            results.append(
                SourceCandidate(
                    id=f"jam-{uuid.uuid4().hex[:10]}",
                    source_id=src.id,
                    source_name=src.name,
                    source_type=src.kind.value,
                    title=str(t.get("name") or identity.title),
                    artist=str(t.get("artist_name") or identity.artist),
                    album=str(t.get("album_name") or ""),
                    format_ext=ext,
                    quality_label=_format_quality_label(ext, is_lossless, 44100 if is_lossless else None, 16 if is_lossless else None),
                    is_lossless=is_lossless,
                    is_true_lossless=is_lossless,
                    duration_sec=float(t["duration"]) if t.get("duration") else None,
                    download_url=dl_url,
                    artwork_url=t.get("album_image") or t.get("image"),
                    provenance="Jamendo Creative Commons",
                )
            )
        return results

    def _search_subsonic(self, identity: TrackIdentity, src: SourceConfig) -> list[SourceCandidate]:
        if not src.base_url or not src.username or not src.password:
            return []
        base = src.base_url.rstrip("/")
        salt = secrets.token_hex(6)
        token = hashlib.md5((src.password + salt).encode("utf-8")).hexdigest()
        auth_params = {
            "u": src.username,
            "t": token,
            "s": salt,
            "v": "1.16.1",
            "c": "Cadence",
            "f": "json",
        }
        search_params = dict(auth_params)
        search_params.update({"query": identity.search_query(), "songCount": "10", "albumCount": "0", "artistCount": "0"})
        data = self.http.get_json(f"{base}/rest/search3.view?{urlencode(search_params)}")
        sub_resp = data.get("subsonic-response") or {}
        songs = ((sub_resp.get("searchResult3") or {}).get("song")) or []

        candidates: list[SourceCandidate] = []
        for song in songs:
            song_id = song.get("id")
            if not song_id:
                continue
            ext = str(song.get("suffix") or "flac").lower()
            is_lossless = ext in LOSSLESS_EXTENSIONS
            dl_params = dict(auth_params)
            dl_params["id"] = str(song_id)
            dl_url = f"{base}/rest/download.view?{urlencode(dl_params)}"
            art_url = None
            if song.get("coverArt"):
                art_params = dict(auth_params)
                art_params.update({"id": str(song["coverArt"]), "size": "1000"})
                art_url = f"{base}/rest/getCoverArt.view?{urlencode(art_params)}"

            bit_depth = song.get("bitDepth")
            sample_rate = song.get("samplingRate")
            candidates.append(
                SourceCandidate(
                    id=f"sub-{uuid.uuid4().hex[:10]}",
                    source_id=src.id,
                    source_name=src.name,
                    source_type=src.kind.value,
                    title=str(song.get("title") or identity.title),
                    artist=str(song.get("artist") or identity.artist),
                    album=str(song.get("album") or ""),
                    format_ext=ext,
                    quality_label=_format_quality_label(
                        ext,
                        is_lossless,
                        int(sample_rate) if sample_rate else None,
                        int(bit_depth) if bit_depth else None,
                    ),
                    is_lossless=is_lossless,
                    is_true_lossless=is_lossless,
                    sample_rate_hz=int(sample_rate) if sample_rate else None,
                    bit_depth=int(bit_depth) if bit_depth else None,
                    size_bytes=int(song["size"]) if song.get("size") else None,
                    duration_sec=float(song["duration"]) if song.get("duration") else None,
                    download_url=dl_url,
                    artwork_url=art_url,
                    provenance=f"Subsonic ({src.name})",
                )
            )
        return candidates

    def _search_custom_json(self, identity: TrackIdentity, src: SourceConfig) -> list[SourceCandidate]:
        if not src.base_url:
            return []
        tpl = src.base_url.strip()
        query = identity.search_query()
        if "{query}" in tpl or "{title}" in tpl or "{artist}" in tpl:
            url = (
                tpl.replace("{query}", quote_plus(query))
                .replace("{title}", quote_plus(identity.title))
                .replace("{artist}", quote_plus(identity.artist))
                .replace("{isrc}", quote_plus(identity.isrc or ""))
            )
        else:
            sep = "&" if "?" in tpl else "?"
            url = f"{tpl}{sep}" + urlencode(
                {
                    "q": query,
                    "title": identity.title,
                    "artist": identity.artist,
                }
            )
        headers: dict[str, str] = {}
        if src.api_key:
            headers["Authorization"] = f"Bearer {src.api_key}"

        payload = self.http.get_json(url, headers=headers)
        if isinstance(payload, list):
            items = payload
        elif isinstance(payload, dict):
            items = payload.get("results") or payload.get("tracks") or payload.get("items") or payload.get("data") or []
        else:
            items = []

        results: list[SourceCandidate] = []
        for item in items:
            if not isinstance(item, dict):
                continue
            dl_url = str(item.get("download_url") or item.get("url") or "").strip()
            if not dl_url:
                continue
            ext = str(item.get("format") or Path(dl_url.split("?")[0]).suffix.lstrip(".") or "flac").lower()
            is_lossless = bool(item.get("lossless", ext in LOSSLESS_EXTENSIONS))
            sr = int(item["sample_rate"]) if item.get("sample_rate") else None
            bd = int(item["bit_depth"]) if item.get("bit_depth") else None
            results.append(
                SourceCandidate(
                    id=f"cust-{uuid.uuid4().hex[:10]}",
                    source_id=src.id,
                    source_name=src.name,
                    source_type=src.kind.value,
                    title=str(item.get("title") or identity.title),
                    artist=str(item.get("artist") or identity.artist),
                    album=str(item.get("album") or ""),
                    format_ext=ext,
                    quality_label=str(item.get("quality_label") or _format_quality_label(ext, is_lossless, sr, bd)),
                    is_lossless=is_lossless,
                    is_true_lossless=bool(item.get("true_lossless", is_lossless)),
                    sample_rate_hz=sr,
                    bit_depth=bd,
                    size_bytes=int(item["size_bytes"]) if item.get("size_bytes") else None,
                    duration_sec=float(item["duration"]) if item.get("duration") else None,
                    download_url=dl_url,
                    artwork_url=item.get("artwork_url"),
                    provenance=f"Custom Source ({src.name})",
                    headers=headers,
                )
            )
        return results


def _parse_duration_str(val: Any) -> float | None:
    if val is None:
        return None
    if isinstance(val, (int, float)):
        return float(val)
    text = str(val).strip()
    if text.replace(".", "", 1).isdigit():
        return float(text)
    if ":" in text:
        parts = text.split(":")
        try:
            nums = [float(p) for p in parts]
            if len(nums) == 2:
                return nums[0] * 60 + nums[1]
            if len(nums) == 3:
                return nums[0] * 3600 + nums[1] * 60 + nums[2]
        except ValueError:
            return None
    return None
