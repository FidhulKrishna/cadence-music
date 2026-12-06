"""Intelligent song identification from shared links, metadata, and text."""

from __future__ import annotations

import html
import json
import re
import shutil
import subprocess
import tempfile
from html.parser import HTMLParser
from pathlib import Path
from typing import Any
from urllib.parse import quote, quote_plus, urlparse
from urllib.request import Request, urlopen

from .models import ParsedShare, Platform, TrackIdentity

DEFAULT_USER_AGENT = (
    "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) "
    "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
)

NOISE_PATTERNS = [
    r"\((?:official\s*(?:music\s*)?video|official\s*audio|lyric\s*video|lyrics?|audio|hd|4k|hq|visualizer|live(?:\s+at[^)]*)?|remaster(?:ed)?(?:\s*\d{4})?)\)",
    r"\[(?:official\s*(?:music\s*)?video|official\s*audio|lyric\s*video|lyrics?|audio|hd|4k|hq|visualizer|explicit|remaster(?:ed)?(?:\s*\d{4})?)\]",
    r"\b(?:official\s+music\s+video|official\s+video|official\s+audio|lyric\s+video)\b",
]
FEAT_PATTERN = re.compile(r"\s+(?:feat\.?|ft\.?|featuring)\s+[^(\[\-|]+", re.IGNORECASE)
TOPIC_SUFFIX_RE = re.compile(r"\s*-\s*Topic$", re.IGNORECASE)
VEVO_SUFFIX_RE = re.compile(r"VEVO$", re.IGNORECASE)
MULTI_SPACE_RE = re.compile(r"\s+")


class _MetaHTMLParser(HTMLParser):
    """Lightweight OpenGraph / <title> extractor using stdlib HTMLParser."""

    def __init__(self) -> None:
        super().__init__()
        self.meta: dict[str, str] = {}
        self._in_title = False
        self._title_parts: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        tag_l = tag.lower()
        if tag_l == "title":
            self._in_title = True
        elif tag_l == "meta":
            attr_map = {k.lower(): (v or "") for k, v in attrs}
            key = (attr_map.get("property") or attr_map.get("name") or "").strip().lower()
            content = attr_map.get("content", "").strip()
            if key and content and key not in self.meta:
                self.meta[key] = html.unescape(content)

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() == "title":
            self._in_title = False

    def handle_data(self, data: str) -> None:
        if self._in_title:
            self._title_parts.append(data)

    @property
    def page_title(self) -> str:
        return html.unescape("".join(self._title_parts)).strip()


class HttpClient:
    """Thin HTTP wrapper so identification & source connectors can be tested cleanly."""

    def __init__(self, timeout_sec: float = 15.0) -> None:
        self.timeout_sec = timeout_sec

    def open_stream(self, url: str, headers: dict[str, str] | None = None):
        req_headers = {"User-Agent": DEFAULT_USER_AGENT}
        if headers:
            req_headers.update(headers)
        req = Request(url, headers=req_headers)
        return urlopen(req, timeout=self.timeout_sec)

    def get_bytes(self, url: str, headers: dict[str, str] | None = None) -> tuple[bytes, str]:
        with self.open_stream(url, headers=headers) as resp:
            return resp.read(), resp.geturl()

    def get_text(self, url: str, headers: dict[str, str] | None = None) -> tuple[str, str]:
        data, final_url = self.get_bytes(url, headers=headers)
        return data.decode("utf-8", errors="replace"), final_url

    def get_json(self, url: str, headers: dict[str, str] | None = None) -> Any:
        text, _ = self.get_text(url, headers=headers)
        return json.loads(text)


def clean_music_title(raw: str) -> str:
    """Strip common video/social platform suffixes while keeping core song title."""
    cleaned = html.unescape(raw or "").strip()
    for pat in NOISE_PATTERNS:
        cleaned = re.sub(pat, "", cleaned, flags=re.IGNORECASE)
    # Remove trailing "| Channel" or "// Something"
    cleaned = re.sub(r"\s*\|\s*[^|]+$", "", cleaned)
    cleaned = MULTI_SPACE_RE.sub(" ", cleaned).strip(" -–—|")
    return cleaned


def clean_artist_name(raw: str) -> str:
    artist = html.unescape(raw or "").strip()
    artist = TOPIC_SUFFIX_RE.sub("", artist)
    if len(artist) > 4 and VEVO_SUFFIX_RE.search(artist):
        artist = VEVO_SUFFIX_RE.sub("", artist)
    return MULTI_SPACE_RE.sub(" ", artist).strip()


def split_artist_title(raw_title: str, fallback_artist: str = "") -> tuple[str, str]:
    """Split 'Artist - Track' strings intelligently."""
    cleaned = clean_music_title(raw_title)
    for sep in (" - ", " – ", " — ", " · "):
        if sep in cleaned:
            left, right = cleaned.split(sep, 1)
            left = clean_artist_name(left)
            right = clean_music_title(right)
            if left and right:
                return left, right
    return clean_artist_name(fallback_artist), cleaned


def _parse_opengraph(html_text: str) -> tuple[dict[str, str], str]:
    parser = _MetaHTMLParser()
    parser.feed(html_text)
    return parser.meta, parser.page_title


def _upgrade_itunes_artwork(url: str | None) -> str | None:
    if not url:
        return None
    return re.sub(r"/\d+x\d+bb\.", "/1000x1000bb.", url)


class TrackIdentifier:
    """Identifies canonical song metadata from any share source."""

    def __init__(
        self,
        http: HttpClient | None = None,
        yt_dlp_cookies_file: str = "",
        acoustid_api_key: str = "",
    ) -> None:
        self.http = http or HttpClient()
        self.yt_dlp_cookies_file = yt_dlp_cookies_file
        self.acoustid_api_key = acoustid_api_key

    def identify(
        self,
        parsed: ParsedShare,
        hint_title: str | None = None,
        hint_artist: str | None = None,
    ) -> TrackIdentity:
        """Identify a shared item and enrich with canonical track metadata."""
        if hint_title and hint_title.strip():
            base = TrackIdentity(
                title=clean_music_title(hint_title),
                artist=clean_artist_name(hint_artist or ""),
                confidence=0.9,
                source_platform=parsed.platform.value,
                raw_title=hint_title,
            )
            return self._enrich_canonical(base)

        if parsed.platform == Platform.TEXT_QUERY:
            artist, title = split_artist_title(parsed.cleaned_query or "")
            base = TrackIdentity(
                title=title or (parsed.cleaned_query or ""),
                artist=artist,
                confidence=0.75 if artist and title else 0.6,
                source_platform=Platform.TEXT_QUERY.value,
                raw_title=parsed.raw_input,
            )
            return self._enrich_canonical(base)

        if parsed.platform == Platform.DIRECT_AUDIO and parsed.url:
            filename = Path(urlparse(parsed.url).path).stem.replace("_", " ")
            artist, title = split_artist_title(filename)
            return TrackIdentity(
                title=title or filename or "Audio Track",
                artist=artist,
                confidence=0.85,
                source_platform=Platform.DIRECT_AUDIO.value,
                raw_title=filename,
            )

        if parsed.platform == Platform.APPLE_MUSIC and parsed.url:
            ident = self._identify_apple_music(parsed)
            if ident:
                return ident

        if parsed.platform == Platform.SPOTIFY and parsed.url:
            ident = self._identify_spotify(parsed)
            if ident:
                return self._enrich_canonical(ident)

        if parsed.platform == Platform.YOUTUBE and parsed.url:
            ident = self._identify_youtube(parsed)
            if ident:
                return self._enrich_canonical(ident)

        if parsed.platform == Platform.INSTAGRAM and parsed.url:
            ident = self._identify_instagram(parsed)
            if ident:
                return self._enrich_canonical(ident)

        if parsed.url:
            ident = self._identify_generic_url(parsed)
            if ident:
                return self._enrich_canonical(ident)

        return TrackIdentity(
            title=parsed.cleaned_query or parsed.url or "Unknown Track",
            confidence=0.2,
            source_platform=parsed.platform.value,
            raw_title=parsed.raw_input,
        )

    def _identify_apple_music(self, parsed: ParsedShare) -> TrackIdentity | None:
        if parsed.external_id:
            try:
                data = self.http.get_json(
                    f"https://itunes.apple.com/lookup?id={quote_plus(parsed.external_id)}"
                )
                results = data.get("results") or []
                for item in results:
                    if item.get("wrapperType") == "track" or item.get("trackName"):
                        duration = item.get("trackTimeMillis")
                        year = None
                        release_date = item.get("releaseDate") or ""
                        if len(release_date) >= 4 and release_date[:4].isdigit():
                            year = int(release_date[:4])
                        return TrackIdentity(
                            title=item.get("trackName", ""),
                            artist=item.get("artistName", ""),
                            album=item.get("collectionName", ""),
                            duration_sec=(duration / 1000.0) if duration else None,
                            artwork_url=_upgrade_itunes_artwork(item.get("artworkUrl100")),
                            release_year=year,
                            confidence=0.98,
                            source_platform=Platform.APPLE_MUSIC.value,
                            raw_title=item.get("trackName", ""),
                        )
            except Exception:
                pass
        return self._identify_generic_url(parsed)

    def _identify_spotify(self, parsed: ParsedShare) -> TrackIdentity | None:
        url = parsed.url or ""
        title = ""
        artist = ""
        artwork = None

        try:
            oembed = self.http.get_json(
                f"https://open.spotify.com/oembed?url={quote_plus(url)}"
            )
            title = clean_music_title(oembed.get("title", ""))
            artwork = oembed.get("thumbnail_url")
        except Exception:
            pass

        try:
            html_text, final_url = self.http.get_text(url)
            meta, page_title = _parse_opengraph(html_text)
            og_title = meta.get("og:title") or page_title
            og_desc = meta.get("og:description") or meta.get("description") or ""
            artwork = artwork or meta.get("og:image")
            # Spotify og:description typically looks like:
            # "Artist · Song · 2023" or "Listen to X on Spotify. Artist · Song · 2020."
            if og_title and not title:
                title = clean_music_title(re.sub(r"\s*[-|]\s*song.*spotify.*$", "", og_title, flags=re.I))
            if "·" in og_desc:
                parts = [p.strip() for p in og_desc.split("·") if p.strip()]
                if parts:
                    candidate_artist = re.sub(r"^Listen to\s+.*?on Spotify\.\s*", "", parts[0], flags=re.I)
                    if candidate_artist and candidate_artist.lower() not in {"song", "track", "single"}:
                        artist = clean_artist_name(candidate_artist)
            # Also handle "Song by Artist" in page title
            if not artist and og_title:
                m = re.search(r"^(.+?)\s*-\s*song and lyrics by\s+(.+?)\s*\|", og_title, re.I)
                if m:
                    title = clean_music_title(m.group(1))
                    artist = clean_artist_name(m.group(2))
        except Exception:
            pass

        if title:
            if not artist and " - " in title:
                artist, title = split_artist_title(title)
            return TrackIdentity(
                title=title,
                artist=artist,
                artwork_url=artwork,
                confidence=0.92 if artist else 0.72,
                source_platform=Platform.SPOTIFY.value,
                raw_title=title,
            )
        return None

    def _identify_youtube(self, parsed: ParsedShare) -> TrackIdentity | None:
        url = parsed.url or ""
        # 1. Try yt-dlp metadata if installed (no media download, metadata only)
        if shutil.which("yt-dlp"):
            meta = self._ytdlp_dump_json(url)
            if meta:
                track = meta.get("track")
                artist = meta.get("artist") or meta.get("creator")
                album = meta.get("album") or ""
                duration = meta.get("duration")
                thumb = meta.get("thumbnail")
                raw_title = meta.get("title") or ""
                if track and artist:
                    return TrackIdentity(
                        title=clean_music_title(track),
                        artist=clean_artist_name(artist),
                        album=album,
                        duration_sec=float(duration) if duration else None,
                        artwork_url=thumb,
                        confidence=0.94,
                        source_platform=Platform.YOUTUBE.value,
                        raw_title=raw_title,
                    )
                uploader = meta.get("uploader") or meta.get("channel") or ""
                parsed_artist, parsed_title = split_artist_title(raw_title, fallback_artist=uploader)
                return TrackIdentity(
                    title=parsed_title or raw_title,
                    artist=parsed_artist,
                    album=album,
                    duration_sec=float(duration) if duration else None,
                    artwork_url=thumb,
                    confidence=0.82 if parsed_artist else 0.65,
                    source_platform=Platform.YOUTUBE.value,
                    raw_title=raw_title,
                )

        # 2. Fallback to YouTube oEmbed API (works without yt-dlp)
        try:
            oembed = self.http.get_json(
                f"https://www.youtube.com/oembed?url={quote_plus(url)}&format=json"
            )
            raw_title = oembed.get("title", "")
            author = oembed.get("author_name", "")
            artist, title = split_artist_title(raw_title, fallback_artist=author)
            return TrackIdentity(
                title=title or raw_title,
                artist=artist,
                artwork_url=oembed.get("thumbnail_url"),
                confidence=0.80 if artist and title else 0.60,
                source_platform=Platform.YOUTUBE.value,
                raw_title=raw_title,
            )
        except Exception:
            pass

        return self._identify_generic_url(parsed)

    def _identify_instagram(self, parsed: ParsedShare) -> TrackIdentity | None:
        url = parsed.url or ""
        # 1. Inspect OpenGraph metadata from Instagram share page
        try:
            html_text, _ = self.http.get_text(url)
            meta, page_title = _parse_opengraph(html_text)
            raw_title = meta.get("og:title") or page_title
            desc = meta.get("og:description") or meta.get("description") or ""
            artwork = meta.get("og:image")

            # Instagram titles/descriptions often look like:
            # 'Artist · Song Title' or 'username on Instagram: "Song - Artist ..."'
            for field_text in (raw_title, desc):
                audio_match = re.search(r"([A-Za-z0-9 &.'-]+)\s*·\s*([A-Za-z0-9 &.'()-]+)", field_text)
                if audio_match:
                    cand_a = clean_artist_name(audio_match.group(1))
                    cand_t = clean_music_title(audio_match.group(2))
                    if cand_t and "instagram" not in cand_t.lower() and "original audio" not in cand_t.lower():
                        return TrackIdentity(
                            title=cand_t,
                            artist=cand_a,
                            artwork_url=artwork,
                            confidence=0.80,
                            source_platform=Platform.INSTAGRAM.value,
                            raw_title=raw_title,
                        )

            combined = f"{raw_title}\n{desc}".strip()

            quote_match = re.search(r"on Instagram:\s*[\"“](.+?)[\"”]", combined)
            if quote_match:
                snippet = quote_match.group(1).split("#")[0].strip()
                artist, title = split_artist_title(snippet)
                if title:
                    return TrackIdentity(
                        title=title,
                        artist=artist,
                        artwork_url=artwork,
                        confidence=0.65,
                        source_platform=Platform.INSTAGRAM.value,
                        raw_title=snippet,
                    )
        except Exception:
            pass

        # 2. If yt-dlp + fpcalc + AcoustID key are configured, fingerprint short audio clip
        if shutil.which("yt-dlp") and shutil.which("fpcalc") and self.acoustid_api_key:
            ident = self._fingerprint_via_acoustid(url, Platform.INSTAGRAM.value)
            if ident:
                return ident

        return self._identify_generic_url(parsed)

    def _identify_generic_url(self, parsed: ParsedShare) -> TrackIdentity | None:
        url = parsed.url or ""
        if not url:
            return None
        try:
            html_text, _ = self.http.get_text(url)
            meta, page_title = _parse_opengraph(html_text)
            raw_title = meta.get("og:title") or page_title
            if raw_title:
                artist, title = split_artist_title(raw_title)
                return TrackIdentity(
                    title=title or raw_title,
                    artist=artist,
                    artwork_url=meta.get("og:image"),
                    confidence=0.65 if artist else 0.50,
                    source_platform=parsed.platform.value,
                    raw_title=raw_title,
                )
        except Exception:
            pass
        return None

    def _ytdlp_dump_json(self, url: str) -> dict[str, Any] | None:
        cmd = ["yt-dlp", "--dump-single-json", "--no-playlist", "--no-warnings", "--skip-download"]
        if self.yt_dlp_cookies_file:
            cmd.extend(["--cookies", self.yt_dlp_cookies_file])
        cmd.append(url)
        try:
            proc = subprocess.run(cmd, capture_output=True, text=True, timeout=20, check=False)
            if proc.returncode == 0 and proc.stdout.strip():
                return json.loads(proc.stdout)
        except Exception:
            pass
        return None

    def _fingerprint_via_acoustid(self, url: str, platform: str) -> TrackIdentity | None:
        try:
            with tempfile.TemporaryDirectory() as tmp:
                out_tpl = str(Path(tmp) / "clip.%(ext)s")
                cmd = ["yt-dlp", "-x", "--audio-format", "wav", "-o", out_tpl, "--no-playlist", url]
                if self.yt_dlp_cookies_file:
                    cmd[1:1] = ["--cookies", self.yt_dlp_cookies_file]
                proc = subprocess.run(cmd, capture_output=True, text=True, timeout=30, check=False)
                if proc.returncode != 0:
                    return None
                audio_files = list(Path(tmp).glob("clip.*"))
                if not audio_files:
                    return None
                fp_proc = subprocess.run(
                    ["fpcalc", "-json", str(audio_files[0])],
                    capture_output=True,
                    text=True,
                    timeout=15,
                    check=False,
                )
                if fp_proc.returncode != 0:
                    return None
                fp_data = json.loads(fp_proc.stdout)
                duration = int(fp_data.get("duration", 0))
                fingerprint = fp_data.get("fingerprint", "")
                if not fingerprint:
                    return None
                api_url = (
                    "https://api.acoustid.org/v2/lookup"
                    f"?client={quote_plus(self.acoustid_api_key)}"
                    f"&meta=recordings+releasegroups+compress"
                    f"&duration={duration}&fingerprint={quote_plus(fingerprint)}"
                )
                resp = self.http.get_json(api_url)
                results = resp.get("results") or []
                if results and results[0].get("recordings"):
                    rec = results[0]["recordings"][0]
                    artists = rec.get("artists") or []
                    artist_name = artists[0].get("name", "") if artists else ""
                    rgs = rec.get("releasegroups") or []
                    album_name = rgs[0].get("title", "") if rgs else ""
                    return TrackIdentity(
                        title=rec.get("title", ""),
                        artist=artist_name,
                        album=album_name,
                        duration_sec=float(duration) if duration else None,
                        confidence=float(results[0].get("score", 0.85)),
                        source_platform=platform,
                        raw_title=rec.get("title", ""),
                    )
        except Exception:
            pass
        return None

    def _enrich_canonical(self, identity: TrackIdentity) -> TrackIdentity:
        """Cross-check and enrich metadata with iTunes Search API (fast, free, high-res art)."""
        query = identity.search_query()
        if not query:
            return identity
        # Clean feat. for broader canonical lookup
        clean_q = FEAT_PATTERN.sub("", query).strip()
        try:
            url = f"https://itunes.apple.com/search?term={quote_plus(clean_q)}&entity=song&limit=5"
            data = self.http.get_json(url)
            results = data.get("results") or []
            if results:
                best = self._pick_best_itunes_match(identity, results)
                if best:
                    duration_ms = best.get("trackTimeMillis")
                    year = identity.release_year
                    rdate = best.get("releaseDate") or ""
                    if not year and len(rdate) >= 4 and rdate[:4].isdigit():
                        year = int(rdate[:4])
                    return TrackIdentity(
                        title=best.get("trackName") or identity.title,
                        artist=best.get("artistName") or identity.artist,
                        album=best.get("collectionName") or identity.album,
                        duration_sec=identity.duration_sec or ((duration_ms / 1000.0) if duration_ms else None),
                        isrc=identity.isrc,
                        artwork_url=_upgrade_itunes_artwork(best.get("artworkUrl100")) or identity.artwork_url,
                        release_year=year,
                        confidence=max(identity.confidence, 0.90),
                        source_platform=identity.source_platform,
                        raw_title=identity.raw_title,
                    )
        except Exception:
            pass
        return identity

    def _pick_best_itunes_match(
        self, identity: TrackIdentity, results: list[dict[str, Any]]
    ) -> dict[str, Any] | None:
        target_title = identity.title.lower()
        target_artist = identity.artist.lower()
        best_item = None
        best_score = -1.0
        for item in results:
            t_name = (item.get("trackName") or "").lower()
            a_name = (item.get("artistName") or "").lower()
            score = 0.0
            if target_title and (target_title in t_name or t_name in target_title):
                score += 0.55
            if target_artist and (target_artist in a_name or a_name in target_artist):
                score += 0.45
            if not target_artist and target_title in t_name:
                score += 0.70
            if identity.duration_sec and item.get("trackTimeMillis"):
                diff = abs(identity.duration_sec - item["trackTimeMillis"] / 1000.0)
                if diff <= 4.0:
                    score += 0.15
            if score > best_score:
                best_score = score
                best_item = item
        return best_item if best_score >= 0.45 else None
