"""Pure-Python & ffprobe-assisted audio header inspection (FLAC, WAV, M4A, MP3)."""

from __future__ import annotations

import json
import shutil
import struct
import subprocess
from pathlib import Path

from .models import AudioInspection

LOSSLESS_EXTENSIONS = {"flac", "alac", "wav", "aiff", "aif"}


def inspect_flac_header(path: Path) -> AudioInspection | None:
    """Parse native FLAC fLaC + STREAMINFO header without external dependencies."""
    try:
        with path.open("rb") as f:
            header = f.read(42)
        if len(header) < 42 or header[:4] != b"fLaC":
            return None
        block_header = header[4]
        block_type = block_header & 0x7F
        if block_type != 0:  # STREAMINFO must be first metadata block
            return AudioInspection(format_ext="flac", is_lossless=True, size_bytes=path.stat().st_size)

        streaminfo = header[8:42]
        # Bytes 10..17 of STREAMINFO contain:
        # 20 bits sample_rate | 3 bits (channels-1) | 5 bits (bps-1) | 36 bits total_samples = 64 bits
        packed = struct.unpack(">Q", streaminfo[10:18])[0]
        sample_rate = (packed >> 44) & 0xFFFFF
        channels = ((packed >> 41) & 0x7) + 1
        bit_depth = ((packed >> 36) & 0x1F) + 1
        total_samples = packed & 0xFFFFFFFFF
        duration_sec = (total_samples / sample_rate) if (sample_rate > 0 and total_samples > 0) else None

        return AudioInspection(
            format_ext="flac",
            is_lossless=True,
            sample_rate_hz=sample_rate or None,
            bit_depth=bit_depth or None,
            channels=channels or None,
            duration_sec=duration_sec,
            size_bytes=path.stat().st_size,
        )
    except OSError:
        return None


def inspect_wav_header(path: Path) -> AudioInspection | None:
    """Parse standard PCM RIFF/WAVE fmt chunk in pure Python."""
    try:
        with path.open("rb") as f:
            data = f.read(44)
        if len(data) < 44 or data[:4] != b"RIFF" or data[8:12] != b"WAVE":
            return None
        channels = struct.unpack("<H", data[22:24])[0]
        sample_rate = struct.unpack("<I", data[24:28])[0]
        byte_rate = struct.unpack("<I", data[28:32])[0]
        bit_depth = struct.unpack("<H", data[34:36])[0]
        size_bytes = path.stat().st_size
        duration_sec = ((size_bytes - 44) / byte_rate) if byte_rate > 0 and size_bytes > 44 else None
        return AudioInspection(
            format_ext="wav",
            is_lossless=True,
            sample_rate_hz=sample_rate or None,
            bit_depth=bit_depth or None,
            channels=channels or None,
            duration_sec=duration_sec,
            size_bytes=size_bytes,
        )
    except OSError:
        return None


def inspect_audio_file(path: Path) -> AudioInspection:
    """Inspect audio format, lossless status, sample rate, bit depth, and duration."""
    ext = path.suffix.lstrip(".").lower() or "audio"
    size_bytes = path.stat().st_size if path.exists() else None

    if ext == "flac":
        flac_info = inspect_flac_header(path)
        if flac_info:
            return flac_info

    if ext == "wav":
        wav_info = inspect_wav_header(path)
        if wav_info:
            return wav_info

    if shutil.which("ffprobe") and path.exists():
        try:
            proc = subprocess.run(
                [
                    "ffprobe",
                    "-v",
                    "quiet",
                    "-print_format",
                    "json",
                    "-show_streams",
                    "-show_format",
                    str(path),
                ],
                capture_output=True,
                text=True,
                timeout=10,
                check=False,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                payload = json.loads(proc.stdout)
                streams = payload.get("streams") or []
                audio_stream = next((s for s in streams if s.get("codec_type") == "audio"), None)
                fmt = payload.get("format") or {}
                if audio_stream:
                    codec = str(audio_stream.get("codec_name", "")).lower()
                    sample_rate = int(audio_stream["sample_rate"]) if audio_stream.get("sample_rate") else None
                    bit_depth = audio_stream.get("bits_per_raw_sample") or audio_stream.get("bits_per_sample")
                    bit_depth_int = int(bit_depth) if bit_depth and int(bit_depth) > 0 else None
                    channels = int(audio_stream["channels"]) if audio_stream.get("channels") else None
                    duration = float(fmt["duration"]) if fmt.get("duration") else None
                    is_lossless = codec in {"flac", "alac", "pcm_s16le", "pcm_s24le", "pcm_s32le", "wavpack"} or ext in LOSSLESS_EXTENSIONS
                    return AudioInspection(
                        format_ext=ext,
                        is_lossless=is_lossless,
                        sample_rate_hz=sample_rate,
                        bit_depth=bit_depth_int,
                        channels=channels,
                        duration_sec=duration,
                        size_bytes=size_bytes,
                    )
        except Exception:
            pass

    return AudioInspection(
        format_ext=ext,
        is_lossless=ext in LOSSLESS_EXTENSIONS,
        size_bytes=size_bytes,
    )


def verify_audio_magic(path: Path, expected_ext: str) -> bool:
    """Ensure downloaded bytes are real audio (and not an HTML error page)."""
    if not path.exists() or path.stat().st_size < 64:
        return False
    try:
        with path.open("rb") as f:
            head = f.read(64)
    except OSError:
        return False

    stripped = head.lstrip().lower()
    if stripped.startswith(b"<!doctype") or stripped.startswith(b"<html") or stripped.startswith(b"{"):
        return False

    ext = expected_ext.lower().lstrip(".")
    if ext == "flac":
        return head[:4] == b"fLaC"
    if ext == "wav":
        return head[:4] == b"RIFF" and head[8:12] == b"WAVE"
    return True
