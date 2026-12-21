# GrooveDock

Native SwiftUI macOS 14+ app for Apple Silicon. Downloads Apple Music links via your installed `gamdl` and converts local or downloaded audio using your installed `ffmpeg` and `ffprobe`.

## Use

Open `dist/GrooveDock.app`, choose an output folder, paste Apple Music URLs or add local audio files, choose a preset, and select Convert Queue. Use **Gamdl Sign In…** once to authenticate `gamdl auth` in Terminal. The iPod preset produces stereo ALAC at 16-bit / 44.1 kHz.

When a classic iPod (such as a 4th-gen monochrome iPod running stock firmware) is mounted, GrooveDock detects `iPod_Control` automatically. Enable **Push to iPod** to copy converted tracks into `iPod_Control/Music/Fxx` and append them non-destructively to `iPod_Control/iTunes/iTunesDB` (creating a `iTunesDB.groovedock.bak` backup first), use **Push Files…** to transfer already-downloaded files or folders directly (auto-converting any incompatible 24-bit / >44.1 kHz tracks), or enable **Overwrite existing files** to replace previously downloaded/synced tracks.

Queued jobs run sequentially. Cancel stops the active job and leaves waiting jobs queued. Retry Failed requeues failed and cancelled jobs. Completed outputs can be revealed in Finder. Preferences persist through UserDefaults. Unless **Overwrite existing files** is enabled, existing destinations are preserved and reused; temporary outputs are removed after errors or cancellation. Source files are never modified.

Artist / Album folders derive from embedded tags; filenames include available disc and track numbers. Metadata is copied and common audio tags explicitly mapped; attached artwork is stream-copied. Unusual artwork formats unsupported by M4A may cause a conversion error rather than silently dropping the artwork. Unknown tags may not be representable in M4A.

FFmpeg, ffprobe, and gamdl are discovered in Homebrew locations, `~/.local/bin`, pipx, and PATH. They remain external requirements; this app bundle contains the application executable, not FFmpeg or gamdl. Notifications require macOS permission. The bundle is locally ad-hoc signed, not notarized for public distribution.

## Build and test

Run `./scripts/build.sh` to produce the app. Tests generate temporary synthetic audio and verify the actual FFmpeg output, metadata, cancellation, and overwrite protection:

```
./scripts/test.sh
```
