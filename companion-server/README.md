# Cadence Companion Server

Self-hosted resolution, source-aggregation, and lossless audio streaming backend for the **Cadence** iOS app.

## Endpoints

All endpoints (except `/api/v1/health`) require `Authorization: Bearer <CADENCE_API_TOKEN>` when `CADENCE_API_TOKEN` is set.

- `GET /api/v1/health` — Server status, version, and detected tools (`yt_dlp`, `ffmpeg`, `ffprobe`, `fpcalc`, `mutagen`).
- `POST /api/v1/resolve` — Submit a shared URL or song query:
  ```json
  {
    "input": "https://open.spotify.com/track/...",
    "auto_download": true,
    "prefer_lossless": true,
    "mode": "smart"
  }
  ```
- `GET /api/v1/jobs` / `GET /api/v1/jobs/<id>` — Track identification, candidate scores, download progress, and provenance.
- `POST /api/v1/jobs/<id>/download` — Select a specific candidate `{ "candidate_id": "..." }` when `auto_download: false`.
- `GET /api/v1/downloads/<id>/file` — Audio download & HTTP `Range` (`206 Partial Content`) stream.
- `GET /api/v1/downloads/<id>/artwork` — Cover art image.
- `GET / POST / PATCH / DELETE /api/v1/sources` — Manage configured Free Sources.
- `GET /api/v1/library` — List completed tracks on the companion server.

## Custom JSON Free Source Protocol

Any endpoint added as **Custom Free JSON API** (`kind: "custom_json"`) receives `GET` requests with `?q=...&title=...&artist=...` (or custom `{query}`, `{title}`, `{artist}`, `{isrc}` URL template placeholders) and optional `Authorization: Bearer <api_key>`, and should return:

```json
{
  "results": [
    {
      "title": "Track Name",
      "artist": "Artist Name",
      "album": "Album Name",
      "format": "flac",
      "lossless": true,
      "sample_rate": 96000,
      "bit_depth": 24,
      "duration": 215.4,
      "url": "https://example.org/files/track.flac",
      "artwork_url": "https://example.org/files/cover.jpg"
    }
  ]
}
```

## Running Tests

```bash
python3 -m unittest discover -s tests -v
```
