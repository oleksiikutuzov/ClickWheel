# GrooveDock

Native SwiftUI macOS 14+ Classic iPod Manager & Apple Music / local audio converter for Apple Silicon (with native macOS 26+ Liquid Glass UI). Built for stock-firmware Click Wheel iPods (including the 4th-gen monochrome iPod) with direct binary `iTunesDB` management, `gamdl` Apple Music downloading, `ffmpeg` / `ffprobe` audio conversion, and a built-in **AI Agent CLI & MCP Connector**.

## Features

- **iPod Overview, Health, Sound Check & Listening Stats:** Auto-detects mounted stock iPods (`iPod_Control`), reads hardware/firmware details (`SysInfo`), merges Click Wheel **Play Counts / Ratings** and **On-The-Go** playlists into `iTunesDB`, recovers orphaned files, prunes dead entries, audits/converts incompatible >44.1 kHz or 24-bit tracks in-place, levels **Sound Check** loudness via `ffmpeg` (`ebur128`), displays **Click Wheel Listening Stats** (Top Artists, Albums, Songs, and Genres), and manages `iTunesDB` snapshots.
- **Music Library (Songs Table, Album Art Grid & 3-Pane Column Browser):** Browse by searchable track table, **Album Cover Art Grid** (reading embedded cover art directly off the iPod via `AVFoundation`), or classic iTunes **Genre → Artist → Album** column browser. Includes a seekable Now Playing bar with prev/next queue, inline 1–5 ★ star ratings, an embedded **Lyrics Popover**, and an on-device **Metadata & Tag Editor** (Title, Artist, Album, Genre, Year, Compilation, and Audiobook bookmark/skip-shuffle flags).
- **Playlists & M3U Sync:** Create, edit, play, or extract Click Wheel playlists, import local `.m3u` / `.m3u8` playlists directly onto your iPod, and automatically sync Apple Music playlist URLs into matching iPod playlists.
- **Add & Download (Apple Music Catalog Search + `gamdl` + Local Audio):** Search albums and songs in the **Apple Music Catalog** with cover art and 30-second audio previews, or paste URLs / add local DRM-free audio folders to convert to 4G-compatible stereo **ALAC 16-bit / 44.1 kHz** (with optional Sound Check leveling) and push straight to your iPod.
- **Notes & 4G Pocket Lyrics (`/Notes`):** Create and edit plain-text notes (including subfolders) with interactive `<a href="ipod:music?song=...">` Click Wheel play links, or one-click **Generate Pocket Lyrics** to export embedded song lyrics into paginated `< 4 KB` notes readable on 4th-gen monochrome screens.
- **AI Agent Connector (CLI + MCP Server + `groovedock://` URL Scheme):** Let AI agents read your iPod listening stats, check your existing library, search Apple Music, and download/push recommended albums directly onto your iPod or into the live app queue.

## Agent Connector (MCP, CLI & Deep Links)

### 1. CLI (`./scripts/groovedock`)

```zsh
# Check connected iPod space, health & top Click Wheel listening stats (JSON)
./scripts/groovedock status

# Search what is already on the iPod
./scripts/groovedock library "Daft Punk"

# Create or update an iPod playlist from tracks already on the iPod (by search queries or --ids)
./scripts/groovedock playlist "Late Night Drive" "Daft Punk One More Time" "Boards of Canada Music Is Math"

# Search the Apple Music catalog
./scripts/groovedock search "Boards of Canada" --type album

# Download recommended music (by query or URL), convert to 16-bit/44.1kHz ALAC, Sound Check, push to iPod & add to playlist
./scripts/groovedock download "Boards of Canada - Music Has the Right to Children" --playlist "Recommended"

# Or send recommendations into the open GrooveDock.app GUI window
./scripts/groovedock enqueue "Aphex Twin - Selected Ambient Works 85-92" --playlist "Recommended"
```

### 2. Model Context Protocol (`--mcp`)

Add GrooveDock to any MCP client (`mcpServers`) to expose `ipod_status`, `ipod_library`, `create_ipod_playlist`, `search_apple_music`, `download_music`, and `enqueue_in_app`:

```json
{
  "mcpServers": {
    "groovedock": {
      "command": "/ABSOLUTE/PATH/TO/GrooveDock/dist/GrooveDock.app/Contents/MacOS/GrooveDock",
      "args": ["--mcp"]
    }
  }
}
```

### 3. URL Scheme (`groovedock://`)

- `groovedock://search?q=Air+Moon+Safari&type=album`
- `groovedock://enqueue?q=Justice+Cross&playlist=Recommendations&autostart=1`

## Requirements

`ffmpeg`, `ffprobe`, and `gamdl` are discovered automatically in Homebrew (`/opt/homebrew/bin`, `/usr/local/bin`), `~/.local/bin`, pipx, and `PATH`. They remain external CLI tools and are not bundled inside `GrooveDock.app`.

## Build and Test

```zsh
./scripts/test.sh
./scripts/build.sh
```
