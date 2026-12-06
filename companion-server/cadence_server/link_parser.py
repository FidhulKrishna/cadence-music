"""Universal share link and text query parser for Cadence."""

from __future__ import annotations

import re
from urllib.parse import parse_qsl, urlencode, urlparse, urlunparse

from .models import ParsedShare, Platform

URL_RE = re.compile(r"https?://[^\s<>\"'\]\)]+", re.IGNORECASE)
SPOTIFY_URI_RE = re.compile(r"spotify:(track|album|playlist):([A-Za-z0-9]+)", re.IGNORECASE)

TRACKING_PARAMS = {
    "si",
    "igsh",
    "igshid",
    "feature",
    "pp",
    "fbclid",
    "gclid",
    "mc_cid",
    "mc_eid",
    "ref",
    "s",
    "ab_channel",
}

AUDIO_EXTENSIONS = (".flac", ".alac", ".m4a", ".wav", ".aiff", ".aif", ".mp3", ".opus", ".ogg")


def _clean_url(raw_url: str) -> str:
    url = raw_url.rstrip(".,;:!?)\"'")
    parsed = urlparse(url)
    query_pairs = [
        (k, v)
        for k, v in parse_qsl(parsed.query, keep_blank_values=False)
        if not (k.lower() in TRACKING_PARAMS or k.lower().startswith("utm_"))
    ]
    cleaned = parsed._replace(query=urlencode(query_pairs))
    return urlunparse(cleaned)


def _extract_youtube_id(parsed_url) -> str | None:
    host = parsed_url.netloc.lower()
    path_parts = [p for p in parsed_url.path.split("/") if p]
    if "youtu.be" in host and path_parts:
        return path_parts[0]
    query = dict(parse_qsl(parsed_url.query))
    if "v" in query:
        return query["v"]
    if len(path_parts) >= 2 and path_parts[0] in {"shorts", "embed", "live", "v"}:
        return path_parts[1]
    return None


def _extract_spotify_id(parsed_url) -> str | None:
    parts = [p for p in parsed_url.path.split("/") if p]
    # Handle /intl-en/track/<id> or /track/<id>
    for idx, part in enumerate(parts):
        if part in {"track", "album", "episode"} and idx + 1 < len(parts):
            return parts[idx + 1]
    return None


def _extract_instagram_id(parsed_url) -> str | None:
    parts = [p for p in parsed_url.path.split("/") if p]
    for idx, part in enumerate(parts):
        if part in {"reel", "reels", "p", "tv", "audio"} and idx + 1 < len(parts):
            return parts[idx + 1]
    return None


def _extract_apple_music_id(parsed_url) -> str | None:
    query = dict(parse_qsl(parsed_url.query))
    if "i" in query:
        return query["i"]
    parts = [p for p in parsed_url.path.split("/") if p]
    if parts and parts[-1].isdigit():
        return parts[-1]
    return None


def parse_share_input(raw_input: str) -> ParsedShare:
    """Parse any shared text, URL, or Spotify URI into a normalized ParsedShare."""
    text = (raw_input or "").strip()
    if not text:
        return ParsedShare(raw_input=raw_input, url=None, platform=Platform.UNKNOWN, cleaned_query="")

    # Check Spotify URI form: spotify:track:<id>
    spotify_uri_match = SPOTIFY_URI_RE.search(text)
    if spotify_uri_match:
        kind, item_id = spotify_uri_match.group(1).lower(), spotify_uri_match.group(2)
        canonical = f"https://open.spotify.com/{kind}/{item_id}"
        return ParsedShare(
            raw_input=raw_input,
            url=canonical,
            platform=Platform.SPOTIFY,
            external_id=item_id,
        )

    url_match = URL_RE.search(text)
    if not url_match:
        return ParsedShare(
            raw_input=raw_input,
            url=None,
            platform=Platform.TEXT_QUERY,
            cleaned_query=re.sub(r"\s+", " ", text),
        )

    url = _clean_url(url_match.group(0))
    parsed = urlparse(url)
    host = parsed.netloc.lower()
    path_lower = parsed.path.lower()

    if any(path_lower.endswith(ext) for ext in AUDIO_EXTENSIONS):
        return ParsedShare(raw_input=raw_input, url=url, platform=Platform.DIRECT_AUDIO)

    if any(d in host for d in ("youtube.com", "youtu.be", "youtube-nocookie.com")):
        return ParsedShare(
            raw_input=raw_input,
            url=url,
            platform=Platform.YOUTUBE,
            external_id=_extract_youtube_id(parsed),
        )

    if any(d in host for d in ("instagram.com", "instagr.am")):
        return ParsedShare(
            raw_input=raw_input,
            url=url,
            platform=Platform.INSTAGRAM,
            external_id=_extract_instagram_id(parsed),
        )

    if "spotify.com" in host or "spotify.link" in host or "spoti.fi" in host:
        return ParsedShare(
            raw_input=raw_input,
            url=url,
            platform=Platform.SPOTIFY,
            external_id=_extract_spotify_id(parsed),
        )

    if "music.apple.com" in host or "itunes.apple.com" in host:
        return ParsedShare(
            raw_input=raw_input,
            url=url,
            platform=Platform.APPLE_MUSIC,
            external_id=_extract_apple_music_id(parsed),
        )

    if "soundcloud.com" in host or "snd.sc" in host:
        return ParsedShare(raw_input=raw_input, url=url, platform=Platform.SOUNDCLOUD)

    if "bandcamp.com" in host:
        return ParsedShare(raw_input=raw_input, url=url, platform=Platform.BANDCAMP)

    if "tiktok.com" in host:
        return ParsedShare(raw_input=raw_input, url=url, platform=Platform.TIKTOK)

    return ParsedShare(raw_input=raw_input, url=url, platform=Platform.UNKNOWN)
