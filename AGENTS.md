# AGENTS.md

Guidance for AI agents and contributors working on **ClickWheel** *(formerly GrooveDock)*.

## Overview

ClickWheel is a **vibecoded** (built conversationally with AI agents) native SwiftUI macOS 11+ Classic iPod Manager & audio downloader/converter for Intel and Apple Silicon (`dist/ClickWheel.app`). It targets stock-firmware Click Wheel iPods (up to 5.5G, including the 4th-gen monochrome `M9282`) with zero external Swift dependencies, direct binary `iTunesDB` manipulation, `gamdl` Apple Music downloading, and `ffmpeg` / `ffprobe` audio conversion—designed with future support in mind for custom firmwares and Sprout Pi.

Design principles:
- Keep features focused and uncluttered—no bloated preference panes, no extra menu bar icon clutter, consistent card widths in Overview, and breathable button spacing.
- Keep the Transfer Queue persistent across app restarts and accessible from the CLI/MCP.
- Store high-quality local DRM-free audio copies on the Mac (`~/Music/ClickWheel/`, or `~/Music/GrooveDock/` if upgrading from GrooveDock) so newer DAC hardware (such as Sprout Pi / `CS43131`) benefits from lossless/hi-res archives while stock 4G/5G iPods receive 16-bit / 44.1 kHz stereo ALAC.

## Repository Layout

- `Package.swift` — SwiftPM executable manifest (`macOS 11+`, target `ClickWheel`).
- `Sources/ClickWheel/App.swift` — SwiftUI interface (`NavigationSplitView`, toolbar, Liquid Glass helpers, Rich Now Playing bar + Lyrics popover, Tag Editor & Crate Digger sheets, top determinate progress banner, and 5 sections: Overview + Listening Stats, Music Library [Songs / Album Grid / 3-Pane Column Browser], Playlists [iPod + `Music.app`], Add & Download [Apple Music Search + On-Device AI DJ + Transfer Queue], Notes + Pocket Lyrics).
- `Sources/ClickWheel/DockModel.swift` — `@MainActor final class DockModel: ObservableObject` holding UI state, legacy `UserDefaults` migration (`local.groovedock.app` → `local.clickwheel.app`), `AVFoundation` embedded artwork/lyrics cache, `AVAudioPlayer` / `AVPlayer` seekable playback, Apple Music catalog search state, mount/unmount observers, `SyncCancelToken`, and background task orchestration.
- `Sources/ClickWheel/IPod.swift` — Pure-`Foundation` stock iPod manager: `SysInfo` parser, binary `iTunesDB` reader/writer (`mhbd`, `mhsd`, `mhlt`, `mhit`, `mhod`, `mhlp`, `mhyp`, `mhip`, `mhla`, `mhia`), `Play Counts` & `OTGPlaylistInfo` merging, on-device metadata/rating/Sound Check/audiobook patching, playlist upsert, orphan/missing/album-link repair, 4G compatibility checks, listening stats, snapshots (`iTunesDB.clickwheel.bak` + legacy `iTunesDB.groovedock.bak`), track extraction, and `/Notes` + paginated Pocket Lyrics CRUD.
- `Sources/ClickWheel/Gamdl.swift` — Pure-`Foundation` wrapper around `gamdl` (`rip` execution, Rich progress parser, Apple Music/iTunes catalog search, `.m3u`/`.m3u8` playlist parser, URL validation, `apple-auth.json` check, and `.command` Terminal launcher for `gamdl auth`).
- `Sources/ClickWheel/Converter.swift` — Pure-`Foundation` `ffmpeg` / `ffprobe` discovery, stream probing, `ebur128` / `iTunNORM` / ReplayGain Sound Check loudness calculation, transcoding (`ipod` 16-bit/44.1 kHz stereo ALAC, `alac`, `aac`), and collision-safe output naming.
- `Sources/ClickWheel/AgentBridge.swift` — Pure-`Foundation` headless CLI (`status`, `library`, `playlist`, `search`, `download`, `queue`, `sync-music`), JSON-RPC 2.0 MCP `stdio` server (`--mcp`, exposing `ipod_status`, `ipod_library`, `create_ipod_playlist`, `search_apple_music`, `download_music`, `enqueue_in_app`, `sync_music_library`), and `clickwheel://` (plus legacy `groovedock://`) deep-link parser/builder.
- `Sources/ClickWheel/MusicAppBridge.swift` — `ClickWheelStorage` legacy migration helper, macOS `iTunesLibrary` (`Music.app`) reader, lossless two-way bridge (`music-sync-ledger.json`), `LocalArchiveIndex` (NFC-normalized matching against the local archive), `ensurePermanentMacAudioFile`, incremental playlist sync planner, `MusicBridgeProgress` reporting, cooperative cancellation, `NSAppleScript` batch import/mutation/playlist mirroring, pinned playlists model, and `IOKit` USB charging/power telemetry.
- `Sources/ClickWheel/IntelligenceBridge.swift` — On-device Apple Intelligence (`FoundationModels` `LanguageModelSession`, guarded by `#if canImport(FoundationModels)`) for taste-aware music discovery grounded against Apple Music, iPod Crate Digger playlist curation, 4G monochrome Liner Notes generation, and `AppIntents` (`AppShortcutsProvider`).
- `Sources/ClickWheel/Updater.swift` — Pure-`Foundation` + `CryptoKit` GitHub Releases OTA updater (`latest.json` fetch, numeric version/build comparison, host allowlist, streaming SHA-256 & optional Ed25519 signature verification, `ditto` extraction + bundle ID check, `AppTranslocation` guard, and detached swap/relaunch script).
- `scripts/clickwheel` — Convenience CLI wrapper forwarding to `dist/ClickWheel.app/Contents/MacOS/ClickWheel`.
- `scripts/sign_update.swift` — Ed25519 `--keygen` and `--manifest` generator creating `latest.json` for CI releases (uses optional `UPDATE_SIGNING_KEY` secret and pairs with `Updater.publicKeyBase64`).
- `scripts/icon.swift` — In-process CoreGraphics/AppKit generator producing the Liquid Glass `AppIcon.icns` without relying on `iconutil`.
- `scripts/build.sh` — Builds release binary, generates `AppIcon.icns`, assembles `dist/ClickWheel.app` (with `NSAppleMusicUsageDescription` and `NSAppleEventsUsageDescription`), and applies an ad-hoc signature.
- `scripts/test.sh` — Compiles and runs `ConverterTests.swift` standalone with `swiftc` against `Converter.swift`, `Gamdl.swift`, `IPod.swift`, `AgentBridge.swift`, `MusicAppBridge.swift`, `IntelligenceBridge.swift`, and `Updater.swift`.
- `Tests/ClickWheelTests/ConverterTests.swift` — End-to-end test harness (uses custom lightweight `XCTAssertTrue`/`XCTAssertEqual` helpers—no `XCTAssertNotNil`).
- `.github/workflows/ci.yml` — Quota-safe macOS arm64 test, build, artifact, and tag-release workflow.

## Build & Verification

Always run both scripts after modifying code or icon assets:

```zsh
./scripts/test.sh
./scripts/build.sh
```

- `scripts/build.sh` outputs `dist/ClickWheel.app`. Quit (`⌘Q`) any running instance and reopen it to pick up a new build.
- If SwiftPM or `swiftc` complains about stale precompiled `.pcm` module paths, clean `.build/module-cache` and run `swift package clean`.

## Storage Paths, Legacy Migration, `/Applications` & TCC

| Location | Contents |
| --- | --- |
| `/Volumes/<iPod>/iPod_Control/iTunes/iTunesDB` | Main iPod track & playlist database |
| `/Volumes/<iPod>/iPod_Control/iTunes/iTunesDB.clickwheel.bak` | Initial automatic backup (legacy `iTunesDB.groovedock.bak` also recognized) |
| `/Volumes/<iPod>/iPod_Control/iTunes/Backups/*.bak` | Manual/timestamped `iTunesDB` snapshots |
| `/Volumes/<iPod>/iPod_Control/iTunes/Play Counts`, `OTGPlaylistInfo` | Pending Click Wheel plays/skips/ratings & On-The-Go playlists |
| `/Volumes/<iPod>/iPod_Control/Music/F00..F49/` | Audio files stored on the iPod |
| `/Volumes/<iPod>/Notes/*.txt` | Plain-text notes & Pocket Lyrics (4 KB 4G firmware limit) |
| `~/Library/Application Support/ClickWheel/music-sync-ledger.json` | Per-device `Music.app` sync baseline (`sn:<SERIAL>`, auto-migrated from `GrooveDock/`) |
| `~/Library/Application Support/ClickWheel/transfer-queue.json` | Persistent download/transfer queue (shared with CLI/MCP, auto-migrated) |
| `~/Library/Preferences/local.clickwheel.app.plist` | `UserDefaults` (auto-migrated once from `local.groovedock.app`) |
| `~/Music/ClickWheel/` | Default local DRM-free audio archive (`~/Music/GrooveDock/` preserved if it already exists) |
| `~/.gamdl/apple-auth.json` | External `gamdl` auth cookies (never bundled) |
| `~/Music/Music/Music Library.musiclibrary` | Apple's `Music.app` library database |

- **Moving to `/Applications` is safe:** All app state lives outside the `.app` bundle. Update MCP client paths to `/Applications/ClickWheel.app/Contents/MacOS/ClickWheel` if moved (`scripts/clickwheel` still targets `dist/ClickWheel.app`).
- **Ad-hoc signing & TCC:** `scripts/build.sh` ad-hoc signs the bundle (`TeamIdentifier=not set`), so each rebuild changes the CDHash and can re-trigger macOS prompts for **Media & Apple Music**, **Automation → Music**, and **Removable Volumes**. Keep `NSAppleMusicUsageDescription` and `NSAppleEventsUsageDescription` in `scripts/build.sh`'s generated `Info.plist`.

## Stock iPod & `iTunesDB` Invariants

Never modify a real mounted `/Volumes/...` iPod directly from shell commands unless explicitly requested by the user; test destructive/sync changes against temporary mock directories in `ConverterTests.swift`.

1. **Pre-6G Stock Firmware Scope:** Classic iPods through 5.5G (including 4G monochrome) read plain `iTunesDB` without encrypted `hash58`/`hash72` signatures. 6G+ Classics, Nanos (3G+), and iOS devices (`iTunesCDB` / `SysInfoExtended` `FireWireGUID` signing) are intentionally unsupported for DB writes.
2. **Never Pass `.skipsHiddenFiles` on iPod Volumes:** Mac-formatted (HFS+) iPods set BSD `UF_HIDDEN` on `iPod_Control`, `iPod_Control/Music`, and `F00..F49`. Passing `.skipsHiddenFiles` to `FileManager` skips the entire music library (`Zero KB`). Filter dot-files explicitly with `!url.lastPathComponent.hasPrefix(".")`.
3. **Unaligned Little-Endian Reads & Unknown-Byte Preservation:** UTF-16LE `mhod` strings have 2-byte-aligned lengths, so subsequent chunks are not guaranteed to be 4- or 8-byte aligned. Always use byte-wise helpers (`readUInt16LE`, `readUInt32LE`, `readUInt64LE`) and preserve full raw headers/unknown `mhsd` sections (`type=3` podcasts, `type=5` smart playlists, etc.) when rewriting `iTunesDB`.
4. **Maintain `mhla` (`mhsd type=4`) & `mhit` `album_id` Links:** Finder / `AMPDevicesAgent` on modern macOS creates an `mhsd type=4` Album List (`mhla` containing `mhia` items) and asserts `dbTrackInfo.albumInfoID != 0` (`mhit` offset `288` / `0x120`) when merging `Play Counts` on USB mount. Whenever `iTunesDB` is written, `synchronizeAlbumList` must keep every track's `album_id` linked to a valid `mhia` entry.
5. **4th-Gen Hardware Limits:**
   - Audio pushed to iPod must fit Click Wheel decoder limits: stereo, `<= 48 kHz`, `<= 16-bit` for lossless ALAC (`.m4a`), AAC, MP3, or PCM WAV. Transcode hi-res (`> 48 kHz` or `> 16-bit`) or unsupported containers (`FLAC`, `OGG`, `OPUS`) to 16-bit / 44.1 kHz stereo ALAC (`ConversionPreset.ipodAlac`).
   - `/Notes/*.txt` files are truncated by 4G firmware at `4,096` UTF-8 bytes.

## Apple Music (`Music.app`) Lossless Bridge Invariants

1. **"iPhone Offline Download" Model:**
   - Track on iPod, missing from `Music.app` → stage a lossless copy in the local archive (`ClickWheelStorage.defaultMusicArchiveRoot()`) and import into `Music.app` with its plays, skips, `Last Played`, rating, and 5★ `favorited` state.
   - Previously synced track deleted from `Music.app` → remove its offline copy from the iPod. **Always keep the empty-library safety guard** so signing out of `Music.app` never wipes an iPod.
   - Track deleted from iPod inside ClickWheel → keep the track in `Music.app` and purge its ledger baseline.
2. **Additive Click Wheel Plays & Skips:** Track per-device baselines in `music-sync-ledger.json` (`sn:<SERIAL>`). Add Click Wheel deltas onto `Music.app` totals instead of overwriting with `max`; keep the newer `Last Played` timestamp; sync 1–5★ ratings two-way; 5★ marks `favorited = true` in `Music.app`.
3. **Unicode (NFC), Archive Reuse & DRM Hygiene:** Always normalize dedup and local-archive keys with `.precomposedStringWithCanonicalMapping` (NFC) so macOS NFD filenames (e.g., Ukrainian/Cyrillic `й`, `ї`) match `ITLibrary` and `iTunesDB`. Skip `.m4p`/`.movpkg` DRM files and cross-check `LocalArchiveIndex` (including `%02d-%02d `, `%d-%02d `, `%02d `, and bare title) before downloading via `gamdl` or copying off the iPod.
4. **AppleScript Batching, Timeouts & Progress:** Batch imports in chunks of `5` and mutations in chunks of `30`; wrap `tell application "Music"` bodies in `with timeout of 600 seconds` to prevent `-1712` timeouts; emit structured determinate progress (`MusicBridgeProgress`) during USB copy staging **and** AppleScript batches; support cooperative cancellation (`SyncCancelToken` via `NSLock`); and persist partial ledger baselines on cancel or error.

## Toolchain, CI & UI Rules

1. **No UI Frameworks in Standalone-Tested Modules:** `Converter.swift`, `Gamdl.swift`, `IPod.swift`, `AgentBridge.swift`, `MusicAppBridge.swift`, `IntelligenceBridge.swift`, and `Updater.swift` are compiled standalone by `scripts/test.sh` without `SwiftUI` or `AppKit`. Do not import UI frameworks in those files.
2. **Do Not Use Swift Macros (`@State`, `@Observable`, `#Preview`):** CommandLineTools Swift environments may lack `SwiftUIMacros`. Store mutable UI state as `@Published` properties on `DockModel` (`ObservableObject`) and bind via `@StateObject` / `@ObservedObject`. Keep `@main` on `ClickWheelEntry` with a **synchronous** `@MainActor static func main()`—never call `ClickWheelApp.main()` inside an `async main()` / `MainActor.run`.
3. **Compiler & OS Guards:**
   - Target `.macOS(.v11)` in `Package.swift`.
   - Guard native Liquid Glass (`Glass.regular`, `.glassEffect(...)`, `GlassEffectContainer`, `.buttonStyle(.glass)`, `.buttonStyle(.glassProminent)`) behind `#if compiler(>=6.2)` and `#available(macOS 26.0, *)`.
   - Guard native Liquid Glass tab pickers behind `#if compiler(>=6.4)` and `#available(macOS 27.0, *)` with `.segmented` fallback.
   - Guard Apple Intelligence behind `#if canImport(FoundationModels)`.
   - Apply Liquid Glass to **navigation chrome, floating status/Now Playing bars (`.safeAreaInset`), and interactive controls**—avoid glass-on-glass inside dense tables or list rows (use `.surfaceCard()` for content containers).
   - Break complex SwiftUI views and toolbars into `@ViewBuilder` helpers to prevent `macos-15` CI type-checker timeouts.
4. **Icon Generation & CI Actions:**
   - `scripts/icon.swift` writes multi-resolution `.icns` directly via `CGImageDestination` (`UTType.icns`) because `iconutil` fails in restricted sandboxes.
   - Keep `.github/workflows/ci.yml` quota-safe and on **Node 24 action majors** (`actions/checkout@v7`, `actions/cache@v6`, `actions/upload-artifact@v7`).

## External CLI Wrappers (`gamdl` & `ffmpeg`)

- Resolve `ffmpeg`, `ffprobe`, and `gamdl` dynamically across `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin`, pipx venvs, and `PATH`; never bundle external binaries or credentials inside `ClickWheel.app`.
- When spawning `gamdl` over pipes, set `standardInput = FileHandle.nullDevice` so interactive prompts fail immediately instead of hanging, while passing `FORCE_COLOR=1`, `TERM=xterm-256color`, `COLUMNS=240`, and `PYTHONUNBUFFERED=1` so Rich emits live download progress percentages.
- Interactive `gamdl auth` requires a real TTY and must be launched in Terminal via an executable `.command` helper script.
