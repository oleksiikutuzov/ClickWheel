# ClickWheel

*(formerly GrooveDock)*

A native macOS app for managing **Classic Click Wheel iPods** on Intel and Apple Silicon (macOS 11 Big Sur or later, with native macOS 26+ Liquid Glass UI)—built with stock-firmware iPods today and room to grow for custom firmwares and Sprout Pi. Sync your iPod with `Music.app` like an offline playlist, manage songs, playlists, ratings, and notes, convert local or Apple Music tracks into iPod-friendly audio, and optionally connect AI agents over CLI or MCP.

> [!NOTE]
> **Heads up — ClickWheel is vibecoded.** It was built conversationally with AI agents rather than hand-crafted over years. It works well in daily use and includes safety checks (atomic database writes and automatic backups), **but you should still keep your own backup / snapshot of your iPod's music database** before making big changes. ClickWheel saves an initial backup automatically (`iTunesDB.clickwheel.bak`, and recognizes legacy `iTunesDB.groovedock.bak`) and lets you create/restore named snapshots right from **Overview**.

## What ClickWheel Does & Which iPods Work

Think of ClickWheel as a modern, lightweight replacement for classic iTunes on your Mac—tailored for older stock-firmware iPods that Finder/Music no longer love working with.

**Supported (stock firmware):**
- Classic Click Wheel iPods **up to 5.5G** — for example, **4th-gen monochrome**, **4th-gen Photo/Color**, **5G / 5.5G Video**, and earlier plain-`iTunesDB` models.

**Not supported for database writes:**
- **iPod Classic 6G / 6.5G / 7G**
- **iPod nano 3G and newer**
- **iPod touch / iPhone / iPad**
- (Newer devices require signed `iTunesCDB` / `hash58` / `hash72` databases that stock ClickWheel intentionally does not modify.)

### Highlights

- **Overview, Health & Listening Stats:** Auto-detects plugged-in iPods, shows hardware/firmware info and storage, merges Click Wheel play counts & On-The-Go playlists, spots orphaned or broken files, checks audio compatibility (converting >44.1 kHz or 24-bit tracks for 4G/5G hardware), levels volume with **Sound Check**, shows Top Artists/Albums/Songs/Genres, and manages `iTunesDB` snapshots.
- **Music Library:** Browse by searchable **Songs table**, **Album Art Grid** (reads artwork straight from the iPod), or classic **Genre → Artist → Album** column browser. Includes a seekable Now Playing bar, embedded lyrics popover, inline 1–5 ★ ratings, and an on-device tag editor.
- **Playlists & `Music.app` Sync:** Create, edit, play, or extract iPod playlists, mirror `Music.app` playlists (local files copied directly, cloud tracks fetched via `gamdl` if installed), pin playlists for automatic sync on plug-in, and sync ratings/play counts two-way.
- **Add & Download:** Search the Apple Music catalog with artwork and 30-second previews, drop in local DRM-free folders to convert to 16-bit / 44.1 kHz stereo ALAC, or try the optional on-device **AI DJ** (uses Apple `FoundationModels` locally—no cloud API keys).
- **Notes & Pocket Lyrics (`/Notes`):** Edit plain-text iPod notes (including Click Wheel play links), split embedded lyrics into `< 4 KB` pages for the 4G screen, or generate short `< 4 KB` album liner notes on-device.

## How Sync Works

The easiest mental model is **Apple Music offline downloads on an iPhone**:

```text
   Click Wheel iPod  ◄────►  ClickWheel  ◄────►  Apple Music / Music.app
   (offline player)           (bridge)             (source of truth)
```

1. **Additive play & skip counts:** Plays and skips you rack up on the road with the Click Wheel are **added** on top of your `Music.app` counts instead of overwriting them (using a small local baseline ledger so counts aren't double-counted).
2. **Two-way star ratings & Favorites:** Rate a song on your iPod or in ClickWheel and it updates `Music.app` (5 ★ maps cleanly to Favorites); changes in `Music.app` flow back to the iPod.
3. **Most recent "Last Played" wins:** Whichever device played the track more recently sets the timestamp.
4. **Playlist sync:** Pull `Music.app` playlists onto your iPod (and pin your favorites to stay up to date whenever you plug in). On-The-Go playlists made on the Click Wheel are merged into `iTunesDB` and can mirror back to `Music.app`.
5. **Local DRM-free caching:** Downloaded or converted tracks are saved as regular audio files in `~/Music/ClickWheel` (or `~/Music/GrooveDock` if upgrading from GrooveDock) on your Mac first, then copied onto the iPod as iPod-compatible audio (16-bit / 44.1 kHz stereo ALAC by default), so your library isn't trapped on a single spinning drive.

## Where Everything Is Stored

Nothing is stored inside `ClickWheel.app` itself, so **you can safely move `ClickWheel.app` into `/Applications` (or replace it with a newer build)** without losing your queue, sync history, downloads, or preferences. Upgrading from GrooveDock automatically migrates your sync ledger, queue, and settings while preserving `~/Music/GrooveDock` so existing `Music.app` links stay intact.

| Location | Lives on | What it stores |
| --- | --- | --- |
| `/Volumes/<iPod>/iPod_Control/iTunes/iTunesDB` | iPod | Your iPod's master music, playlist, play count, and rating database |
| `/Volumes/<iPod>/iPod_Control/iTunes/iTunesDB.clickwheel.bak` | iPod | Initial automatic backup created before ClickWheel's first write (legacy `.groovedock.bak` also recognized) |
| `/Volumes/<iPod>/iPod_Control/iTunes/Backups/*.bak` | iPod | Manual and automatic safety snapshots (pre-repair, pre-restore, etc.) |
| `/Volumes/<iPod>/Notes/` | iPod | Plain-text notes, Pocket Lyrics, and liner notes (`< 4 KB` per file) |
| `~/Library/Application Support/ClickWheel/music-sync-ledger.json` | Mac | Baseline play/skip/rating history for lossless two-way `Music.app` sync (auto-migrated from `GrooveDock/`) |
| `~/Library/Application Support/ClickWheel/transfer-queue.json` | Mac | Persistent download/transfer queue (survives restarts & works when app is closed) |
| `~/Music/ClickWheel/` | Mac | Local DRM-free downloaded and converted audio archive (keeps `~/Music/GrooveDock/` if it already exists) |
| `UserDefaults` (`local.clickwheel.app`) | Mac | App preferences (preset, output path, Sound Check, auto-sync toggles, pinned playlists; migrated from `local.groovedock.app`) |
| `~/.gamdl/apple-auth.json` *(optional)* | Mac | Your Apple Music auth file for `gamdl`, if you set up Apple Music downloads |

## Installing & Moving to `/Applications`

1. Build `dist/ClickWheel.app` (see [Build and Test](#build-and-test)) or download a release build.
2. Quit ClickWheel if it's running (`⌘Q`), then drag or copy `dist/ClickWheel.app` into `/Applications`.
3. Open **ClickWheel** from `/Applications`. On first run, macOS may ask for:
   - **Removable Volumes** — to read/write your connected iPod.
   - **Media & Apple Music** — to read your `Music.app` playlists and library.
   - **Automation (`Music.app`)** — to sync star ratings, Favorites, and play counts back to `Music.app`.

### First Launch (Gatekeeper)

ClickWheel is ad-hoc signed (not notarized with a paid Apple Developer certificate), so macOS will block the first launch of a downloaded `.zip`. Bypass it once:

- **GUI:** Open the app once, then go to **System Settings → Privacy & Security → Open Anyway**.
- **Terminal:** Run `xattr -cr /Applications/ClickWheel.app`.

Because ad-hoc builds have no Developer Team ID, updating to a newer release may ask once to re-allow the macOS privacy permissions above.

### Automatic Updates

ClickWheel checks GitHub Releases (`latest.json`) quietly on launch and via **ClickWheel → Check for Updates…** in the menu bar. When installed in `/Applications`, clicking **Update & Restart** downloads, verifies (SHA-256 + Ed25519 when configured), replaces `ClickWheel.app`, clears quarantine, and relaunches automatically. If running from a read-only folder (like `~/Downloads`), it opens the GitHub Release page instead.

### Optional External Tools (`ffmpeg` & `gamdl`)

ClickWheel works for browsing, playlists, notes, ratings, and local MP3/AAC/ALAC files out of the box. For **audio conversion, Sound Check loudness leveling, and Apple Music downloads**, install these optional CLI tools:

```zsh
# Audio conversion & Sound Check loudness leveling
brew install ffmpeg

# Optional: Apple Music downloading (requires your own Apple Music account & one-time auth)
brew install pipx
pipx install gamdl
```

ClickWheel finds `ffmpeg`, `ffprobe`, and `gamdl` automatically across Homebrew (`/opt/homebrew/bin`, `/usr/local/bin`), `~/.local/bin`, pipx venvs, and `PATH`. These command-line tools are installed separately.

For a custom gamdl installation, open **Add & Download → Gamdl → Choose Virtual Environment…** and select the folder containing `bin/gamdl`. The app and CLI share this setting. Set `CLICKWHEEL_GAMDL_VENV` to override it for one process. If the selected executable is unavailable, ClickWheel falls back to automatic discovery.

## Agent Connector (CLI, MCP & URL Scheme)

Let AI tools inspect your listening stats, check what's on your iPod, sync with `Music.app`, search Apple Music, or queue downloads.

### 1. CLI

Run via `./scripts/clickwheel` (from this repo) or directly via `/Applications/ClickWheel.app/Contents/MacOS/ClickWheel`:

```zsh
./scripts/clickwheel status
./scripts/clickwheel library "Daft Punk"
./scripts/clickwheel playlist "Late Night Drive" "Daft Punk One More Time"
./scripts/clickwheel search "Boards of Canada" --type album
./scripts/clickwheel download "Boards of Canada - Music Has the Right to Children" --playlist "Recommended"
./scripts/clickwheel queue "Aphex Twin - Selected Ambient Works 85-92" --playlist "Recommended"
./scripts/clickwheel queue --list
./scripts/clickwheel sync-music
```

### 2. Model Context Protocol (`--mcp`)

Exposes `ipod_status`, `ipod_library`, `create_ipod_playlist`, `search_apple_music`, `download_music`, `enqueue_in_app`, and `sync_music_library`.

If you moved ClickWheel to `/Applications`, use:

```json
{
  "mcpServers": {
    "clickwheel": {
      "command": "/Applications/ClickWheel.app/Contents/MacOS/ClickWheel",
      "args": ["--mcp"]
    }
  }
}
```

If running from your build checkout instead, point `"command"` at `/ABSOLUTE/PATH/TO/REPO/dist/ClickWheel.app/Contents/MacOS/ClickWheel`.

### 3. URL Scheme (`clickwheel://`)

- `clickwheel://search?q=Air+Moon+Safari&type=album`
- `clickwheel://enqueue?q=Justice+Cross&playlist=Recommendations&autostart=1`
- *(Legacy `groovedock://` links remain supported for backwards compatibility.)*

## Build and Test

Use full Xcode with Swift 6 or later to build the universal app. The Intel build for Big Sur needs the Intel Swift compatibility libraries. Select Xcode as your developer directory or set `DEVELOPER_DIR` when running the build script.

```zsh
./scripts/test.sh
./scripts/build.sh
```

`./scripts/build.sh` outputs `dist/ClickWheel.app` with an ad-hoc signature. Quit (`⌘Q`) and reopen any running copy of ClickWheel to pick up a new build.
