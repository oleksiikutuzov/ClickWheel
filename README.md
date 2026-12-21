# GrooveDock

Native SwiftUI macOS 14+ app for Apple Silicon. Converts local DRM-free audio using your installed FFmpeg and ffprobe. No network services, authentication, or Gamdl integration.

## Use

Open `dist/GrooveDock.app`, choose an output folder, add audio files, choose a preset, and select Convert Queue. The iPod preset produces stereo ALAC at 16-bit / 44.1 kHz. Actual playback compatibility should be checked on your iPod and firmware.

Queued jobs run sequentially. Cancel stops the active job and leaves waiting jobs queued. Retry Failed requeues failed and cancelled jobs. Completed outputs can be revealed in Finder. Preferences persist through UserDefaults. Existing destinations are never overwritten; temporary outputs are removed after errors or cancellation. Source files are never modified.

Artist / Album folders derive from embedded tags; filenames include available disc and track numbers. Metadata is copied and common audio tags explicitly mapped; attached artwork is stream-copied. Unusual artwork formats unsupported by M4A may cause a conversion error rather than silently dropping the artwork. Unknown tags may not be representable in M4A.

FFmpeg and ffprobe are discovered in Homebrew locations, `~/.local/bin`, and PATH. They remain external requirements; this app bundle contains the application executable, not FFmpeg. Notifications require macOS permission. The bundle is locally ad-hoc signed, not notarized for public distribution.

## Build and test

Run `./scripts/build.sh` to produce the app. Tests generate temporary synthetic audio and verify the actual FFmpeg output, metadata, cancellation, and overwrite protection:

```
./scripts/test.sh
```
