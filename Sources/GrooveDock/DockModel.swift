import SwiftUI
import AppKit
import AVFoundation
import UserNotifications

enum DockSection: String, CaseIterable, Identifiable {
    case overview = "iPod Overview"
    case library = "Music Library"
    case playlists = "Playlists"
    case addMusic = "Add & Download"
    case notes = "Notes"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: return "ipod"
        case .library: return "music.note.list"
        case .playlists: return "text.badge.plus"
        case .addMusic: return "arrow.down.circle"
        case .notes: return "note.text"
        }
    }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case artist = "Artist / Album"
    case title = "Title"
    case added = "Recently Added"
    case plays = "Most Played"
    var id: String { rawValue }
}

struct Job: Identifiable {
    let id = UUID()
    let source: URL
    var state = "Waiting"
    var progress: Double?
    var status = ""
    var detail = ""
    var output: URL?
    var convertedFiles = [URL]()
    var label: String { source.isFileURL ? source.lastPathComponent : Gamdl.label(for: source) }
}

@MainActor final class DockModel: ObservableObject {
    @Published var section: DockSection = .overview

    // Queue & Gamdl
    @Published var jobs = [Job]()
    @Published var running = false
    @Published var message = ""
    @Published var infoBanner = ""
    @Published var urlInput = ""
    @Published var gamdlAuthenticated = Gamdl.isAuthenticated()
    @Published var pushToIPod: Bool { didSet { UserDefaults.standard.set(pushToIPod, forKey: "pushToIPod") } }
    @Published var overwrite: Bool { didSet { UserDefaults.standard.set(overwrite, forKey: "overwrite") } }
    @Published var preset: Preset { didSet { UserDefaults.standard.set(preset.rawValue, forKey: "preset") } }
    @Published var output: URL { didSet { UserDefaults.standard.set(output.path, forKey: "output") } }
    @Published var notifications: Bool { didSet { UserDefaults.standard.set(notifications, forKey: "notifications") } }

    // iPod State
    @Published var ipodVolume: URL?
    @Published var deviceInfo: IPodDeviceInfo?
    @Published var tracks = [IPodTrack]()
    @Published var playlists = [IPodPlaylist]()
    @Published var health: IPodHealthReport?
    @Published var snapshots = [IPodBackupSnapshot]()
    @Published var notes = [IPodNote]()
    @Published var incompatibleTrackIDs = [UInt32]()
    @Published var auditedCompatibility = false

    // Library & Playlist UI State
    @Published var librarySearch = ""
    @Published var librarySort: LibrarySort = .artist
    @Published var selectedTrackIDs = Set<UInt32>()
    @Published var selectedPlaylistID: UInt64?
    @Published var newPlaylistName = ""
    @Published var selectedNoteID: String?
    @Published var draftNoteTitle = ""
    @Published var draftNoteBody = ""
    @Published var playingTrackID: UInt32?
    @Published var playingTitle = ""

    private var player: AVAudioPlayer?
    private var runner: CommandRunner?
    private var stopping = false
    private var observers = [NSObjectProtocol]()

    init() {
        preset = Preset(rawValue: UserDefaults.standard.string(forKey: "preset") ?? "") ?? .ipod
        output = URL(fileURLWithPath: UserDefaults.standard.string(forKey: "output") ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/GrooveDock").path)
        notifications = UserDefaults.standard.bool(forKey: "notifications")
        pushToIPod = UserDefaults.standard.object(forKey: "pushToIPod") == nil ? true : UserDefaults.standard.bool(forKey: "pushToIPod")
        overwrite = UserDefaults.standard.bool(forKey: "overwrite")

        refreshIPod(initial: true)

        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.gamdlAuthenticated = Gamdl.isAuthenticated()
                self?.refreshIPod()
            }
        })
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshIPod() }
            })
        }
    }

    var filteredTracks: [IPodTrack] {
        let q = librarySearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = q.isEmpty ? tracks : tracks.filter {
            $0.title.lowercased().contains(q)
                || $0.artist.lowercased().contains(q)
                || $0.album.lowercased().contains(q)
                || $0.genre.lowercased().contains(q)
        }
        switch librarySort {
        case .artist:
            return base.sorted {
                if $0.artist.caseInsensitiveCompare($1.artist) != .orderedSame {
                    return $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending
                }
                if $0.album.caseInsensitiveCompare($1.album) != .orderedSame {
                    return $0.album.localizedCaseInsensitiveCompare($1.album) == .orderedAscending
                }
                if $0.discNumber != $1.discNumber { return $0.discNumber < $1.discNumber }
                if $0.trackNumber != $1.trackNumber { return $0.trackNumber < $1.trackNumber }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .title:
            return base.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .added:
            return base.sorted { $0.dateAddedMac > $1.dateAddedMac }
        case .plays:
            return base.sorted {
                if $0.playCount != $1.playCount { return $0.playCount > $1.playCount }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }
    }

    var userPlaylists: [IPodPlaylist] {
        playlists.filter { !$0.isMaster && !$0.isSmart }
    }

    // MARK: - Device Discovery & Reload

    func refreshIPod(initial: Bool = false) {
        if let current = ipodVolume, FileManager.default.fileExists(atPath: current.path), IPod.isIPodVolume(current) {
            reloadIPodData()
            return
        }
        stopPlayback()
        ipodVolume = IPod.connectedVolumes().first
        if initial && ipodVolume == nil { section = .addMusic }
        reloadIPodData()
    }

    func reloadIPodData() {
        guard let vol = ipodVolume else {
            deviceInfo = nil; tracks = []; playlists = []; health = nil; snapshots = []; notes = []
            selectedTrackIDs.removeAll(); selectedPlaylistID = nil
            return
        }
        do {
            if !running, let synced = try? IPod.syncPlayCountsAndOTG(on: vol), (synced.updatedTracks > 0 || synced.savedOTGPlaylists > 0) {
                infoBanner = "Synced \(synced.updatedTracks) played track\(synced.updatedTracks == 1 ? "" : "s") and \(synced.savedOTGPlaylists) On-The-Go playlist\(synced.savedOTGPlaylists == 1 ? "" : "s")."
            }
            let lib = try IPod.loadLibrary(from: vol)
            tracks = lib.tracks
            playlists = lib.playlists
            if selectedPlaylistID == nil || !playlists.contains(where: { $0.id == selectedPlaylistID }) {
                selectedPlaylistID = playlists.first?.id
            }
            deviceInfo = IPod.deviceInfo(for: vol)
            health = try? IPod.scanHealth(on: vol)
            snapshots = IPod.listSnapshots(on: vol)
            notes = IPod.listNotes(on: vol)
        } catch {
            message = error.localizedDescription
        }
    }

    func chooseIPod() {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        panel.message = "Select your mounted iPod volume"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if IPod.isIPodVolume(url) {
            ipodVolume = url; message = ""; reloadIPodData(); return
        }
        let alert = NSAlert()
        alert.messageText = "Initialize \(url.lastPathComponent) as a stock iPod?"
        alert.informativeText = "No iPod_Control folder was found on '\(url.lastPathComponent)'. GrooveDock can create iPod_Control/Music, Notes, and a stock 4th-gen compatible iTunesDB."
        alert.addButton(withTitle: "Initialize iPod")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            do {
                _ = try IPod.push(files: [], to: url, initializeIfNeeded: true)
                ipodVolume = url; message = ""; reloadIPodData()
            } catch { message = error.localizedDescription }
        }
    }

    func ejectIPod() {
        guard let vol = ipodVolume else { return }
        stopPlayback()
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: vol)
            ipodVolume = nil
            reloadIPodData()
            infoBanner = "Safely ejected \(vol.lastPathComponent)."
        } catch { message = error.localizedDescription }
    }

    // MARK: - Preview Playback

    func togglePlay(_ track: IPodTrack) {
        if playingTrackID == track.id {
            stopPlayback()
            return
        }
        stopPlayback()
        guard let url = track.fileURL, FileManager.default.fileExists(atPath: url.path) else {
            message = "Audio file is missing on the iPod."
            return
        }
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.prepareToPlay()
            p.play()
            player = p
            playingTrackID = track.id
            playingTitle = "\(track.title) — \(track.artist)"
        } catch {
            message = "Could not play track: \(error.localizedDescription)"
        }
    }

    func stopPlayback() {
        player?.stop()
        player = nil
        playingTrackID = nil
        playingTitle = ""
    }

    // MARK: - Library Actions (Extract, Delete, Playlists)

    func extractTracksToMac(_ subset: [IPodTrack]? = nil) {
        guard !running else { return }
        let items = subset ?? (selectedTrackIDs.isEmpty ? tracks : tracks.filter { selectedTrackIDs.contains($0.id) })
        guard !items.isEmpty else { message = "No tracks on iPod to extract."; return }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Extract Here"
        panel.message = "Choose a folder on your Mac to copy \(items.count) track\(items.count == 1 ? "" : "s") into (Artist/Album/Track)"
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let allowOverwrite = overwrite
        running = true; stopping = false; message = ""
        infoBanner = "Extracting \(items.count) track\(items.count == 1 ? "" : "s") to \(dest.lastPathComponent)…"
        Task {
            do {
                let res = try await Task.detached(priority: .userInitiated) {
                    try IPod.extractTracks(items, to: dest, overwrite: allowOverwrite) { done, total, title in
                        Task { @MainActor in self.infoBanner = "Extracting (\(done)/\(total)) · \(title)" }
                    }
                }.value
                infoBanner = "Extracted \(res.copied) track\(res.copied == 1 ? "" : "s") to \(dest.path)" + (res.skipped > 0 ? " (\(res.skipped) skipped)." : ".")
            } catch {
                infoBanner = ""
                message = error.localizedDescription
            }
            running = false
        }
    }

    func deleteTracksFromIPod(_ ids: Set<UInt32>) {
        guard !running, !ids.isEmpty, let vol = ipodVolume else { return }
        let alert = NSAlert()
        alert.messageText = "Delete \(ids.count) song\(ids.count == 1 ? "" : "s") from \(vol.lastPathComponent)?"
        alert.informativeText = "This removes the selected songs from iTunesDB, playlists, and iPod_Control/Music."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        if let playing = playingTrackID, ids.contains(playing) { stopPlayback() }
        do {
            let count = try IPod.deleteTracks(ids: ids, from: vol, deleteFiles: true)
            selectedTrackIDs.subtract(ids)
            reloadIPodData()
            infoBanner = "Deleted \(count) song\(count == 1 ? "" : "s") from \(vol.lastPathComponent)."
        } catch { message = error.localizedDescription }
    }

    func createPlaylist(name: String, initialTrackIDs: [UInt32] = []) {
        guard let vol = ipodVolume else { return }
        do {
            let newID = try IPod.createPlaylist(name: name, trackIDs: initialTrackIDs, on: vol)
            reloadIPodData()
            selectedPlaylistID = newID
            infoBanner = "Created playlist '\(name)'."
        } catch { message = error.localizedDescription }
    }

    func deleteSelectedPlaylist(_ playlist: IPodPlaylist) {
        guard let vol = ipodVolume, !playlist.isMaster else { return }
        do {
            try IPod.deletePlaylist(id: playlist.id, on: vol)
            reloadIPodData()
            infoBanner = "Deleted playlist '\(playlist.name)'."
        } catch { message = error.localizedDescription }
    }

    func addTracks(_ trackIDs: [UInt32], to playlist: IPodPlaylist) {
        guard let vol = ipodVolume, !playlist.isMaster, !playlist.isSmart else { return }
        var updated = playlist.trackIDs
        for id in trackIDs where !updated.contains(id) { updated.append(id) }
        do {
            try IPod.updatePlaylistTracks(playlistID: playlist.id, trackIDs: updated, on: vol)
            reloadIPodData()
            infoBanner = "Added \(trackIDs.count) track\(trackIDs.count == 1 ? "" : "s") to '\(playlist.name)'."
        } catch { message = error.localizedDescription }
    }

    func removeTrackAtOffset(_ index: Int, from playlist: IPodPlaylist) {
        guard let vol = ipodVolume, !playlist.isMaster, !playlist.isSmart, playlist.trackIDs.indices.contains(index) else { return }
        var updated = playlist.trackIDs
        updated.remove(at: index)
        do {
            try IPod.updatePlaylistTracks(playlistID: playlist.id, trackIDs: updated, on: vol)
            reloadIPodData()
        } catch { message = error.localizedDescription }
    }

    // MARK: - Sync Play Counts / OTG, Health Repair, Compatibility & Backups

    func syncPlayCountsAndOTG() {
        guard let vol = ipodVolume else { return }
        do {
            let res = try IPod.syncPlayCountsAndOTG(on: vol)
            reloadIPodData()
            infoBanner = "Synced \(res.updatedTracks) track play count\(res.updatedTracks == 1 ? "" : "s") and saved \(res.savedOTGPlaylists) On-The-Go playlist\(res.savedOTGPlaylists == 1 ? "" : "s")."
        } catch { message = error.localizedDescription }
    }

    func repairIPodDatabase() {
        guard !running, let vol = ipodVolume else { return }
        guard let probe = Conversion.discover("ffprobe") else {
            message = "ffprobe is required to inspect orphaned audio files. Install FFmpeg with Homebrew."
            return
        }
        running = true; stopping = false; message = ""
        infoBanner = "Scanning and repairing \(vol.lastPathComponent)…"
        Task {
            do {
                let currentHealth = try IPod.scanHealth(on: vol)
                var orphanInfos = [(url: URL, info: MediaInfo)]()
                for (i, url) in currentHealth.orphanedFiles.enumerated() {
                    infoBanner = "Inspecting orphan \(i + 1)/\(currentHealth.orphanedFiles.count) · \(url.lastPathComponent)"
                    let res = try await CommandRunner().run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", url.path])
                    if res.status == 0, let info = try? MediaInfo.parse(res.stdout) {
                        orphanInfos.append((url, info))
                    }
                }
                let result = try await Task.detached(priority: .userInitiated) {
                    try IPod.repairDatabase(on: vol, orphanInfos: orphanInfos)
                }.value
                reloadIPodData()
                infoBanner = "Repair complete: \(result.recoveredOrphans) orphan\(result.recoveredOrphans == 1 ? "" : "s") recovered, \(result.prunedDead) dead pruned, \(currentHealth.unlinkedAlbumTracks) album link\(currentHealth.unlinkedAlbumTracks == 1 ? "" : "s") fixed."
            } catch {
                infoBanner = ""
                message = error.localizedDescription
            }
            running = false
        }
    }

    func auditAudioCompatibility() {
        guard !running, ipodVolume != nil else { return }
        guard let probe = Conversion.discover("ffprobe") else {
            message = "ffprobe is required for audio compatibility checks."
            return
        }
        let snapshotTracks = tracks
        running = true; stopping = false; message = ""; incompatibleTrackIDs = []
        Task {
            var bad = [UInt32]()
            for (i, t) in snapshotTracks.enumerated() {
                guard !stopping else { break }
                guard let url = t.fileURL, FileManager.default.fileExists(atPath: url.path) else { continue }
                infoBanner = "Auditing \(i + 1)/\(snapshotTracks.count) · \(t.title)"
                let res = try? await CommandRunner().run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", url.path])
                if let out = res?.stdout, res?.status == 0, let info = try? MediaInfo.parse(out), !info.isIPodCompatible {
                    bad.append(t.id)
                }
            }
            incompatibleTrackIDs = bad
            auditedCompatibility = true
            infoBanner = bad.isEmpty
                ? "All \(snapshotTracks.count) tracks are 4th-gen hardware compatible."
                : "Found \(bad.count) track\(bad.count == 1 ? "" : "s") needing 16-bit / 44.1 kHz conversion."
            running = false
        }
    }

    func fixIncompatibleTracksOnIPod() {
        guard !running, let vol = ipodVolume, !incompatibleTrackIDs.isEmpty else { return }
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else {
            message = "FFmpeg and ffprobe are required."
            return
        }
        let targets = tracks.filter { incompatibleTrackIDs.contains($0.id) }
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("groovedock-fix-\(UUID().uuidString)")
        running = true; stopping = false; message = ""
        Task {
            defer { try? FileManager.default.removeItem(at: tempDir) }
            do {
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                var fixed = [(url: URL, info: MediaInfo)]()
                for (i, t) in targets.enumerated() {
                    guard !stopping, let src = t.fileURL else { throw CancellationError() }
                    infoBanner = "Transcoding \(i + 1)/\(targets.count) to 16-bit / 44.1 kHz ALAC · \(t.title)"
                    let probeRes = try await CommandRunner().run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", src.path])
                    let srcInfo = try MediaInfo.parse(probeRes.stdout)
                    let staged = tempDir.appendingPathComponent("\(t.id).m4a")
                    let worker = CommandRunner(); runner = worker
                    let conv = try await worker.run(ffmpeg, Conversion.arguments(source: src, output: staged, preset: .ipod, info: srcInfo, overwrite: true))
                    guard conv.status == 0 else { throw failure(conv.stderr) }
                    let newProbe = try await CommandRunner().run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", staged.path])
                    fixed.append((staged, try MediaInfo.parse(newProbe.stdout)))
                }
                _ = try await syncTracksToIPod(fixed, volume: vol, overwrite: true) { _, _, _ in }
                incompatibleTrackIDs = []
                reloadIPodData()
                infoBanner = "Converted \(fixed.count) track\(fixed.count == 1 ? "" : "s") in-place to 16-bit / 44.1 kHz ALAC."
            } catch {
                if !stopping { message = error.localizedDescription }
            }
            runner = nil; running = false
        }
    }

    func createSnapshotNow() {
        guard let vol = ipodVolume else { return }
        do {
            let snap = try IPod.createSnapshot(on: vol, label: "snapshot")
            reloadIPodData()
            infoBanner = "Saved database backup '\(snap.name)'."
        } catch { message = error.localizedDescription }
    }

    func restoreSnapshotNow(_ snapshot: IPodBackupSnapshot) {
        guard let vol = ipodVolume else { return }
        let alert = NSAlert()
        alert.messageText = "Restore '\(snapshot.name)'?"
        alert.informativeText = "Your current iTunesDB will be backed up automatically before restoring this snapshot."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            _ = try? IPod.createSnapshot(on: vol, label: "pre-restore")
            try IPod.restoreSnapshot(snapshot, on: vol)
            reloadIPodData()
            infoBanner = "Restored database from '\(snapshot.name)'."
        } catch { message = error.localizedDescription }
    }

    // MARK: - Notes

    @discardableResult
    func saveNote(title: String, content: String) -> IPodNote? {
        guard let vol = ipodVolume else { return nil }
        do {
            let saved = try IPod.saveNote(title: title, content: content, on: vol)
            notes = IPod.listNotes(on: vol)
            infoBanner = "Saved note '\(saved.name)'."
            return saved
        } catch {
            message = error.localizedDescription
            return nil
        }
    }

    func deleteNote(_ note: IPodNote) {
        do {
            try IPod.deleteNote(note)
            if let vol = ipodVolume { notes = IPod.listNotes(on: vol) }
            infoBanner = "Deleted note '\(note.name)'."
        } catch { message = error.localizedDescription }
    }

    // MARK: - Import / Download / Push Queue

    func pushExistingFilesToIPod() {
        guard !running else { return }
        guard let vol = ipodVolume else { message = "Connect or select your iPod first."; return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true; panel.canChooseFiles = true; panel.canChooseDirectories = true
        if FileManager.default.fileExists(atPath: output.path) { panel.directoryURL = output }
        panel.message = "Choose already-downloaded audio files or folders to push to \(vol.lastPathComponent)"
        guard panel.runModal() == .OK else { return }
        let selected = expandAudioURLs(panel.urls)
        guard !selected.isEmpty else { message = "No supported audio files found in selection."; return }
        pushURLsToIPod(selected, volume: vol)
    }

    func pushCompletedToIPod() {
        guard !running else { return }
        guard let vol = ipodVolume else { message = "Connect or select your iPod first."; return }
        let files = jobs.filter { $0.state == "Completed" }.flatMap(\.convertedFiles).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { message = "No completed tracks available to push."; return }
        pushURLsToIPod(files, volume: vol)
    }

    private func pushURLsToIPod(_ files: [URL], volume vol: URL) {
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else {
            message = "FFmpeg and ffprobe are required. Install FFmpeg with Homebrew, then try again."; return
        }
        let allowOverwrite = overwrite
        running = true; stopping = false; message = ""; infoBanner = "Preparing \(files.count) track\(files.count == 1 ? "" : "s") for \(vol.lastPathComponent)…"
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("groovedock-ipod-\(UUID().uuidString)")
        Task {
            defer { try? FileManager.default.removeItem(at: tempDir) }
            do {
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                var prepared = [(url: URL, info: MediaInfo)]()
                for (i, file) in files.enumerated() {
                    guard !stopping else { throw CancellationError() }
                    let worker = CommandRunner(); runner = worker
                    let res = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", file.path])
                    guard res.status == 0 else { throw failure(res.stderr) }
                    let info = try MediaInfo.parse(res.stdout)
                    if info.isIPodCompatible {
                        prepared.append((file, info))
                    } else {
                        infoBanner = "Converting \(i + 1)/\(files.count) to 16-bit / 44.1 kHz ALAC · \(file.lastPathComponent)"
                        let staged = tempDir.appendingPathComponent("\(i).m4a")
                        let conv = try await worker.run(ffmpeg, Conversion.arguments(source: file, output: staged, preset: .ipod, info: info, overwrite: true))
                        guard conv.status == 0 else { throw failure(conv.stderr) }
                        let reProbed = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", staged.path])
                        let convertedInfo = (reProbed.status == 0 ? try? MediaInfo.parse(reProbed.stdout) : nil) ?? info
                        prepared.append((staged, convertedInfo))
                    }
                }
                let result = try await syncTracksToIPod(prepared, volume: vol, overwrite: allowOverwrite) { done, total, title in
                    Task { @MainActor in self.infoBanner = "Pushing to \(vol.lastPathComponent) (\(done)/\(total)) · \(title)" }
                }
                reloadIPodData()
                infoBanner = formatIPodSummary(volumeName: vol.lastPathComponent, result: result)
            } catch {
                infoBanner = stopping ? "iPod transfer cancelled." : ""
                if !stopping { message = error.localizedDescription }
            }
            runner = nil; running = false
        }
    }

    private func formatIPodSummary(volumeName: String, result: IPodSyncResult) -> String {
        var parts = ["\(result.added) added"]
        if result.overwritten > 0 { parts.append("\(result.overwritten) overwritten") }
        if result.skipped > 0 { parts.append("\(result.skipped) already on iPod") }
        return "\(volumeName): \(parts.joined(separator: ", ")) (\(result.totalTracks) total)."
    }

    private nonisolated func syncTracksToIPod(
        _ items: [(url: URL, info: MediaInfo)],
        volume: URL,
        overwrite: Bool,
        progress: @escaping @Sendable (Int, Int, String) -> Void
    ) async throws -> IPodSyncResult {
        try await Task.detached(priority: .userInitiated) {
            try IPod.push(files: items, to: volume, overwrite: overwrite, progress: progress)
        }.value
    }

    private func expandAudioURLs(_ urls: [URL]) -> [URL] {
        var result = [URL]()
        for url in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                for child in Gamdl.downloadedFiles(in: url) where !result.contains(child) { result.append(child) }
            } else if !result.contains(url) {
                result.append(url)
            }
        }
        return result
    }

    func addFiles() {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = true
        panel.message = "Choose local DRM-free audio files or folders"
        if panel.runModal() == .OK {
            for url in expandAudioURLs(panel.urls) where !jobs.contains(where: { $0.source == url && $0.state == "Waiting" }) {
                jobs.append(Job(source: url))
            }
            section = .addMusic
        }
    }

    func addURL() {
        do {
            for url in try Gamdl.parseURLs(urlInput) where !jobs.contains(where: { $0.source == url && $0.state == "Waiting" }) {
                jobs.append(Job(source: url))
            }
            urlInput = ""; message = ""
        } catch { message = error.localizedDescription }
    }

    func signInGamdl(again: Bool = false) {
        guard let gamdl = Gamdl.discover() else { message = "Gamdl is not installed. Install it with 'pipx install gamdl'."; return }
        do { NSWorkspace.shared.open(try Gamdl.authScript(executable: gamdl, signInAgain: again)); message = "" }
        catch { message = error.localizedDescription }
    }

    func logoutGamdl() {
        guard let gamdl = Gamdl.discover() else { return }
        Task {
            _ = try? await CommandRunner().run(gamdl, ["auth", "--logout"])
            gamdlAuthenticated = Gamdl.isAuthenticated()
        }
    }

    func chooseOutput() {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { output = url }
    }

    func cancel() { stopping = true; runner?.cancel() }

    func retry() {
        for i in jobs.indices where ["Failed", "Cancelled"].contains(jobs[i].state) {
            jobs[i].state = "Waiting"; jobs[i].progress = nil; jobs[i].status = ""; jobs[i].detail = ""
        }
    }

    func start() {
        guard !running else { return }
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else { message = "FFmpeg and ffprobe are required. Install FFmpeg with Homebrew, then try again."; return }
        let needsGamdl = jobs.contains { $0.state == "Waiting" && !$0.source.isFileURL }
        let gamdl = needsGamdl ? Gamdl.discover() : nil
        if needsGamdl && gamdl == nil { message = "Gamdl is required for Apple Music URLs. Install it with 'pipx install gamdl', then try again."; return }
        let targetIPod = pushToIPod ? ipodVolume : nil
        if pushToIPod && targetIPod == nil { message = "Connect your iPod or turn off 'Push to iPod' before starting."; return }
        running = true; stopping = false; message = ""; infoBanner = ""
        let chosenPreset = preset, root = output, allowOverwrite = overwrite
        Task {
            while !stopping, let index = jobs.firstIndex(where: { $0.state == "Waiting" }) {
                var stagingDir: URL?
                var temporary: URL?
                do {
                    let sources: [URL]
                    if jobs[index].source.isFileURL {
                        sources = [jobs[index].source]
                    } else {
                        jobs[index].state = "Downloading"
                        jobs[index].progress = nil
                        jobs[index].status = "Starting Gamdl…"
                        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                        let stage = root.appendingPathComponent(".groovedock-gamdl-\(UUID().uuidString)")
                        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
                        stagingDir = stage
                        let tracker = GamdlProgressTracker()
                        let dl = CommandRunner(); runner = dl
                        let downloaded = try await dl.run(gamdl!, Gamdl.arguments(url: jobs[index].source, outputDir: stage, preset: chosenPreset, overwrite: allowOverwrite), environment: Gamdl.environment()) { chunk in
                            let snap = tracker.ingest(chunk)
                            Task { @MainActor in
                                if snap.authenticated { self.gamdlAuthenticated = true }
                                self.jobs[index].progress = snap.progress
                                if !snap.status.isEmpty { self.jobs[index].status = snap.status }
                            }
                        }
                        guard !stopping else { throw CancellationError() }
                        if downloaded.status != 0 {
                            gamdlAuthenticated = Gamdl.isAuthenticated()
                            throw NSError(domain: "GrooveDock", code: 2, userInfo: [NSLocalizedDescriptionKey: Gamdl.errorMessage(stdout: downloaded.stdout, stderr: downloaded.stderr)])
                        }
                        sources = Gamdl.downloadedFiles(in: stage)
                        guard !sources.isEmpty else { throw NSError(domain: "GrooveDock", code: 2, userInfo: [NSLocalizedDescriptionKey: "Gamdl finished without producing audio files."]) }
                    }
                    var outputs = [URL]()
                    var convertedInfos = [(url: URL, info: MediaInfo)]()
                    var reusedExisting = 0
                    for (offset, file) in sources.enumerated() {
                        jobs[index].state = "Inspecting"
                        jobs[index].status = sources.count > 1 ? "Inspecting \(offset + 1) of \(sources.count) · \(file.lastPathComponent)" : "Inspecting \(file.lastPathComponent)"
                        let worker = CommandRunner(); runner = worker
                        let inspected = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", file.path])
                        guard !stopping else { throw CancellationError() }
                        guard inspected.status == 0 else { throw failure(inspected.stderr) }
                        let info = try MediaInfo.parse(inspected.stdout)
                        let target = Conversion.destination(root: root, source: file, info: info)
                        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                        let targetExists = FileManager.default.fileExists(atPath: target.path)
                        if targetExists && !allowOverwrite {
                            reusedExisting += 1
                            outputs.append(target)
                            let existingProbe = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", target.path])
                            let existingInfo = (existingProbe.status == 0 ? try? MediaInfo.parse(existingProbe.stdout) : nil) ?? info
                            convertedInfos.append((target, existingInfo))
                            jobs[index].progress = Double(offset + 1) / Double(sources.count)
                            continue
                        }
                        let staging = target.deletingLastPathComponent().appendingPathComponent(".groovedock-\(UUID().uuidString).m4a"); temporary = staging
                        jobs[index].state = "Converting"
                        jobs[index].progress = Double(offset) / Double(sources.count)
                        jobs[index].status = sources.count > 1 ? "Converting \(offset + 1) of \(sources.count) · \(target.lastPathComponent)" : "Converting \(target.lastPathComponent)"
                        let total = Double(sources.count), base = Double(offset)
                        let result = try await worker.run(ffmpeg, Conversion.arguments(source: file, output: staging, preset: chosenPreset, info: info, overwrite: true)) { chunk in
                            Task { @MainActor in
                                for line in chunk.components(separatedBy: .newlines) where line.hasPrefix("out_time_us=") {
                                    if let microseconds = Double(line.dropFirst(12)), info.duration > 0 {
                                        self.jobs[index].progress = (base + min(0.99, microseconds / 1_000_000 / info.duration)) / total
                                    }
                                }
                            }
                        }
                        guard !stopping else { throw CancellationError() }
                        guard result.status == 0 else { throw failure(result.stderr) }
                        if FileManager.default.fileExists(atPath: target.path) {
                            _ = try FileManager.default.replaceItemAt(target, withItemAt: staging)
                        } else {
                            try FileManager.default.moveItem(at: staging, to: target)
                        }
                        temporary = nil; outputs.append(target)
                        let finalProbe = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", target.path])
                        let finalInfo = (finalProbe.status == 0 ? try? MediaInfo.parse(finalProbe.stdout) : nil) ?? info
                        convertedInfos.append((target, finalInfo))
                        jobs[index].progress = (base + 1) / total
                    }
                    jobs[index].convertedFiles = outputs
                    jobs[index].output = outputs.count == 1 ? outputs[0] : outputs.first?.deletingLastPathComponent()
                    if let vol = targetIPod {
                        jobs[index].state = "Syncing iPod"
                        let syncRes = try await syncTracksToIPod(convertedInfos, volume: vol, overwrite: allowOverwrite) { done, total, title in
                            Task { @MainActor in
                                self.jobs[index].progress = total > 0 ? Double(done) / Double(total) : nil
                                self.jobs[index].status = "Pushing to \(vol.lastPathComponent) (\(done)/\(total)) · \(title)"
                            }
                        }
                        reloadIPodData()
                        jobs[index].status = formatIPodSummary(volumeName: vol.lastPathComponent, result: syncRes)
                    } else if reusedExisting == outputs.count {
                        jobs[index].status = "Already downloaded (enable 'Overwrite existing files' to replace)"
                    } else if reusedExisting > 0 {
                        jobs[index].status = "\(outputs.count - reusedExisting) converted, \(reusedExisting) already existed"
                    } else {
                        jobs[index].status = outputs.count > 1 ? "\(outputs.count) tracks ready" : ""
                    }
                    jobs[index].progress = 1
                    jobs[index].state = "Completed"
                } catch {
                    jobs[index].progress = nil
                    jobs[index].status = ""
                    jobs[index].state = stopping ? "Cancelled" : "Failed"
                    jobs[index].detail = stopping ? "Cancelled. Existing files were preserved." : error.localizedDescription
                }
                if let temporary { try? FileManager.default.removeItem(at: temporary) }
                if let stagingDir { try? FileManager.default.removeItem(at: stagingDir) }
            }
            runner = nil; running = false
            if notifications && !stopping {
                let content = UNMutableNotificationContent(); content.title = "GrooveDock queue finished"
                content.body = "\(jobs.filter { $0.state == "Completed" }.count) completed · \(jobs.filter { $0.state == "Failed" }.count) failed"
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            }
        }
    }

    private func failure(_ text: String) -> NSError {
        NSError(domain: "GrooveDock", code: 1, userInfo: [NSLocalizedDescriptionKey: text.isEmpty ? "The audio tool exited unsuccessfully. Check that the input is readable, unprotected audio." : text + "\nUse a readable DRM-free source file; GrooveDock cannot unlock protected audio."])
    }

    func enableNotifications() {
        Task {
            do { notifications = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
            catch { message = error.localizedDescription }
        }
    }
}
