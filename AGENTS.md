# AGENTS.md

Guidance for AI agents and contributors working on **GrooveDock**.

## Overview

GrooveDock is a native SwiftUI macOS 14+ Classic iPod Manager & audio downloader/converter for Apple Silicon (`dist/GrooveDock.app`). It targets stock-firmware Click Wheel iPods (up to 5.5G, including the 4th-gen monochrome `M9282`) with zero external Swift dependencies, direct binary `iTunesDB` manipulation, `gamdl` Apple Music downloading, and `ffmpeg` / `ffprobe` audio conversion.

Keep features focused and uncluttered—avoid bloated preference panes or unnecessary abstractions.

## Repository Layout

- `Package.swift` — SwiftPM executable manifest (`macOS 14+`, target `GrooveDock`).
- `Sources/GrooveDock/App.swift` — SwiftUI interface (`NavigationSplitView`, toolbar, Liquid Glass helpers, Rich Now Playing bar + Lyrics popover, Tag Editor sheet, and 5 sections: Overview + Listening Stats, Music Library [Songs / Album Grid / 3-Pane Column Browser], Playlists, Add & Download [Apple Music Search + Transfer Queue], Notes + Pocket Lyrics).
- `Sources/GrooveDock/DockModel.swift` — `@MainActor final class DockModel: ObservableObject` holding all UI state, `AVFoundation` embedded artwork/lyrics cache, `AVAudioPlayer` / `AVPlayer` seekable playback, Apple Music catalog search state, mount/unmount observers, and background task orchestration.
- `Sources/GrooveDock/IPod.swift` — Pure-`Foundation` stock iPod manager: `SysInfo` parser, binary `iTunesDB` reader/writer (`mhbd`, `mhsd`, `mhlt`, `mhit`, `mhod`, `mhlp`, `mhyp`, `mhip`, `mhla`, `mhia`), `Play Counts` & `OTGPlaylistInfo` merging, on-device metadata/rating/Sound Check/audiobook patching, playlist upsert, orphan/missing/album-link repair, 4G compatibility checks, listening stats, snapshots, track extraction, and `/Notes` + paginated Pocket Lyrics CRUD.
- `Sources/GrooveDock/Gamdl.swift` — Pure-`Foundation` wrapper around `gamdl` (`rip` execution, Rich progress parser, Apple Music/iTunes catalog search, `.m3u`/`.m3u8` playlist parser, URL validation, `apple-auth.json` check, and `.command` Terminal launcher for `gamdl auth`).
- `Sources/GrooveDock/Converter.swift` — Pure-`Foundation` `ffmpeg` / `ffprobe` discovery, stream probing, `ebur128` / `iTunNORM` / ReplayGain Sound Check loudness calculation, transcoding (`ipod` 16-bit/44.1 kHz stereo ALAC, `alac`, `aac`), and collision-safe output naming.
- `Sources/GrooveDock/AgentBridge.swift` — Pure-`Foundation` headless CLI (`status`, `library`, `playlist`, `search`, `download`, `enqueue`), JSON-RPC 2.0 MCP `stdio` server (`--mcp`), and `groovedock://` deep-link parser/builder.
- `Sources/GrooveDock/MusicAppBridge.swift` — macOS `iTunesLibrary` (`Music.app`) playlist & track reader, incremental playlist sync planner, two-way `Music.app` ↔ iPod star ratings & play-count sync (`NSAppleScript`), pinned playlists model, and `IOKit` USB charging / power telemetry.
- `Sources/GrooveDock/IntelligenceBridge.swift` — On-device Apple Intelligence (`FoundationModels` `LanguageModelSession` guarded by `#if canImport(FoundationModels)`) for taste-aware music discovery grounded against Apple Music, iPod Crate Digger playlist curation, 4G monochrome Liner Notes generation, and `AppIntents` (`AppShortcutsProvider`).
- `scripts/groovedock` — Convenience CLI wrapper forwarding to `dist/GrooveDock.app/Contents/MacOS/GrooveDock`.
- `.github/workflows/ci.yml` — Quota-safe macOS arm64 test, build, artifact, and tag-release workflow.
- `Tests/GrooveDockTests/ConverterTests.swift` — End-to-end test harness compiled directly with `swiftc`.
- `scripts/icon.swift` — In-process CoreGraphics/AppKit generator producing the Liquid Glass `AppIcon.icns` without relying on `iconutil`.
- `scripts/build.sh` — Builds release binary, generates `AppIcon.icns`, assembles `dist/GrooveDock.app`, and applies an ad-hoc signature.
- `scripts/test.sh` — Compiles and runs `ConverterTests.swift` against `Converter.swift`, `Gamdl.swift`, and `IPod.swift`.

## Build & Verification

Always run both scripts after modifying code or icon assets:

```zsh
./scripts/test.sh
./scripts/build.sh
```

- `scripts/build.sh` outputs `dist/GrooveDock.app`. Running instances of GrooveDock must be quit (`⌘Q`) and reopened to pick up a newly built bundle.
- If SwiftPM or `swiftc` complains about stale precompiled `.pcm` module paths, clean `.build/module-cache` and run `swift package clean`.

## Toolchain & UI Rules

1. **Keep Core Modules Pure `Foundation`:** `Converter.swift`, `Gamdl.swift`, `IPod.swift`, and `AgentBridge.swift` are compiled standalone by `scripts/test.sh` without `SwiftUI` or `AppKit`. Do not import UI frameworks in those files.
2. **Do Not Use Swift Macros (`@State`, `@Observable`, `#Preview`):** CommandLineTools Swift environments may lack the `SwiftUIMacros` compiler plugin (`external macro implementation type 'SwiftUIMacros.StateMacro' could not be found`). Store mutable UI state as `@Published` properties on `DockModel` (`ObservableObject`) and bind via `@StateObject` / `@ObservedObject`. Note: `@main` is a built-in Swift language attribute (not a macro plugin) and is used on `GrooveDockEntry` with a **synchronous** `@MainActor static func main()`—never call `GrooveDockApp.main()` inside an `async main()` / `MainActor.run`, as `NSApplicationMain` never returns and would starve the `@MainActor` task executor.
3. **Liquid Glass Design System (`#if compiler(>=6.2)` + `#available(macOS 26.0, *)`):**
   - Keep `Package.swift` targeting `.macOS(.v14)` and guard native Liquid Glass APIs (`Glass.regular`, `.glassEffect(...)`, `GlassEffectContainer`, `.buttonStyle(.glass)`, `.buttonStyle(.glassProminent)`) behind `#if compiler(>=6.2)` and `#available(macOS 26.0, *)` so older CI SDKs (`macos-15` / Xcode 16) compile cleanly alongside macOS 26+.
   - Apply Liquid Glass to **navigation chrome, floating status/Now Playing bars (`.safeAreaInset`), and interactive controls**—never stack glass-on-glass inside dense tables or content lists (use `.surfaceCard()` for content containers).
   - `scripts/icon.swift` writes multi-resolution `.icns` directly via `CGImageDestination` (`UTType.icns`) because `iconutil` requires `com.apple.iconservices` XPC access that fails in restricted sandboxes.

## Stock iPod & `iTunesDB` Invariants

Never modify a real mounted `/Volumes/...` iPod directly from shell commands unless explicitly requested by the user; test destructive/sync changes against temporary mock directories in `ConverterTests.swift`.

1. **Pre-6G Stock Firmware Scope:** Classic iPods through 5.5G (including 4G monochrome) read plain `iTunesDB` without encrypted `hash58`/`hash72` signatures. 6G+ Classics, Nanos (3G+), and iOS devices (`iTunesCDB` / `SysInfoExtended` `FireWireGUID` signing) are intentionally unsupported for DB writes.
2. **Never Pass `.skipsHiddenFiles` on iPod Volumes:** Mac-formatted (HFS+) iPods set BSD `UF_HIDDEN` on `iPod_Control`, `iPod_Control/Music`, and `F00..F49`. Passing `.skipsHiddenFiles` to `FileManager` skips the entire music library (`Zero KB`). Filter dot-files explicitly with `!url.lastPathComponent.hasPrefix(".")`.
3. **Unaligned Little-Endian Reads & Unknown-Byte Preservation:** UTF-16LE `mhod` strings have 2-byte-aligned lengths, so subsequent chunks are not guaranteed to be 4- or 8-byte aligned. Always use byte-wise helpers (`readUInt16LE`, `readUInt32LE`, `readUInt64LE`) and preserve full raw headers/unknown `mhsd` sections (`type=3` podcasts, `type=5` smart playlists, etc.) when rewriting `iTunesDB`.
4. **Maintain `mhla` (`mhsd type=4`) & `mhit` `album_id` Links:** Finder / `AMPDevicesAgent` on modern macOS creates an `mhsd type=4` Album List (`mhla` containing `mhia` items) and asserts `dbTrackInfo.albumInfoID != 0` (`mhit` offset `288` / `0x120`) when merging `Play Counts` on USB mount. Whenever `iTunesDB` is written, `synchronizeAlbumList` must keep every track's `album_id` linked to a valid `mhia` entry.
5. **4th-Gen Hardware Limits:**
   - Audio pushed to iPod must fit Click Wheel decoder limits: stereo, `<= 48 kHz`, `<= 16-bit` for lossless ALAC (`.m4a`), AAC, MP3, or PCM WAV. Transcode hi-res (`> 48 kHz` or `> 16-bit`) orunsupported containers (`FLAC`, `OGG`, `OPUS`) to 16-bit / 44.1 kHz stereo ALAC (`ConversionPreset.ipodAlac`).
   - `/Notes/*.txt` files are truncated by 4G firmware at `4,096` UTF-8 bytes.

## External CLI Wrappers (`gamdl` & `ffmpeg`)

- Resolve `ffmpeg`, `ffprobe`, and `gamdl` dynamically across `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin`, pipx venvs, and `PATH`; never bundle external binaries or credentials inside `GrooveDock.app`.
- When spawning `gamdl` over pipes, set `standardInput = FileHandle.nullDevice` so interactive prompts fail immediately instead of hanging, while passing `FORCE_COLOR=1`, `TERM=xterm-256color`, `COLUMNS=240`, and `PYTHONUNBUFFERED=1` so Rich emits live download progress percentages.
- Interactive `gamdl auth` requires a real TTY and must be launched in Terminal via an executable `.command` helper script.
