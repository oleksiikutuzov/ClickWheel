# GrooveDock

Native SwiftUI macOS 14+ Classic iPod Manager & Apple Music / local audio converter for Apple Silicon. Built for stock-firmware Click Wheel iPods (including the 4th-gen monochrome iPod) with direct binary `iTunesDB` management, `gamdl` Apple Music downloading, and `ffmpeg` / `ffprobe` audio conversion.

## Features

- **iPod Overview, Diagnostics & Repair:** Auto-detects mounted stock iPods (`iPod_Control`), reads hardware/firmware details (`SysInfo`) and storage usage, merges Click Wheel **Play Counts / Ratings** and **On-The-Go** playlists into `iTunesDB`, recovers orphaned files in `iPod_Control/Music`, prunes missing-file entries, audits/converts incompatible 24-bit or >44.1 kHz tracks in-place, and manages timestamped `iTunesDB` snapshots.
- **Music Library:** Browse, search, sort, and preview-play songs directly off the iPod; delete tracks cleanly from both `iTunesDB` and disk; or **extract music off the iPod back onto your Mac** into organized `Artist/Album/01 Title.m4a` folders.
- **Playlists:** View the Master Library and playlists, create/delete playlists, add or remove songs, and extract playlists to your Mac.
- **Add & Download (`gamdl` + Local Audio):** Paste Apple Music URLs (using your installed `gamdl` with Terminal authentication) or add local DRM-free files/folders, convert to 4G-compatible stereo **ALAC 16-bit / 44.1 kHz** (or original ALAC / AAC 256 kbps), and automatically push to your iPod. Also supports **Push Files…** to transfer already-downloaded folders directly.
- **Notes (`/Notes`):** Create, edit, and delete plain-text notes readable on 4th-gen monochrome iPod screens (with 4 KB firmware limit indicator).

## Requirements

`ffmpeg`, `ffprobe`, and `gamdl` are discovered automatically in Homebrew (`/opt/homebrew/bin`, `/usr/local/bin`), `~/.local/bin`, pipx, and `PATH`. They remain external CLI tools and are not bundled inside `GrooveDock.app`.

## Build and Test

Run `./scripts/build.sh` to build and ad-hoc sign `dist/GrooveDock.app`. Run `./scripts/test.sh` to execute the automated test suite covering FFmpeg conversion, `gamdl` progress/URL handling, binary `iTunesDB` read/write, playlists, On-The-Go/Play Counts sync, orphan repair, extraction, snapshots, and notes:

```zsh
./scripts/test.sh
./scripts/build.sh
```
