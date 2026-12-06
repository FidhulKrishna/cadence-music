# Cadence — Audiophile Local Music Player for iPhone 15

**Cadence** is an Apple-native local lossless music player (`FLAC`, `ALAC`, `WAV`, `AIFF`, `M4A`, `MP3`) built in SwiftUI for iPhone 15 with a Liquid Glass aesthetic, CoreHaptics tactile feedback, Dynamic Island Live Activities, a universal iOS Share Extension, and **100% standalone on-device mode** (plus an optional Python Companion Server if you want `yt-dlp` video-to-audio extraction).

---

## Standalone iPhone 15 Experience (No Server Required)

Out of the box, **Cadence runs completely on your iPhone 15**:

1. **Import Audio Directly from Telegram, Files, AirDrop, or Safari:**
   - Tap **Share -> Cadence** (or **Open in Cadence**) on any `.flac`, `.alac`, `.wav`, `.m4a`, or `.mp3` file in **Telegram**, **Files**, or **Safari**.
   - Cadence automatically reads embedded artwork, extracts dominant colors for the dynamic background, and inspects exact bit depth & sample rate (`24-bit / 96 kHz FLAC`).
2. **Identify Any Shared Song Link On-Device:**
   - Share a link from **Instagram**, **YouTube**, **Spotify**, or **Apple Music** via **Share -> Cadence** (or use built-in **ShazamKit** song recognition).
   - Cadence extracts the exact song & artist name on-device, lets you **Copy Song Name** in 1 tap (if you download tracks separately via Telegram/etc.), and searches your enabled HTTP **Free Sources** (**Internet Archive**, **Jamendo**, **Navidrome / OpenSubsonic**, or any **Custom Free JSON API**).

---

## Project Structure

- `ios/` — Native iOS 17+/18+ SwiftUI project configured with **XcodeGen** (`ios/project.yml`):
  - `Cadence/` — Main app (Liquid Glass Dock, Bottom-Glow Radial Dial Now Playing, Carousel + Bento Library, CoreHaptics, ShazamKit listener, Audio-Reactive Mesh Backdrop, `OnDeviceResolver`).
  - `CadenceShareExtension/` — iOS Share Sheet receiver supporting both **audio file imports** (Telegram/Files/AirDrop) and **URL/text sharing** (Instagram, YouTube, Spotify, Apple Music, Safari).
  - `CadenceWidgetExtension/` — Dynamic Island & Lock Screen Live Activity with interactive `AppIntents` playback controls.
  - `Shared/` — App Group bridge (`group.com.cadence.music`), `ActivityAttributes`, local source store, and Darwin notification playback intents.
- `companion-server/` — **Optional** Python Companion Backend (zero hard dependencies for core API + SQLite, optional `yt-dlp`, `ffmpeg`, `ffprobe`, `fpcalc`, `mutagen`) if you also want self-hosted `yt-dlp` video audio extraction or local folder mirroring.
- `.github/workflows/build-ipa.yml` — Cloud macOS build that generates an unsigned `Cadence-unsigned.ipa` ready to sideload on iPhone 15.

---

## Build & Install on iPhone 15 (from Linux via GitHub Actions)

1. Push `/home/eryx/Projects/Cadence` to a GitHub repository.
2. Open the **Actions** tab -> **Build Unsigned iOS IPA** (runs automatically on push or via **Run workflow**).
3. Download the `Cadence-unsigned-ipa` artifact (`Cadence-unsigned.ipa`) onto your iPhone 15.
4. Open **SideStore** or **AltStore** (or **Sideloadly**) and install `Cadence-unsigned.ipa` — AltStore/SideStore automatically signs the main app, Share Extension, and Dynamic Island Widget Extension with your Apple ID and preserves App Group sharing.

---

## Optional Companion Server (Only Needed for Self-Hosted `yt-dlp`)

If you later want to connect an optional companion backend:
```bash
cd companion-server
export CADENCE_API_TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')"
python3 scripts/run.py
```
Then toggle **Settings -> Optional Companion Server** in Cadence and enter your server URL and token.
