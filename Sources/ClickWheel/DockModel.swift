import SwiftUI
import AppKit
import AVFoundation
import ImageIO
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

enum LibraryViewMode: String, CaseIterable, Identifiable {
    case songs = "Songs"
    case albums = "Albums"
    case columns = "Browser"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .songs: return "list.bullet"
        case .albums: return "square.grid.2x2"
        case .columns: return "rectangle.split.3x1"
        }
    }
}

enum LibraryFilter: String, CaseIterable, Identifiable {
    case all = "All Songs"
    case rated = "Rated ★"
    case played = "Played"
    case audiobooks = "Audiobooks"
    case unnormalized = "No Sound Check"
    var id: String { rawValue }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case artist = "Artist / Album"
    case title = "Title"
    case added = "Recently Added"
    case plays = "Most Played"
    case rating = "Top Rated"
    var id: String { rawValue }
}

enum AddMusicPane: String, CaseIterable, Identifiable {
    case search = "Apple Music Search"
    case aiDJ = "On-Device AI DJ"
    case queue = "Transfer Queue"
    var id: String { rawValue }
}

enum PlaylistSidebarSource: String, CaseIterable, Identifiable {
    case ipod = "iPod"
    case musicApp = "Music.app"
    var id: String { rawValue }
}

struct AlbumGroup: Identifiable, Equatable {
    var id: String
    var title: String
    var artist: String
    var year: UInt32
    var genre: String
    var tracks: [IPodTrack]

    var totalDurationFormatted: String {
        let sec = tracks.reduce(0) { $0 + Int($1.durationMs / 1000) }
        let mins = sec / 60
        return mins >= 60 ? "\(mins / 60)h \(mins % 60)m" : "\(max(1, mins)) min"
    }
}

private final class SyncCancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

private final class AudioPlayerFinishBridge: NSObject, AVAudioPlayerDelegate {
    var onFinish: (@Sendable () -> Void)?
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if flag { onFinish?() }
    }
}

@MainActor final class DockModel: ObservableObject {
    @Published var section: DockSection = .overview

    // Queue, Sound Check & Gamdl
    @Published var addPane: AddMusicPane = .search
    @Published var jobs = [Job]()
    @Published var running = false
    @Published var message = ""
    @Published var infoBanner = ""
    @Published var bannerProgress: Double? = nil
    @Published var musicSyncActive = false
    @Published var availableUpdate: UpdateManifest? = nil
    @Published var checkingForUpdates = false
    @Published var installingUpdate = false
    @Published var autoCheckUpdates: Bool { didSet { UserDefaults.standard.set(autoCheckUpdates, forKey: "autoCheckUpdates") } }
    @Published var urlInput = ""
    @Published var gamdlAuthenticated = Gamdl.isAuthenticated()
    @Published var pushToIPod: Bool { didSet { UserDefaults.standard.set(pushToIPod, forKey: "pushToIPod") } }
    @Published var overwrite: Bool { didSet { UserDefaults.standard.set(overwrite, forKey: "overwrite") } }
    @Published var autoSoundCheck: Bool { didSet { UserDefaults.standard.set(autoSoundCheck, forKey: "autoSoundCheck") } }
    @Published var preset: Preset { didSet { UserDefaults.standard.set(preset.rawValue, forKey: "preset") } }
    @Published var output: URL { didSet { UserDefaults.standard.set(output.path, forKey: "output") } }
    @Published var notifications: Bool { didSet { UserDefaults.standard.set(notifications, forKey: "notifications") } }

    // Apple Music Catalog Search
    @Published var catalogQuery = ""
    @Published var catalogEntity: CatalogEntity = .album
    @Published var catalogResults = [CatalogItem]()
    @Published var catalogSearching = false
    @Published var catalogHasSearched = false
    @Published var remoteArtwork = [URL: NSImage]()

    // iPod State
    @Published var ipodVolume: URL?
    @Published var loadingIPod = false
    @Published var deviceInfo: IPodDeviceInfo?
    @Published var powerStatus: IPodPowerStatus?
    @Published var tracks = [IPodTrack]()
    @Published var playlists = [IPodPlaylist]()
    @Published var health: IPodHealthReport?
    @Published var stats: IPodListeningStats = IPod.listeningStats(from: [])
    @Published var snapshots = [IPodBackupSnapshot]()
    @Published var showAllSnapshots = false
    @Published var notes = [IPodNote]()
    @Published var incompatibleTrackIDs = [UInt32]()
    @Published var auditedCompatibility = false

    // Music.app & Pinned Playlists State
    @Published var playlistSource: PlaylistSidebarSource = .ipod
    @Published var musicAppPlaylists = [MusicAppPlaylist]()
    @Published var selectedMusicAppPlaylistID: String?
    @Published var pinnedPlaylists = [PinnedPlaylist]() {
        didSet {
            if let data = try? JSONEncoder().encode(pinnedPlaylists) {
                UserDefaults.standard.set(data, forKey: "pinnedPlaylistsJSON")
            }
        }
    }
    @Published var autoSyncPinnedOnConnect: Bool {
        didSet { UserDefaults.standard.set(autoSyncPinnedOnConnect, forKey: "autoSyncPinnedOnConnect") }
    }
    @Published var autoSyncMusicApp: Bool {
        didSet { UserDefaults.standard.set(autoSyncMusicApp, forKey: "autoSyncMusicApp") }
    }
    @Published var lastMusicSyncDate: Date?

    // On-Device Apple Intelligence (FoundationModels) State
    @Published var intelligenceState: OnDeviceIntelligenceState = IntelligenceBridge.availability()
    @Published var aiPrompt = ""
    @Published var aiEntity: CatalogEntity = .album
    @Published var aiAutoDownload = false
    @Published var aiTargetPlaylist = "AI Picks"
    @Published var aiPicks = [AIDiscoveryPick]()
    @Published var aiGenerating = false
    @Published var showCrateDiggerSheet = false
    @Published var crateDiggerPrompt = ""

    // Library Browser, Artwork Cache & Column Filters
    @Published var libraryViewMode: LibraryViewMode = .songs
    @Published var libraryFilter: LibraryFilter = .all
    @Published var librarySearch = ""
    @Published var librarySort: LibrarySort = .artist
    @Published var selectedTrackIDs = Set<UInt32>()
    @Published var selectedAlbumKey: String?
    @Published var columnGenre: String = ""
    @Published var columnArtist: String = ""
    @Published var columnAlbum: String = ""
    @Published var albumArtwork = [String: NSImage]()

    // Playlists & Notes UI State
    @Published var selectedPlaylistID: UInt64?
    @Published var newPlaylistName = ""
    @Published var selectedNoteID: String?
    @Published var playlistPendingDelete: IPodPlaylist? = nil
    @Published var notePendingDelete: IPodNote? = nil
    @Published var pendingNoteSwitchTarget: String?? = nil
    @Published var draftNoteTitle = ""
    @Published var draftNoteBody = ""

    // Tag Editor Sheet State
    @Published var showTagEditor = false
    @Published var editingTrackIDs = Set<UInt32>()
    @Published var editTitle = ""
    @Published var editArtist = ""
    @Published var editAlbum = ""
    @Published var editAlbumArtist = ""
    @Published var editGenre = ""
    @Published var editComposer = ""
    @Published var editYear = ""
    @Published var editTrackNumber = ""
    @Published var editTotalTracks = ""
    @Published var editDiscNumber = ""
    @Published var editTotalDiscs = ""
    @Published var editStars: Int = -1
    @Published var editCompilation: Bool? = nil
    @Published var editAudiobookMode: Bool? = nil

    // Rich Audio Player & Lyrics Drawer State
    @Published var playingTrackID: UInt32?
    @Published var playingCatalogID: String?
    @Published var isPaused = false
    @Published var playbackTime: Double = 0
    @Published var playbackDuration: Double = 0
    @Published var playingTitle = ""
    @Published var playingSubtitle = ""
    @Published var playingArtwork: NSImage?
    @Published var playingLyrics = ""
    @Published var showLyricsPopover = false

    private var player: AVAudioPlayer?
    private let playerBridge = AudioPlayerFinishBridge()
    private var streamPlayer: AVPlayer?
    private var streamEndObserver: NSObjectProtocol?
    private var playbackTimer: Timer?
    private var playbackQueue = [IPodTrack]()
    private var loadingAlbumKeys = Set<String>()
    private var loadingRemoteURLs = Set<URL>()
    private var lyricsCache = [UInt32: String]()
    private var searchTask: Task<Void, Never>?
    private var searchGeneration = 0
    private var runner: CommandRunner?
    private var syncCancelToken: SyncCancelToken?
    private var ipodReloadGeneration = 0
    private var lastReportedIPodPath: String?
    private var stopping = false
    private var observers = [NSObjectProtocol]()
    private var pendingClickWheelDeltas = [UInt32: IPodClickWheelDelta]()

    init() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "migratedFromGrooveDock") {
            if let legacy = UserDefaults(suiteName: "local.groovedock.app") {
                let keys = [
                    "preset", "output", "notifications", "pushToIPod", "overwrite",
                    "autoSoundCheck", "autoSyncPinnedOnConnect", "autoSyncMusicApp", "pinnedPlaylistsJSON"
                ]
                for key in keys where defaults.object(forKey: key) == nil {
                    if let val = legacy.object(forKey: key) {
                        defaults.set(val, forKey: key)
                    }
                }
            }
            defaults.set(true, forKey: "migratedFromGrooveDock")
        }
        preset = Preset(rawValue: defaults.string(forKey: "preset") ?? "") ?? .ipod
        output = ClickWheelStorage.defaultMusicArchiveRoot(savedOutputPath: defaults.string(forKey: "output"))
        notifications = UserDefaults.standard.bool(forKey: "notifications")
        pushToIPod = UserDefaults.standard.object(forKey: "pushToIPod") == nil ? true : UserDefaults.standard.bool(forKey: "pushToIPod")
        overwrite = UserDefaults.standard.bool(forKey: "overwrite")
        autoSoundCheck = UserDefaults.standard.object(forKey: "autoSoundCheck") == nil ? true : UserDefaults.standard.bool(forKey: "autoSoundCheck")
        autoSyncPinnedOnConnect = UserDefaults.standard.object(forKey: "autoSyncPinnedOnConnect") == nil ? true : UserDefaults.standard.bool(forKey: "autoSyncPinnedOnConnect")
        autoSyncMusicApp = UserDefaults.standard.object(forKey: "autoSyncMusicApp") == nil ? true : UserDefaults.standard.bool(forKey: "autoSyncMusicApp")
        autoCheckUpdates = defaults.object(forKey: "autoCheckUpdates") == nil ? true : defaults.bool(forKey: "autoCheckUpdates")
        if let savedPins = UserDefaults.standard.data(forKey: "pinnedPlaylistsJSON"),
           let decoded = try? JSONDecoder().decode([PinnedPlaylist].self, from: savedPins) {
            pinnedPlaylists = decoded
        }
        jobs = TransferQueueStore.load()

        playerBridge.onFinish = { [weak self] in
            Task { @MainActor in self?.playNext(autoAdvance: true) }
        }

        refreshIPod(initial: true, chainConnectSync: true)
        Telemetry.send("TelemetryDeck.Session.started")

        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.gamdlAuthenticated = Gamdl.isAuthenticated()
                self.intelligenceState = IntelligenceBridge.availability()
                self.reloadExternalQueueChanges()
                // Only probe on focus when no iPod is currently loaded, avoiding redundant USB reloads
                if self.ipodVolume == nil && !self.loadingIPod {
                    self.refreshIPod()
                }
            }
        })
        observers.append(DistributedNotificationCenter.default().addObserver(forName: AgentBridge.queueChangedNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.reloadExternalQueueChanges()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: Updater.checkForUpdatesNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.checkForUpdates(silent: false)
            }
        })
        if autoCheckUpdates {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self?.checkForUpdates(silent: true)
            }
        }
        for lifecycleName in [NSApplication.didResignActiveNotification, NSApplication.willTerminateNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: lifecycleName, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.persistQueue() }
            })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let hadIPod = self.ipodVolume != nil
                self.refreshIPod(chainConnectSync: !hadIPod)
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshIPod() }
        })
    }

    // MARK: - Computed Library Collections

    private var searchAndFilterMatchedTracks: [IPodTrack] {
        let q = librarySearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = q.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return tracks.filter { t in
            switch libraryFilter {
            case .all: break
            case .rated: if t.stars == 0 { return false }
            case .played: if t.playCount == 0 { return false }
            case .audiobooks: if !t.isAudiobookMode { return false }
            case .unnormalized: if t.soundCheck > 0 { return false }
            }
            guard !tokens.isEmpty else { return true }
            let haystack = "\(t.title) \(t.artist) \(t.album) \(t.albumArtist) \(t.genre) \(t.composer) \(t.year > 0 ? String(t.year) : "")".lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    var filteredTracks: [IPodTrack] {
        var base = searchAndFilterMatchedTracks
        if libraryViewMode == .columns {
            if !columnGenre.isEmpty {
                base = base.filter { $0.genre.caseInsensitiveCompare(columnGenre) == .orderedSame }
            }
            if !columnArtist.isEmpty {
                base = base.filter { $0.effectiveAlbumArtist.caseInsensitiveCompare(columnArtist) == .orderedSame || $0.artist.caseInsensitiveCompare(columnArtist) == .orderedSame }
            }
            if !columnAlbum.isEmpty {
                base = base.filter { $0.album.caseInsensitiveCompare(columnAlbum) == .orderedSame }
            }
        }
        return sortTracks(base)
    }

    private func sortTracks(_ list: [IPodTrack]) -> [IPodTrack] {
        switch librarySort {
        case .artist:
            return list.sorted {
                if $0.effectiveAlbumArtist.caseInsensitiveCompare($1.effectiveAlbumArtist) != .orderedSame {
                    return $0.effectiveAlbumArtist.localizedCaseInsensitiveCompare($1.effectiveAlbumArtist) == .orderedAscending
                }
                if $0.album.caseInsensitiveCompare($1.album) != .orderedSame {
                    return $0.album.localizedCaseInsensitiveCompare($1.album) == .orderedAscending
                }
                if $0.discNumber != $1.discNumber { return $0.discNumber < $1.discNumber }
                if $0.trackNumber != $1.trackNumber { return $0.trackNumber < $1.trackNumber }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .title:
            return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .added:
            return list.sorted { $0.dateAddedMac > $1.dateAddedMac }
        case .plays:
            return list.sorted {
                if $0.playCount != $1.playCount { return $0.playCount > $1.playCount }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .rating:
            return list.sorted {
                if $0.rating != $1.rating { return $0.rating > $1.rating }
                if $0.playCount != $1.playCount { return $0.playCount > $1.playCount }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }
    }

    var albumGroups: [AlbumGroup] {
        var map = [String: [IPodTrack]]()
        for t in searchAndFilterMatchedTracks {
            map[t.albumKey, default: []].append(t)
        }
        return map.map { key, items in
            let ordered = items.sorted {
                if $0.discNumber != $1.discNumber { return $0.discNumber < $1.discNumber }
                if $0.trackNumber != $1.trackNumber { return $0.trackNumber < $1.trackNumber }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            let first = ordered[0]
            return AlbumGroup(
                id: key,
                title: first.album.isEmpty ? "Unknown Album" : first.album,
                artist: first.effectiveAlbumArtist.isEmpty ? "Unknown Artist" : first.effectiveAlbumArtist,
                year: ordered.compactMap { $0.year > 0 ? $0.year : nil }.first ?? 0,
                genre: ordered.first(where: { !$0.genre.isEmpty })?.genre ?? "",
                tracks: ordered
            )
        }.sorted {
            if $0.artist.caseInsensitiveCompare($1.artist) != .orderedSame {
                return $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending
            }
            if $0.year != $1.year, $0.year > 0, $1.year > 0 { return $0.year < $1.year }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    var availableGenres: [String] {
        Array(Set(searchAndFilterMatchedTracks.map(\.genre).filter { !$0.isEmpty }))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var availableColumnArtists: [String] {
        let base = columnGenre.isEmpty ? searchAndFilterMatchedTracks : searchAndFilterMatchedTracks.filter { $0.genre.caseInsensitiveCompare(columnGenre) == .orderedSame }
        return Array(Set(base.map(\.effectiveAlbumArtist).filter { !$0.isEmpty }))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var availableColumnAlbums: [String] {
        var base = searchAndFilterMatchedTracks
        if !columnGenre.isEmpty {
            base = base.filter { $0.genre.caseInsensitiveCompare(columnGenre) == .orderedSame }
        }
        if !columnArtist.isEmpty {
            base = base.filter { $0.effectiveAlbumArtist.caseInsensitiveCompare(columnArtist) == .orderedSame || $0.artist.caseInsensitiveCompare(columnArtist) == .orderedSame }
        }
        return Array(Set(base.map(\.album).filter { !$0.isEmpty }))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var userPlaylists: [IPodPlaylist] {
        playlists.filter { !$0.isMaster && !$0.isSmart }
    }

    var isAnythingPlaying: Bool {
        playingTrackID != nil || playingCatalogID != nil
    }

    var playingTrack: IPodTrack? {
        guard let id = playingTrackID else { return nil }
        return tracks.first { $0.id == id }
    }

    // MARK: - Device Discovery & Reload

    func refreshIPod(initial: Bool = false, chainConnectSync: Bool = false) {
        let currentVolume = ipodVolume
        let hadIPod = currentVolume != nil
        ipodReloadGeneration &+= 1
        let gen = ipodReloadGeneration

        Task { [weak self] in
            let resolvedVolume = await Task.detached(priority: .userInitiated) { () -> URL? in
                if let current = currentVolume,
                   FileManager.default.fileExists(atPath: current.path),
                   IPod.isIPodVolume(current) {
                    return current
                }
                return IPod.connectedVolumes().first
            }.value

            guard let self, self.ipodReloadGeneration == gen else { return }
            if resolvedVolume == nil, self.playingTrackID != nil {
                self.stopPlayback()
            }
            self.ipodVolume = resolvedVolume
            if initial && resolvedVolume == nil {
                self.section = .addMusic
            }
            let shouldChainSync = chainConnectSync && !hadIPod && resolvedVolume != nil
            self.reloadIPodData(chainConnectSync: shouldChainSync || (initial && chainConnectSync && resolvedVolume != nil))
        }
    }

    func reloadIPodData(chainConnectSync: Bool = false) {
        guard let vol = ipodVolume else {
            loadingIPod = false
            lastReportedIPodPath = nil
            deviceInfo = nil; powerStatus = nil; tracks = []; playlists = []; health = nil; snapshots = []; showAllSnapshots = false; notes = []
            stats = IPod.listeningStats(from: [])
            selectedTrackIDs.removeAll(); selectedPlaylistID = nil; selectedAlbumKey = nil
            albumArtwork.removeAll(); loadingAlbumKeys.removeAll(); lyricsCache.removeAll()
            lastMusicSyncDate = nil
            return
        }

        ipodReloadGeneration &+= 1
        let gen = ipodReloadGeneration
        let isBusy = running
        loadingIPod = true

        struct LoadedIPodSnapshot: Sendable {
            var synced: (updatedTracks: Int, savedOTGPlaylists: Int, deltasByTrackID: [UInt32: IPodClickWheelDelta])?
            var lib: IPodLibrary
            var info: IPodDeviceInfo
            var lastMusicSyncDate: Date?
            var power: IPodPowerStatus?
            var health: IPodHealthReport?
            var snapshots: [IPodBackupSnapshot]
            var notes: [IPodNote]
        }

        Task { [weak self] in
            do {
                let snapshot = try await Task.detached(priority: .userInitiated) { () -> LoadedIPodSnapshot in
                    var syncedResult: (updatedTracks: Int, savedOTGPlaylists: Int, deltasByTrackID: [UInt32: IPodClickWheelDelta])? = nil
                    if !isBusy, let synced = try? IPod.syncPlayCountsAndOTGDetailed(on: vol), (synced.updatedTracks > 0 || synced.savedOTGPlaylists > 0) {
                        syncedResult = (synced.updatedTracks, synced.savedOTGPlaylists, synced.deltasByTrackID)
                    }
                    let lib = try IPod.loadLibrary(from: vol)
                    let info = IPod.deviceInfo(for: vol)
                    let dKey = MusicAppBridge.deviceKey(serialNumber: info.serialNumber, volumeURL: vol)
                    let lastSync = MusicSyncLedger.load().devices[dKey]?.lastSyncedAt
                    let power = MusicAppBridge.readIPodPowerStatus(serialNumber: info.serialNumber)
                    let health = try? IPod.scanHealth(on: vol)
                    if !isBusy {
                        _ = IPod.ensureDailyAutoSnapshot(on: vol)
                    }
                    let snaps = IPod.listSnapshots(on: vol)
                    let notesList = IPod.listNotes(on: vol)
                    return LoadedIPodSnapshot(
                        synced: syncedResult,
                        lib: lib,
                        info: info,
                        lastMusicSyncDate: lastSync,
                        power: power,
                        health: health,
                        snapshots: snaps,
                        notes: notesList
                    )
                }.value

                guard let self, self.ipodReloadGeneration == gen else { return }
                if let synced = snapshot.synced {
                    for (tid, delta) in synced.deltasByTrackID {
                        if var existing = self.pendingClickWheelDeltas[tid] {
                            existing.deltaPlays &+= delta.deltaPlays
                            existing.deltaSkips &+= delta.deltaSkips
                            if delta.lastPlayedMac > existing.lastPlayedMac { existing.lastPlayedMac = delta.lastPlayedMac }
                            if let r = delta.rating { existing.rating = r }
                            self.pendingClickWheelDeltas[tid] = existing
                        } else {
                            self.pendingClickWheelDeltas[tid] = delta
                        }
                    }
                    self.infoBanner = "Synced \(synced.updatedTracks) played track\(synced.updatedTracks == 1 ? "" : "s") and \(synced.savedOTGPlaylists) On-The-Go playlist\(synced.savedOTGPlaylists == 1 ? "" : "s")."
                }
                self.tracks = snapshot.lib.tracks
                self.playlists = snapshot.lib.playlists
                self.stats = IPod.listeningStats(from: snapshot.lib.tracks)
                if self.selectedPlaylistID == nil || !self.playlists.contains(where: { $0.id == self.selectedPlaylistID }) {
                    self.selectedPlaylistID = self.playlists.first?.id
                }
                self.deviceInfo = snapshot.info
                if vol.path != self.lastReportedIPodPath {
                    self.lastReportedIPodPath = vol.path
                    Telemetry.send(
                        "ClickWheel.iPod.connected",
                        parameters: [
                            "model": Telemetry.coarseIPodModel(from: snapshot.info.modelNumber),
                            "filesystem": snapshot.info.fileSystem
                        ]
                    )
                }
                self.lastMusicSyncDate = snapshot.lastMusicSyncDate
                self.powerStatus = snapshot.power
                self.health = snapshot.health
                self.snapshots = snapshot.snapshots
                self.notes = snapshot.notes
                if let cur = self.playingTrack {
                    self.playingTitle = cur.title
                    self.playingSubtitle = cur.album.isEmpty ? cur.artist : "\(cur.artist) · \(cur.album)"
                }
                self.loadingIPod = false
                if chainConnectSync {
                    self.runConnectSyncPipeline()
                }
            } catch {
                guard let self, self.ipodReloadGeneration == gen else { return }
                self.loadingIPod = false
                self.message = error.localizedDescription
            }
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
        alert.informativeText = "No iPod_Control folder was found on '\(url.lastPathComponent)'. ClickWheel can create iPod_Control/Music, Notes, and a stock 4th-gen compatible iTunesDB."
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
        if playingTrackID != nil { stopPlayback() }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: vol)
            ipodVolume = nil
            reloadIPodData()
            infoBanner = "Safely ejected \(vol.lastPathComponent)."
        } catch { message = error.localizedDescription }
    }

    // MARK: - Embedded Artwork & Lyrics Extraction

    func requestAlbumArtwork(for group: AlbumGroup) {
        if albumArtwork[group.id] != nil || loadingAlbumKeys.contains(group.id) { return }
        guard let sampleURL = group.tracks.first(where: { $0.fileExists && $0.fileURL != nil })?.fileURL else { return }
        loadingAlbumKeys.insert(group.id)
        let key = group.id
        Task {
            if let data = await Self.extractEmbeddedArtworkData(from: sampleURL),
               let img = Self.downsampleImage(data: data, maxDimension: 320) {
                albumArtwork[key] = img
                if playingTrack?.albumKey == key { playingArtwork = img }
            }
            loadingAlbumKeys.remove(key)
        }
    }

    func requestArtwork(for track: IPodTrack) {
        let key = track.albumKey
        if let cached = albumArtwork[key] {
            if playingTrackID == track.id { playingArtwork = cached }
            return
        }
        if loadingAlbumKeys.contains(key) { return }
        guard track.fileExists, let url = track.fileURL else { return }
        loadingAlbumKeys.insert(key)
        Task {
            if let data = await Self.extractEmbeddedArtworkData(from: url),
               let img = Self.downsampleImage(data: data, maxDimension: 320) {
                albumArtwork[key] = img
                if playingTrackID == track.id { playingArtwork = img }
            }
            loadingAlbumKeys.remove(key)
        }
    }

    func requestRemoteArtwork(for url: URL?) {
        guard let url, remoteArtwork[url] == nil, !loadingRemoteURLs.contains(url) else { return }
        loadingRemoteURLs.insert(url)
        Task {
            if let (data, _) = try? await URLSession.shared.data(from: url),
               let img = Self.downsampleImage(data: data, maxDimension: 260) {
                remoteArtwork[url] = img
                if let cid = playingCatalogID, catalogResults.first(where: { $0.id == cid })?.artworkURL == url {
                    playingArtwork = img
                }
            }
            loadingRemoteURLs.remove(url)
        }
    }

    private nonisolated static func metadataItems(from asset: AVURLAsset, includeCommon: Bool) async -> [AVMetadataItem] {
        if #available(macOS 12, *) {
            var items = includeCommon ? ((try? await asset.load(.commonMetadata)) ?? []) : []
            for format in (try? await asset.load(.availableMetadataFormats)) ?? [] {
                items += (try? await asset.loadMetadata(for: format)) ?? []
            }
            return items
        }
        let common = includeCommon ? asset.commonMetadata : []
        return common + asset.availableMetadataFormats.flatMap { asset.metadata(forFormat: $0) }
    }

    private nonisolated static func extractEmbeddedArtworkData(from url: URL) async -> Data? {
        let items = await metadataItems(from: AVURLAsset(url: url), includeCommon: true)
        for item in items where item.commonKey == .commonKeyArtwork
            || item.identifier == .iTunesMetadataCoverArt
            || item.identifier == .id3MetadataAttachedPicture {
            let data: Data?
            if #available(macOS 12, *) {
                data = try? await item.load(.dataValue)
            } else {
                data = item.dataValue
            }
            if let data, !data.isEmpty { return data }
        }
        return nil
    }

    private nonisolated static func extractEmbeddedLyrics(from url: URL) async -> String? {
        let items = await metadataItems(from: AVURLAsset(url: url), includeCommon: false)
        for item in items {
            let rawID = item.identifier?.rawValue.lowercased() ?? ""
            let key = (item.key as? String)?.lowercased() ?? ""
            guard item.identifier == .iTunesMetadataLyrics
                || item.identifier == .id3MetadataUnsynchronizedLyric
                || item.identifier == .id3MetadataSynchronizedLyric
                || rawID.contains("lyr") || key.contains("lyr") else { continue }
            let text: String?
            if #available(macOS 12, *) {
                text = try? await item.load(.stringValue)
            } else {
                text = item.stringValue
            }
            if let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        if let probe = Conversion.discover("ffprobe"),
           let res = try? await CommandRunner().run(probe, ["-v", "error", "-show_format", "-of", "json", url.path]),
           res.status == 0,
           let info = try? MediaInfo.parse(res.stdout),
           let lyr = info.tags["lyrics"] ?? info.tags["©lyr"] ?? info.tags["unsyncedlyrics"] {
            let trimmed = lyr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    private nonisolated static func downsampleImage(data: Data, maxDimension: Int) -> NSImage? {
        let cfData = data as CFData
        guard let source = CGImageSourceCreateWithData(cfData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return NSImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return NSImage(data: data)
        }
        return NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
    }

    // MARK: - Rich Audio Player & Catalog Previews

    func togglePlay(_ track: IPodTrack, queue: [IPodTrack]? = nil) {
        if playingTrackID == track.id {
            togglePauseResume()
            return
        }
        playTrack(track, queue: queue ?? filteredTracks)
    }

    func playTrack(_ track: IPodTrack, queue: [IPodTrack]? = nil) {
        stopPlayback()
        guard let url = track.fileURL, FileManager.default.fileExists(atPath: url.path) else {
            message = "Audio file is missing on the iPod."
            return
        }
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = playerBridge
            p.prepareToPlay()
            p.play()
            player = p
            if let queue, !queue.isEmpty {
                playbackQueue = queue
            } else if playbackQueue.isEmpty {
                playbackQueue = filteredTracks
            }
            playingTrackID = track.id
            isPaused = false
            playbackTime = 0
            playbackDuration = max(0.1, p.duration)
            playingTitle = track.title
            playingSubtitle = track.album.isEmpty ? track.artist : "\(track.artist) · \(track.album)"
            playingArtwork = albumArtwork[track.albumKey]
            requestArtwork(for: track)
            loadLyricsForCurrentTrack(track, url: url)
            startPlaybackTimer()
        } catch {
            message = "Could not play track: \(error.localizedDescription)"
        }
    }

    func toggleCatalogPreview(_ item: CatalogItem) {
        guard let previewURL = item.previewURL else { return }
        if playingCatalogID == item.id {
            togglePauseResume()
            return
        }
        stopPlayback()
        let playerItem = AVPlayerItem(url: previewURL)
        let av = AVPlayer(playerItem: playerItem)
        streamEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: playerItem, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stopPlayback() }
        }
        av.play()
        streamPlayer = av
        playingCatalogID = item.id
        isPaused = false
        playbackTime = 0
        playbackDuration = 30
        playingTitle = item.title
        playingSubtitle = "\(item.artist) · 30s Apple Music Preview"
        playingArtwork = item.artworkURL.flatMap { remoteArtwork[$0] }
        requestRemoteArtwork(for: item.artworkURL)
        startPlaybackTimer()
    }

    func togglePauseResume() {
        if let p = player {
            if p.isPlaying {
                p.pause()
                isPaused = true
            } else {
                p.play()
                isPaused = false
            }
        } else if let sp = streamPlayer {
            if isPaused {
                sp.play()
                isPaused = false
            } else {
                sp.pause()
                isPaused = true
            }
        }
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(playbackDuration, seconds))
        playbackTime = clamped
        if let p = player {
            p.currentTime = clamped
        } else if let sp = streamPlayer {
            sp.seek(to: CMTime(seconds: clamped, preferredTimescale: 600))
        }
    }

    var canPlayPreviousOrNext: Bool {
        playingTrackID != nil && playbackQueue.count > 1
    }

    func playNext(autoAdvance: Bool = false) {
        guard let currentID = playingTrackID, !playbackQueue.isEmpty else {
            if autoAdvance { stopPlayback() }
            return
        }
        guard let idx = playbackQueue.firstIndex(where: { $0.id == currentID }) else {
            if autoAdvance { stopPlayback() }
            return
        }
        let nextIdx = idx + 1
        if nextIdx < playbackQueue.count {
            playTrack(playbackQueue[nextIdx], queue: playbackQueue)
        } else if autoAdvance {
            stopPlayback()
        } else {
            playTrack(playbackQueue[0], queue: playbackQueue)
        }
    }

    func playPrevious() {
        if playbackTime > 3.0 {
            seek(to: 0)
            return
        }
        guard let currentID = playingTrackID,
              let idx = playbackQueue.firstIndex(where: { $0.id == currentID }),
              !playbackQueue.isEmpty else { return }
        let prevIdx = idx > 0 ? idx - 1 : playbackQueue.count - 1
        playTrack(playbackQueue[prevIdx], queue: playbackQueue)
    }

    func stopPlayback() {
        playbackTimer?.invalidate()
        playbackTimer = nil
        player?.stop()
        player = nil
        streamPlayer?.pause()
        streamPlayer = nil
        if let obs = streamEndObserver {
            NotificationCenter.default.removeObserver(obs)
            streamEndObserver = nil
        }
        playingTrackID = nil
        playingCatalogID = nil
        isPaused = false
        playbackTime = 0
        playbackDuration = 0
        playingTitle = ""
        playingSubtitle = ""
        playingArtwork = nil
        playingLyrics = ""
        showLyricsPopover = false
    }

    private func startPlaybackTimer() {
        playbackTimer?.invalidate()
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let p = self.player {
                    self.playbackTime = p.currentTime
                    if p.duration > 0 { self.playbackDuration = p.duration }
                } else if let sp = self.streamPlayer {
                    let sec = sp.currentTime().seconds
                    if sec.isFinite && sec >= 0 { self.playbackTime = sec }
                    if let d = sp.currentItem?.duration.seconds, d.isFinite && d > 0 {
                        self.playbackDuration = d
                    }
                }
            }
        }
    }

    private func loadLyricsForCurrentTrack(_ track: IPodTrack, url: URL) {
        if let cached = lyricsCache[track.id] {
            playingLyrics = cached
            return
        }
        playingLyrics = ""
        let tid = track.id
        Task {
            if let lyr = await Self.extractEmbeddedLyrics(from: url) {
                lyricsCache[tid] = lyr
                if playingTrackID == tid { playingLyrics = lyr }
            }
        }
    }

    // MARK: - On-Device Ratings, Tag Editor, Audiobook Mode, Sound Check & Pocket Lyrics

    func setTrackStars(_ track: IPodTrack, stars: Int) {
        setStars(stars, for: [track.id])
    }

    func setStars(_ stars: Int, for ids: Set<UInt32>) {
        guard !running, !ids.isEmpty, let vol = ipodVolume else { return }
        let newRating = UInt8(min(5, max(0, stars)) * 20)
        do {
            let count = try IPod.updateTracksMetadata(ids: ids, patch: IPodTrackMetadataPatch(rating: newRating), on: vol)
            reloadIPodData()
            if ids.count > 1 {
                infoBanner = "Updated rating to \(stars == 0 ? "none" : "\(stars)★") on \(count) song\(count == 1 ? "" : "s")."
            }
        } catch { message = error.localizedDescription }
    }

    func toggleAudiobookMode(for ids: Set<UInt32>) {
        guard !running, !ids.isEmpty, let vol = ipodVolume else { return }
        let targets = tracks.filter { ids.contains($0.id) }
        let enable = !targets.allSatisfy(\.isAudiobookMode)
        do {
            let patch = IPodTrackMetadataPatch(skipWhenShuffling: enable, rememberPosition: enable)
            let updated = try IPod.updateTracksMetadata(ids: ids, patch: patch, on: vol)
            reloadIPodData()
            infoBanner = enable
                ? "Enabled Audiobook Mode (bookmark + skip shuffle) on \(updated) track\(updated == 1 ? "" : "s")."
                : "Disabled Audiobook Mode on \(updated) track\(updated == 1 ? "" : "s")."
        } catch { message = error.localizedDescription }
    }

    func openTagEditor(for ids: Set<UInt32>) {
        let selected = tracks.filter { ids.contains($0.id) }
        guard let first = selected.first else { return }
        editingTrackIDs = ids
        if selected.count == 1 {
            editTitle = first.title
            editArtist = first.artist
            editAlbum = first.album
            editAlbumArtist = first.albumArtist
            editGenre = first.genre
            editComposer = first.composer
            editYear = first.year > 0 ? "\(first.year)" : ""
            editTrackNumber = first.trackNumber > 0 ? "\(first.trackNumber)" : ""
            editTotalTracks = first.totalTracks > 0 ? "\(first.totalTracks)" : ""
            editDiscNumber = first.discNumber > 0 ? "\(first.discNumber)" : ""
            editTotalDiscs = first.totalDiscs > 0 ? "\(first.totalDiscs)" : ""
            editStars = first.stars
            editCompilation = first.compilation
            editAudiobookMode = first.isAudiobookMode
        } else {
            func shared(_ keyPath: KeyPath<IPodTrack, String>) -> String {
                let firstVal = first[keyPath: keyPath]
                return selected.allSatisfy({ $0[keyPath: keyPath] == firstVal }) ? firstVal : ""
            }
            editTitle = ""
            editArtist = shared(\.artist)
            editAlbum = shared(\.album)
            editAlbumArtist = shared(\.albumArtist)
            editGenre = shared(\.genre)
            editComposer = shared(\.composer)
            let sameYear = selected.allSatisfy { $0.year == first.year }
            editYear = (sameYear && first.year > 0) ? "\(first.year)" : ""
            editTrackNumber = ""
            let sameTotal = selected.allSatisfy { $0.totalTracks == first.totalTracks }
            editTotalTracks = (sameTotal && first.totalTracks > 0) ? "\(first.totalTracks)" : ""
            let sameDisc = selected.allSatisfy { $0.discNumber == first.discNumber }
            editDiscNumber = (sameDisc && first.discNumber > 0) ? "\(first.discNumber)" : ""
            let sameTotalDiscs = selected.allSatisfy { $0.totalDiscs == first.totalDiscs }
            editTotalDiscs = (sameTotalDiscs && first.totalDiscs > 0) ? "\(first.totalDiscs)" : ""
            editStars = selected.allSatisfy({ $0.stars == first.stars }) ? first.stars : -1
            editCompilation = selected.allSatisfy({ $0.compilation == first.compilation }) ? first.compilation : nil
            editAudiobookMode = selected.allSatisfy({ $0.isAudiobookMode == first.isAudiobookMode }) ? first.isAudiobookMode : nil
        }
        showTagEditor = true
    }

    func saveTagEdits() {
        guard !running, !editingTrackIDs.isEmpty, let vol = ipodVolume else {
            showTagEditor = false
            return
        }
        let isSingle = editingTrackIDs.count == 1
        var patch = IPodTrackMetadataPatch()

        if isSingle {
            patch.title = editTitle
            patch.artist = editArtist
            patch.album = editAlbum
            patch.albumArtist = editAlbumArtist
            patch.genre = editGenre
            patch.composer = editComposer
            patch.year = UInt32(editYear.trimmingCharacters(in: .whitespaces)) ?? 0
            patch.trackNumber = UInt32(editTrackNumber.trimmingCharacters(in: .whitespaces)) ?? 0
            patch.totalTracks = UInt32(editTotalTracks.trimmingCharacters(in: .whitespaces)) ?? 0
            patch.discNumber = UInt32(editDiscNumber.trimmingCharacters(in: .whitespaces)) ?? 0
            patch.totalDiscs = UInt32(editTotalDiscs.trimmingCharacters(in: .whitespaces)) ?? 0
        } else {
            if !editArtist.trimmingCharacters(in: .whitespaces).isEmpty { patch.artist = editArtist }
            if !editAlbum.trimmingCharacters(in: .whitespaces).isEmpty { patch.album = editAlbum }
            if !editAlbumArtist.trimmingCharacters(in: .whitespaces).isEmpty { patch.albumArtist = editAlbumArtist }
            if !editGenre.trimmingCharacters(in: .whitespaces).isEmpty { patch.genre = editGenre }
            if !editComposer.trimmingCharacters(in: .whitespaces).isEmpty { patch.composer = editComposer }
            if let y = UInt32(editYear.trimmingCharacters(in: .whitespaces)) { patch.year = y }
            if let tt = UInt32(editTotalTracks.trimmingCharacters(in: .whitespaces)) { patch.totalTracks = tt }
            if let dn = UInt32(editDiscNumber.trimmingCharacters(in: .whitespaces)) { patch.discNumber = dn }
            if let td = UInt32(editTotalDiscs.trimmingCharacters(in: .whitespaces)) { patch.totalDiscs = td }
        }
        if editStars >= 0 { patch.rating = UInt8(min(5, editStars) * 20) }
        if let comp = editCompilation {
            patch.compilation = comp
        }
        if let ab = editAudiobookMode {
            patch.skipWhenShuffling = ab
            patch.rememberPosition = ab
        }

        do {
            let count = try IPod.updateTracksMetadata(ids: editingTrackIDs, patch: patch, on: vol)
            showTagEditor = false
            reloadIPodData()
            if let cur = playingTrack {
                playingTitle = cur.title
                playingSubtitle = cur.album.isEmpty ? cur.artist : "\(cur.artist) · \(cur.album)"
            }
            infoBanner = "Updated metadata on \(count) song\(count == 1 ? "" : "s")."
        } catch {
            message = error.localizedDescription
        }
    }

    func levelSoundCheckOnIPod(onlyMissing: Bool = true, subsetIDs: Set<UInt32>? = nil) {
        guard !running, let vol = ipodVolume else { return }
        guard let ffmpeg = Conversion.discover("ffmpeg") else {
            message = "FFmpeg is required for EBU R128 Sound Check loudness analysis."
            return
        }
        let candidates = tracks.filter { t in
            guard t.fileExists, t.fileURL != nil else { return false }
            if let subsetIDs { return subsetIDs.contains(t.id) }
            return onlyMissing ? t.soundCheck == 0 : true
        }
        guard !candidates.isEmpty else {
            infoBanner = "All tracks on \(vol.lastPathComponent) already have Sound Check leveling."
            return
        }
        running = true; stopping = false; message = ""
        Task {
            var measured = [UInt32: UInt32]()
            for (idx, track) in candidates.enumerated() {
                guard !stopping, let url = track.fileURL else { break }
                infoBanner = "Analyzing loudness (\(idx + 1)/\(candidates.count)) · \(track.title)"
                let worker = CommandRunner(); runner = worker
                if let sc = await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: url, runner: worker) {
                    measured[track.id] = sc
                }
            }
            if !stopping, !measured.isEmpty {
                do {
                    let applied = try await Task.detached(priority: .userInitiated) {
                        try IPod.applySoundCheck(measured, on: vol)
                    }.value
                    reloadIPodData()
                    infoBanner = "Applied Sound Check volume leveling to \(applied) track\(applied == 1 ? "" : "s") (enable Sound Check in iPod Settings)."
                } catch {
                    message = error.localizedDescription
                }
            } else if stopping {
                infoBanner = "Sound Check analysis cancelled."
            }
            runner = nil; running = false
        }
    }

    func exportPocketLyricsToNotes(for subset: [IPodTrack]? = nil) {
        guard !running, let vol = ipodVolume else { return }
        let candidates = subset ?? (selectedTrackIDs.isEmpty ? tracks : tracks.filter { selectedTrackIDs.contains($0.id) })
        guard !candidates.isEmpty else {
            message = "No tracks selected to export lyrics from."
            return
        }
        running = true; stopping = false; message = ""
        Task {
            var found = [(track: IPodTrack, lyrics: String)]()
            for (idx, t) in candidates.enumerated() {
                guard !stopping else { break }
                guard t.fileExists, let url = t.fileURL else { continue }
                infoBanner = "Reading embedded lyrics (\(idx + 1)/\(candidates.count)) · \(t.title)"
                if let cached = lyricsCache[t.id] {
                    found.append((t, cached))
                } else if let lyr = await Self.extractEmbeddedLyrics(from: url) {
                    lyricsCache[t.id] = lyr
                    found.append((t, lyr))
                }
            }
            if !stopping {
                if found.isEmpty {
                    infoBanner = ""
                    message = "No embedded lyrics were found in the selected track\(candidates.count == 1 ? "" : "s")."
                } else {
                    do {
                        let notesCreated = try IPod.exportPocketLyrics(found, on: vol)
                        notes = IPod.listNotes(on: vol)
                        infoBanner = "Saved \(notesCreated.count) Pocket Lyrics note\(notesCreated.count == 1 ? "" : "s") to /Notes/Lyrics on \(vol.lastPathComponent)."
                    } catch {
                        message = error.localizedDescription
                    }
                }
            }
            running = false
        }
    }

    // MARK: - Apple Music Catalog Search Actions

    func performCatalogSearch() {
        let query = catalogQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()
        guard !query.isEmpty else {
            catalogSearching = false
            catalogHasSearched = false
            catalogResults = []
            return
        }
        let entity = catalogEntity
        searchGeneration &+= 1
        let gen = searchGeneration
        catalogSearching = true
        message = ""
        searchTask = Task { [weak self] in
            defer {
                if let self, self.searchGeneration == gen {
                    self.catalogSearching = false
                }
            }
            do {
                let items = try await Task.detached(priority: .userInitiated) {
                    try await Gamdl.searchCatalog(term: query, entity: entity)
                }.value
                guard let self, self.searchGeneration == gen, !Task.isCancelled else { return }
                self.catalogHasSearched = true
                self.catalogResults = items
                for item in items.prefix(12) {
                    self.requestRemoteArtwork(for: item.artworkURL)
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.searchGeneration == gen, !Task.isCancelled else { return }
                self.catalogHasSearched = true
                self.message = error.localizedDescription
            }
        }
    }

    var hasUnsavedNoteChanges: Bool {
        if let id = selectedNoteID, let note = notes.first(where: { $0.id == id }) {
            return draftNoteTitle != note.name || draftNoteBody != note.content
        }
        return !draftNoteBody.isEmpty || (!draftNoteTitle.isEmpty && draftNoteTitle != "Untitled Note")
    }

    var isQueueActivelyRunning: Bool {
        running && jobs.contains { ["Downloading", "Inspecting", "Converting", "Syncing iPod"].contains($0.state) }
    }

    func requestSelectNote(_ id: String?) {
        guard id != selectedNoteID else { return }
        if hasUnsavedNoteChanges {
            pendingNoteSwitchTarget = .some(id)
        } else {
            applyNoteSelection(id)
        }
    }

    func requestNewNote() {
        if hasUnsavedNoteChanges {
            pendingNoteSwitchTarget = .some(nil)
        } else {
            applyNoteSelection(nil)
        }
    }

    func confirmDiscardNoteChanges() {
        guard let target = pendingNoteSwitchTarget else { return }
        pendingNoteSwitchTarget = nil
        applyNoteSelection(target)
    }

    private func applyNoteSelection(_ id: String?) {
        selectedNoteID = id
        if let id, let found = notes.first(where: { $0.id == id }) {
            draftNoteTitle = found.name
            draftNoteBody = found.content
        } else {
            draftNoteTitle = "Untitled Note"
            draftNoteBody = ""
        }
    }

    func cancelCatalogSearch() {
        searchGeneration &+= 1
        searchTask?.cancel()
        searchTask = nil
        catalogSearching = false
    }

    func persistQueue() {
        TransferQueueStore.save(jobs)
    }

    func reloadExternalQueueChanges() {
        let diskJobs = TransferQueueStore.load()
        if !running {
            jobs = diskJobs
        } else {
            let existingIDs = Set(jobs.map(\.id))
            let waitingSources = Set(jobs.filter { $0.state == "Waiting" }.map(\.source))
            for item in diskJobs where item.state == "Waiting" && !existingIDs.contains(item.id) && !waitingSources.contains(item.source) {
                jobs.append(item)
            }
        }
    }

    func removeJob(_ id: UUID) {
        jobs.removeAll { $0.id == id }
        persistQueue()
    }

    func clearCompletedJobs() {
        jobs.removeAll { $0.state == "Completed" }
        persistQueue()
    }

    var unpushedCompletedCount: Int {
        jobs.filter { $0.state == "Completed" && !$0.pushedToIPod && !$0.convertedFiles.isEmpty }.count
    }

    func queueJob(for item: CatalogItem) -> Job? {
        jobs.last { job in
            job.source == item.appleMusicURL || Gamdl.canonicalCatalogKey(for: job.source) == item.id
        }
    }

    func queueCatalogItem(_ item: CatalogItem, startImmediately: Bool, playlistName: String? = nil) {
        let label = item.kind == .album ? "\(item.title) — \(item.artist) (Album)" : "\(item.title) — \(item.artist)"
        let alreadyActive = jobs.contains { job in
            let sameItem = job.source == item.appleMusicURL || Gamdl.canonicalCatalogKey(for: job.source) == item.id
            guard sameItem else { return false }
            if ["Failed", "Cancelled"].contains(job.state) { return false }
            if job.state == "Completed" { return !overwrite && !startImmediately }
            return true
        }
        if !alreadyActive {
            jobs.append(Job(source: item.appleMusicURL, customTitle: label, targetPlaylist: playlistName))
            persistQueue()
        }
        if startImmediately && !running {
            addPane = .queue
            start()
        } else {
            infoBanner = "Saved '\(item.title)' in transfer queue."
        }
    }

    // MARK: - On-Device Apple Intelligence (AI DJ, Crate Digger & Liner Notes)

    func runAIDiscovery() {
        let prompt = aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !aiGenerating else { return }
        intelligenceState = IntelligenceBridge.availability()
        guard intelligenceState.isReady else {
            message = intelligenceState.statusText
            return
        }
        let entity = aiEntity
        let snapshotTracks = tracks
        let snapshotStats = stats
        let shouldAutoDownload = aiAutoDownload
        let plName = aiTargetPlaylist.trimmingCharacters(in: .whitespacesAndNewlines)

        aiGenerating = true
        message = ""
        aiPicks = []

        Task {
            defer { aiGenerating = false }
            do {
                let picks = try await IntelligenceBridge.suggestNewMusic(
                    prompt: prompt,
                    entity: entity,
                    existingTracks: snapshotTracks,
                    stats: snapshotStats,
                    maxResults: 5
                )
                aiPicks = picks
                for pick in picks {
                    requestRemoteArtwork(for: pick.catalogItem.artworkURL)
                }
                if shouldAutoDownload && !picks.isEmpty {
                    let targetPL = plName.isEmpty ? nil : plName
                    for pick in picks {
                        queueCatalogItem(pick.catalogItem, startImmediately: false, playlistName: targetPL)
                    }
                    if !running {
                        addPane = .queue
                        start()
                    }
                } else {
                    infoBanner = "Suggested \(picks.count) new \(entity == .album ? "album" : "song")\(picks.count == 1 ? "" : "s") tailored to your iPod."
                }
            } catch {
                message = error.localizedDescription
            }
        }
    }

    func downloadAllAIPicks() {
        guard !aiPicks.isEmpty else { return }
        let targetPL = aiTargetPlaylist.trimmingCharacters(in: .whitespacesAndNewlines)
        let plName = targetPL.isEmpty ? nil : targetPL
        for pick in aiPicks {
            queueCatalogItem(pick.catalogItem, startImmediately: false, playlistName: plName)
        }
        if !running {
            addPane = .queue
            start()
        }
    }

    func runCrateDiggerPlaylist() {
        let prompt = crateDiggerPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !aiGenerating, let vol = ipodVolume else { return }
        intelligenceState = IntelligenceBridge.availability()
        guard intelligenceState.isReady else {
            message = intelligenceState.statusText
            return
        }
        let snapshotTracks = tracks
        aiGenerating = true
        message = ""

        Task {
            defer { aiGenerating = false }
            do {
                let curated = try await IntelligenceBridge.curatePlaylistFromIPod(prompt: prompt, tracks: snapshotTracks)
                let newID = try IPod.upsertPlaylist(name: curated.playlistName, trackIDs: curated.trackIDs, on: vol)
                showCrateDiggerSheet = false
                crateDiggerPrompt = ""
                reloadIPodData()
                playlistSource = .ipod
                selectedPlaylistID = newID
                infoBanner = "Created playlist '\(curated.playlistName)' (\(curated.trackIDs.count) songs) on \(vol.lastPathComponent)."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    func generateAILinerNotes(subject: String, matchingTracks: [IPodTrack]) {
        guard !running, !aiGenerating, let vol = ipodVolume else { return }
        let cleanSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSubject.isEmpty else { return }
        intelligenceState = IntelligenceBridge.availability()
        guard intelligenceState.isReady else {
            message = intelligenceState.statusText
            return
        }
        aiGenerating = true
        message = ""
        infoBanner = "Writing 4G Liner Notes for '\(cleanSubject)'…"

        Task {
            defer { aiGenerating = false }
            do {
                let generated = try await IntelligenceBridge.generateAlbumLinerNote(subject: cleanSubject, matchingTracks: matchingTracks)
                let saved = try IPod.saveNote(title: generated.noteTitle, content: generated.content, on: vol)
                notes = IPod.listNotes(on: vol)
                selectedNoteID = saved.id
                draftNoteTitle = saved.name
                draftNoteBody = saved.content
                section = .notes
                infoBanner = "Saved Liner Notes '\(saved.name)' to /Notes on \(vol.lastPathComponent)."
            } catch {
                infoBanner = ""
                message = error.localizedDescription
            }
        }
    }

    // MARK: - Music.app Library, Playlists, Two-Way Ratings & Pinned Auto-Sync

    func reloadMusicAppPlaylists() {
        do {
            musicAppPlaylists = try MusicAppBridge.loadPlaylists(archiveRoot: output)
            if selectedMusicAppPlaylistID == nil || !musicAppPlaylists.contains(where: { $0.id == selectedMusicAppPlaylistID }) {
                selectedMusicAppPlaylistID = musicAppPlaylists.first?.id
            }
        } catch {
            message = "Could not load Music.app library: \(error.localizedDescription)"
        }
    }

    func isPinned(_ mpl: MusicAppPlaylist) -> Bool {
        pinnedPlaylists.contains { $0.source == .musicApp && $0.musicAppPersistentID == mpl.id }
    }

    func togglePin(_ mpl: MusicAppPlaylist) {
        if let idx = pinnedPlaylists.firstIndex(where: { $0.source == .musicApp && $0.musicAppPersistentID == mpl.id }) {
            pinnedPlaylists.remove(at: idx)
            infoBanner = "Unpinned '\(mpl.name)'."
        } else {
            pinnedPlaylists.append(PinnedPlaylist(
                id: "musicapp:\(mpl.id)",
                name: mpl.name,
                source: .musicApp,
                musicAppPersistentID: mpl.id,
                appleMusicURLString: nil,
                lastSyncedAt: nil
            ))
            infoBanner = "Pinned '\(mpl.name)' for auto-sync on iPod connect."
        }
    }

    func pinCurrentURLInputIfPlaylist() {
        guard let urls = try? Gamdl.parseURLs(urlInput), let first = urls.first(where: Gamdl.isPlaylistURL) else {
            message = "Paste an Apple Music playlist URL first to pin it."
            return
        }
        let id = "url:\(first.absoluteString)"
        guard !pinnedPlaylists.contains(where: { $0.id == id }) else {
            infoBanner = "That Apple Music playlist is already pinned."
            return
        }
        let label = first.pathComponents.dropLast().last.map { $0.replacingOccurrences(of: "-", with: " ").capitalized } ?? "Pinned Playlist"
        pinnedPlaylists.append(PinnedPlaylist(
            id: id,
            name: label,
            source: .appleMusicURL,
            musicAppPersistentID: nil,
            appleMusicURLString: first.absoluteString,
            lastSyncedAt: nil
        ))
        urlInput = ""
        infoBanner = "Pinned '\(label)' for auto-sync on iPod connect."
    }

    func removePinned(_ pin: PinnedPlaylist) {
        pinnedPlaylists.removeAll { $0.id == pin.id }
    }

    private func runConnectSyncPipeline() {
        guard !running, ipodVolume != nil else { return }
        let wantMusicBridge = autoSyncMusicApp
        let wantPinned = autoSyncPinnedOnConnect && !pinnedPlaylists.isEmpty
        guard wantMusicBridge || wantPinned else { return }

        if wantMusicBridge {
            syncWithMusicAppNow(silentIfUpToDate: true, chainPinnedPlaylists: wantPinned)
        } else if wantPinned {
            syncPinnedPlaylistsNow(silentIfUpToDate: true)
        }
    }

    func syncWithMusicAppNow(silentIfUpToDate: Bool = false, chainPinnedPlaylists: Bool = false) {
        guard !running, let vol = ipodVolume else { return }
        let archiveRoot = output
        let serial = deviceInfo?.serialNumber ?? IPod.deviceInfo(for: vol).serialNumber
        let freshDeltas = pendingClickWheelDeltas
        let token = SyncCancelToken()
        syncCancelToken = token

        running = true; stopping = false; message = ""; musicSyncActive = true; bannerProgress = nil
        if !silentIfUpToDate {
            infoBanner = "Scanning iPod and Music.app libraries…"
        }

        Task {
            do {
                let report = try await Task.detached(priority: .userInitiated) {
                    try MusicAppBridge.synchronizeWithMusicApp(
                        on: vol,
                        macArchiveRoot: archiveRoot,
                        serialNumber: serial,
                        freshClickWheelDeltas: freshDeltas,
                        isCancelled: { token.isCancelled }
                    ) { progress in
                        Task { @MainActor in
                            self.infoBanner = progress.message
                            self.bannerProgress = progress.fraction
                        }
                    }
                }.value

                pendingClickWheelDeltas.removeAll()
                lastMusicSyncDate = Date()
                bannerProgress = nil
                musicSyncActive = false
                syncCancelToken = nil
                running = false
                reloadIPodData()
                if playlistSource == .musicApp || !musicAppPlaylists.isEmpty {
                    musicAppPlaylists = (try? MusicAppBridge.loadPlaylists(archiveRoot: output)) ?? musicAppPlaylists
                }
                if report.hasChanges || !silentIfUpToDate {
                    infoBanner = report.summaryBanner
                }
                Telemetry.send(
                    "ClickWheel.MusicApp.synced",
                    parameters: ["hadChanges": report.hasChanges ? "true" : "false"]
                )
            } catch {
                let wasCancelled = error is CancellationError || stopping
                bannerProgress = nil
                musicSyncActive = false
                syncCancelToken = nil
                running = false
                reloadIPodData()
                if wasCancelled {
                    infoBanner = "Music.app sync cancelled. Progress so far was saved."
                } else if !silentIfUpToDate {
                    infoBanner = ""
                    message = error.localizedDescription
                }
            }

            if chainPinnedPlaylists, !stopping, !pinnedPlaylists.isEmpty {
                syncPinnedPlaylistsNow(silentIfUpToDate: true)
            }
        }
    }

    func pullRatingsFromMusicApp() {
        syncWithMusicAppNow(silentIfUpToDate: false)
    }

    func pushRatingsAndPlaysToMusicApp() {
        syncWithMusicAppNow(silentIfUpToDate: false)
    }

    func syncMusicAppPlaylist(_ mpl: MusicAppPlaylist) {
        guard !running, let vol = ipodVolume else {
            message = "Connect your iPod first."
            return
        }
        running = true; stopping = false; message = ""
        Task {
            do {
                let summary = try await performMusicAppPlaylistSync(mpl, on: vol)
                reloadIPodData()
                musicAppPlaylists = (try? MusicAppBridge.loadPlaylists(archiveRoot: output)) ?? musicAppPlaylists
                infoBanner = summary
            } catch {
                infoBanner = stopping ? "Music.app playlist sync cancelled." : ""
                if !stopping { message = error.localizedDescription }
            }
            runner = nil; running = false
        }
    }

    func syncPinnedPlaylistsNow(silentIfUpToDate: Bool = false) {
        guard !running, let vol = ipodVolume, !pinnedPlaylists.isEmpty else { return }
        running = true; stopping = false; message = ""
        Task {
            var syncedCount = 0
            let allMusicPlaylists = (try? MusicAppBridge.loadPlaylists(archiveRoot: output)) ?? []
            for idx in pinnedPlaylists.indices {
                guard !stopping else { break }
                let pin = pinnedPlaylists[idx]
                do {
                    switch pin.source {
                    case .musicApp:
                        if let mpl = allMusicPlaylists.first(where: { $0.id == pin.musicAppPersistentID }) {
                            let existingPL = playlists.first { !$0.isMaster && !$0.isSmart && $0.name.caseInsensitiveCompare(mpl.name) == .orderedSame }
                            let plan = MusicAppBridge.planPlaylistSync(musicTracks: mpl.tracks, existingIPodTracks: tracks, existingPlaylist: existingPL)
                            if plan.missingOffsets.isEmpty && !plan.needsOrderUpdate {
                                pinnedPlaylists[idx].lastSyncedAt = Date()
                                continue
                            }
                            _ = try await performMusicAppPlaylistSync(mpl, on: vol)
                            reloadIPodData()
                            pinnedPlaylists[idx].lastSyncedAt = Date()
                            syncedCount += 1
                        }
                    case .appleMusicURL:
                        if let urlStr = pin.appleMusicURLString {
                            _ = try await AgentBridge.downloadAndSync(
                                inputs: [urlStr],
                                entity: .album,
                                preset: preset,
                                outputRoot: output,
                                volumeURL: vol,
                                pushToIPod: true,
                                playlistName: pin.name,
                                soundCheck: autoSoundCheck,
                                overwrite: false
                            ) { status in
                                Task { @MainActor in self.infoBanner = "Pinned '\(pin.name)' · \(status)" }
                            }
                            reloadIPodData()
                            pinnedPlaylists[idx].lastSyncedAt = Date()
                            syncedCount += 1
                        }
                    }
                } catch {
                    if !stopping { message = error.localizedDescription }
                }
            }
            runner = nil; running = false
            if syncedCount > 0 {
                infoBanner = "Synced \(syncedCount) pinned playlist\(syncedCount == 1 ? "" : "s") to \(vol.lastPathComponent)."
            } else if !silentIfUpToDate && message.isEmpty {
                infoBanner = "All pinned playlists on \(vol.lastPathComponent) are already up to date."
            }
        }
    }

    private func performMusicAppPlaylistSync(_ mpl: MusicAppPlaylist, on vol: URL) async throws -> String {
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else {
            throw NSError(domain: "ClickWheel", code: 1, userInfo: [NSLocalizedDescriptionKey: "FFmpeg and ffprobe are required."])
        }
        let currentLib = try IPod.loadLibrary(from: vol)
        let existingPL = currentLib.playlists.first { !$0.isMaster && !$0.isSmart && $0.name.caseInsensitiveCompare(mpl.name) == .orderedSame }
        let plan = MusicAppBridge.planPlaylistSync(
            musicTracks: mpl.tracks,
            existingIPodTracks: currentLib.tracks,
            existingPlaylist: existingPL
        )

        var resolvedByOffset = plan.existingTrackIDByOffset
        let wantSC = autoSoundCheck
        let chosenPreset = preset
        let outRoot = output

        if !plan.missingOffsets.isEmpty {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("gd-musicapp-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let needsCloud = plan.missingOffsets.contains { !mpl.tracks[$0].isLocalDRMFree }
            let gamdl = needsCloud ? Gamdl.discover() : nil
            if needsCloud && gamdl == nil {
                throw NSError(domain: "ClickWheel", code: 2, userInfo: [NSLocalizedDescriptionKey: "Playlist '\(mpl.name)' contains Apple Music cloud tracks; install gamdl ('pipx install gamdl') to download them."])
            }

            var stagedItems = [(offset: Int, url: URL, info: MediaInfo)]()

            for (step, offset) in plan.missingOffsets.enumerated() {
                guard !stopping else { throw CancellationError() }
                let mTrack = mpl.tracks[offset]
                infoBanner = "Preparing '\(mpl.name)' (\(step + 1)/\(plan.missingOffsets.count)) · \(mTrack.title)"

                let sourceFile: URL
                if let localURL = mTrack.localFileURL {
                    sourceFile = localURL
                } else {
                    let matches = try await Gamdl.searchCatalog(term: mTrack.catalogSearchTerm, entity: .song, limit: 4)
                    guard let best = matches.first, let gamdl else { continue }
                    let dlStage = tempDir.appendingPathComponent("dl-\(offset)")
                    try FileManager.default.createDirectory(at: dlStage, withIntermediateDirectories: true)
                    let worker = CommandRunner(); runner = worker
                    let dlRes = try await worker.run(
                        gamdl,
                        Gamdl.arguments(url: best.appleMusicURL, outputDir: dlStage, preset: chosenPreset, overwrite: true, savePlaylist: false),
                        environment: Gamdl.environment()
                    )
                    guard dlRes.status == 0, let firstDownloaded = Gamdl.downloadedFiles(in: dlStage).first else { continue }
                    sourceFile = firstDownloaded
                }

                let worker = CommandRunner(); runner = worker
                let probed = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", sourceFile.path])
                guard probed.status == 0, var info = try? MediaInfo.parse(probed.stdout) else { continue }

                let readyURL: URL
                if info.isIPodCompatible && mTrack.isLocalDRMFree {
                    readyURL = sourceFile
                    if wantSC && info.soundCheck == 0 {
                        info.soundCheck = await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: readyURL, runner: worker) ?? 0
                    }
                } else {
                    let target = mTrack.isLocalDRMFree
                        ? tempDir.appendingPathComponent("conv-\(offset).m4a")
                        : Conversion.destination(root: outRoot, source: sourceFile, info: info)
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if !FileManager.default.fileExists(atPath: target.path) {
                        let conv = try await worker.run(ffmpeg, Conversion.arguments(source: sourceFile, output: target, preset: .ipod, info: info, overwrite: true))
                        guard conv.status == 0 else { continue }
                    }
                    let reProbed = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", target.path])
                    if reProbed.status == 0, let parsedInfo = try? MediaInfo.parse(reProbed.stdout) {
                        info = parsedInfo
                    }
                    if wantSC && info.soundCheck == 0 {
                        info.soundCheck = await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: target, runner: worker) ?? 0
                    }
                    readyURL = target
                }
                stagedItems.append((offset, readyURL, info))
            }

            if !stagedItems.isEmpty {
                let filesToPush = stagedItems.map { ($0.url, $0.info) }
                let pushed = try await syncTracksToIPodWithIDs(filesToPush, volume: vol, overwrite: overwrite) { done, total, title in
                    Task { @MainActor in self.infoBanner = "Pushing '\(mpl.name)' (\(done)/\(total)) · \(title)" }
                }
                for (i, item) in stagedItems.enumerated() where pushed.trackIDs.indices.contains(i) {
                    resolvedByOffset[item.offset] = pushed.trackIDs[i]
                }
            }
        }

        let orderedTrackIDs = (0..<mpl.tracks.count).compactMap { resolvedByOffset[$0] }
        guard !orderedTrackIDs.isEmpty else {
            throw NSError(domain: "ClickWheel", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not resolve playable tracks for playlist '\(mpl.name)'."])
        }
        let plID = try IPod.upsertPlaylist(name: mpl.name, trackIDs: orderedTrackIDs, on: vol)
        selectedPlaylistID = plID
        return "Synced Music.app playlist '\(mpl.name)' (\(orderedTrackIDs.count)/\(mpl.tracks.count) tracks) to \(vol.lastPathComponent)."
    }

    // MARK: - Library & Playlist Actions (Extract, Delete, Import M3U)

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
        alert.messageText = "Remove \(ids.count) offline song\(ids.count == 1 ? "" : "s") from \(vol.lastPathComponent)?"
        alert.informativeText = "This frees up space on your iPod while keeping the songs in your Apple Music library."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove from iPod")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        if let playing = playingTrackID, ids.contains(playing) { stopPlayback() }
        do {
            let serial = deviceInfo?.serialNumber ?? ""
            let count = try IPod.deleteTracks(ids: ids, from: vol, deleteFiles: true)
            MusicAppBridge.purgeDeletedIPodTracksFromLedger(ids: ids, serialNumber: serial, volumeURL: vol)
            selectedTrackIDs.subtract(ids)
            reloadIPodData()
            infoBanner = "Removed \(count) offline song\(count == 1 ? "" : "s") from \(vol.lastPathComponent) (kept in Apple Music)."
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

    func importM3UPlaylist() {
        guard !running, let vol = ipodVolume else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Select an .m3u or .m3u8 playlist file to push & create on \(vol.lastPathComponent)"
        guard panel.runModal() == .OK, let m3uURL = panel.url else { return }
        guard let parsed = Gamdl.parseM3UFile(at: m3uURL) else {
            message = "No readable audio entries were found in '\(m3uURL.lastPathComponent)'."
            return
        }
        let existingFiles = parsed.trackURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existingFiles.isEmpty else {
            message = "Audio files referenced by '\(parsed.name)' could not be found on disk."
            return
        }
        pushURLsToIPod(existingFiles, volume: vol, playlistName: parsed.name)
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
                    guard !stopping else { throw CancellationError() }
                    infoBanner = "Inspecting orphan \(i + 1)/\(currentHealth.orphanedFiles.count) · \(url.lastPathComponent)"
                    let worker = CommandRunner(); runner = worker
                    let res = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", url.path])
                    if res.status == 0, let info = try? MediaInfo.parse(res.stdout) {
                        orphanInfos.append((url, info))
                    }
                }
                guard !stopping else { throw CancellationError() }
                let result = try await Task.detached(priority: .userInitiated) {
                    try IPod.repairDatabase(on: vol, orphanInfos: orphanInfos)
                }.value
                reloadIPodData()
                infoBanner = "Repair complete: \(result.recoveredOrphans) orphan\(result.recoveredOrphans == 1 ? "" : "s") recovered, \(result.prunedDead) dead pruned, \(currentHealth.unlinkedAlbumTracks) album link\(currentHealth.unlinkedAlbumTracks == 1 ? "" : "s") fixed."
            } catch {
                if error is CancellationError || stopping {
                    infoBanner = "Database repair cancelled."
                } else {
                    infoBanner = ""
                    message = error.localizedDescription
                }
            }
            runner = nil; running = false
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
                let worker = CommandRunner(); runner = worker
                let res = try? await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", url.path])
                if let out = res?.stdout, res?.status == 0, let info = try? MediaInfo.parse(out), !info.isIPodCompatible {
                    bad.append(t.id)
                }
            }
            if stopping {
                infoBanner = "Compatibility audit cancelled."
            } else {
                incompatibleTrackIDs = bad
                auditedCompatibility = true
                infoBanner = bad.isEmpty
                    ? "All \(snapshotTracks.count) tracks are 4th-gen hardware compatible."
                    : "Found \(bad.count) track\(bad.count == 1 ? "" : "s") needing 16-bit / 44.1 kHz conversion."
            }
            runner = nil; running = false
        }
    }

    func fixIncompatibleTracksOnIPod() {
        guard !running, let vol = ipodVolume, !incompatibleTrackIDs.isEmpty else { return }
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else {
            message = "FFmpeg and ffprobe are required."
            return
        }
        let targets = tracks.filter { incompatibleTrackIDs.contains($0.id) }
        let wantSC = autoSoundCheck
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("clickwheel-fix-\(UUID().uuidString)")
        running = true; stopping = false; message = ""
        Task {
            defer { try? FileManager.default.removeItem(at: tempDir) }
            do {
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                var fixed = [(url: URL, info: MediaInfo)]()
                for (i, t) in targets.enumerated() {
                    guard !stopping, let src = t.fileURL else { throw CancellationError() }
                    infoBanner = "Transcoding \(i + 1)/\(targets.count) to 16-bit / 44.1 kHz ALAC · \(t.title)"
                    let probeWorker = CommandRunner(); runner = probeWorker
                    let probeRes = try await probeWorker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", src.path])
                    let srcInfo = try MediaInfo.parse(probeRes.stdout)
                    let staged = tempDir.appendingPathComponent("\(t.id).m4a")
                    let worker = CommandRunner(); runner = worker
                    let conv = try await worker.run(ffmpeg, Conversion.arguments(source: src, output: staged, preset: .ipod, info: srcInfo, overwrite: true))
                    guard conv.status == 0 else { throw failure(conv.stderr) }
                    let reProbeWorker = CommandRunner(); runner = reProbeWorker
                    let newProbe = try await reProbeWorker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", staged.path])
                    var newInfo = try MediaInfo.parse(newProbe.stdout)
                    if wantSC && newInfo.soundCheck == 0 {
                        newInfo.soundCheck = await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: staged, runner: reProbeWorker) ?? 0
                    }
                    fixed.append((staged, newInfo))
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

    func openSnapshotsFolder() {
        guard let vol = ipodVolume, let folder = IPod.backupsDirectoryURL(on: vol) else { return }
        NSWorkspace.shared.open(folder)
    }

    func deleteSnapshotNow(_ snapshot: IPodBackupSnapshot) {
        guard !running, let vol = ipodVolume, !snapshot.isInitialBackup else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete snapshot '\(snapshot.name)'?"
        alert.informativeText = "This backup file will be permanently removed from your iPod."
        let deleteBtn = alert.addButton(withTitle: "Delete")
        deleteBtn.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try IPod.deleteSnapshot(snapshot, on: vol)
            reloadIPodData()
            infoBanner = "Deleted snapshot '\(snapshot.name)'."
        } catch {
            message = error.localizedDescription
        }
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
            _ = try? IPod.createSnapshotIfChanged(on: vol, label: "pre-restore")
            try IPod.restoreSnapshot(snapshot, on: vol)
            reloadIPodData()
            Telemetry.send("ClickWheel.Snapshot.restored")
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

    func insertSongLinkInDraft(_ track: IPodTrack) {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let qSong = track.title.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let snippet = "<a href=\"ipod:music?song=\(qSong)\">▶ \(track.title) — \(track.artist)</a>"
        if draftNoteBody.isEmpty {
            draftNoteBody = snippet
        } else {
            draftNoteBody += "\n" + snippet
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
        let unpushedIndices = jobs.indices.filter {
            jobs[$0].state == "Completed" && !jobs[$0].pushedToIPod && jobs[$0].convertedFiles.contains(where: { FileManager.default.fileExists(atPath: $0.path) })
        }
        let targetIndices = !unpushedIndices.isEmpty ? unpushedIndices : jobs.indices.filter {
            jobs[$0].state == "Completed" && jobs[$0].convertedFiles.contains(where: { FileManager.default.fileExists(atPath: $0.path) })
        }
        guard !targetIndices.isEmpty else { message = "No completed tracks available to push."; return }

        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else {
            message = "FFmpeg and ffprobe are required. Install FFmpeg with Homebrew, then try again."; return
        }
        let allowOverwrite = overwrite
        let wantSC = autoSoundCheck
        running = true; stopping = false; message = ""
        Task {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("clickwheel-ipod-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tempDir) }
            do {
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                var totalAdded = 0, totalSkipped = 0, totalOverwritten = 0, finalSongCount = 0

                for (step, jobIdx) in targetIndices.enumerated() {
                    guard !stopping else { throw CancellationError() }
                    let validFiles = jobs[jobIdx].convertedFiles.filter { FileManager.default.fileExists(atPath: $0.path) }
                    guard !validFiles.isEmpty else { continue }
                    infoBanner = "Pushing queued item \(step + 1)/\(targetIndices.count) · \(jobs[jobIdx].label)"

                    var prepared = [(url: URL, info: MediaInfo)]()
                    for (fIdx, file) in validFiles.enumerated() {
                        let worker = CommandRunner(); runner = worker
                        let res = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", file.path])
                        guard res.status == 0 else { continue }
                        var info = try MediaInfo.parse(res.stdout)
                        if info.isIPodCompatible {
                            if wantSC && info.soundCheck == 0 {
                                info.soundCheck = await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: file, runner: worker) ?? 0
                            }
                            prepared.append((file, info))
                        } else {
                            let staged = tempDir.appendingPathComponent("\(jobIdx)-\(fIdx).m4a")
                            let conv = try await worker.run(ffmpeg, Conversion.arguments(source: file, output: staged, preset: .ipod, info: info, overwrite: true))
                            guard conv.status == 0 else { continue }
                            let reProbed = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", staged.path])
                            var convertedInfo = (reProbed.status == 0 ? try? MediaInfo.parse(reProbed.stdout) : nil) ?? info
                            if wantSC && convertedInfo.soundCheck == 0 {
                                convertedInfo.soundCheck = await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: staged, runner: worker) ?? 0
                            }
                            prepared.append((staged, convertedInfo))
                        }
                    }

                    guard !prepared.isEmpty else { continue }
                    let synced = try await syncTracksToIPodWithIDs(prepared, volume: vol, overwrite: allowOverwrite) { _, _, _ in }
                    if let plName = jobs[jobIdx].targetPlaylist, !plName.isEmpty, !synced.trackIDs.isEmpty {
                        let lib = try? IPod.loadLibrary(from: vol)
                        let existing = lib?.playlists.first { !$0.isMaster && !$0.isSmart && $0.name.caseInsensitiveCompare(plName) == .orderedSame }
                        var merged = existing?.trackIDs ?? []
                        for tid in synced.trackIDs where !merged.contains(tid) { merged.append(tid) }
                        _ = try? IPod.upsertPlaylist(name: plName, trackIDs: merged, on: vol)
                    }
                    jobs[jobIdx].pushedToIPod = true
                    jobs[jobIdx].status = formatIPodSummary(volumeName: vol.lastPathComponent, result: synced.result)
                    totalAdded += synced.result.added
                    totalOverwritten += synced.result.overwritten
                    totalSkipped += synced.result.skipped
                    finalSongCount = synced.result.totalTracks
                }

                persistQueue()
                reloadIPodData()
                let agg = IPodSyncResult(added: totalAdded, overwritten: totalOverwritten, skipped: totalSkipped, totalTracks: finalSongCount)
                infoBanner = formatIPodSummary(volumeName: vol.lastPathComponent, result: agg)
                if autoSyncMusicApp {
                    let archiveRoot = output
                    let serial = deviceInfo?.serialNumber ?? ""
                    let token = SyncCancelToken()
                    syncCancelToken = token
                    musicSyncActive = true
                    bannerProgress = nil
                    let report = try? await Task.detached(priority: .utility) {
                        try MusicAppBridge.synchronizeWithMusicApp(
                            on: vol,
                            macArchiveRoot: archiveRoot,
                            serialNumber: serial,
                            isCancelled: { token.isCancelled }
                        ) { progress in
                            Task { @MainActor in
                                self.infoBanner = progress.message
                                self.bannerProgress = progress.fraction
                            }
                        }
                    }.value
                    if report != nil { lastMusicSyncDate = Date() }
                    musicSyncActive = false
                    bannerProgress = nil
                    syncCancelToken = nil
                    reloadIPodData()
                }
            } catch {
                infoBanner = stopping ? "iPod transfer cancelled." : ""
                if !stopping { message = error.localizedDescription }
            }
            runner = nil; running = false
        }
    }

    private func pushURLsToIPod(_ files: [URL], volume vol: URL, playlistName: String? = nil) {
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else {
            message = "FFmpeg and ffprobe are required. Install FFmpeg with Homebrew, then try again."; return
        }
        let allowOverwrite = overwrite
        let wantSC = autoSoundCheck
        running = true; stopping = false; message = ""; infoBanner = "Preparing \(files.count) track\(files.count == 1 ? "" : "s") for \(vol.lastPathComponent)…"
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("clickwheel-ipod-\(UUID().uuidString)")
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
                    var info = try MediaInfo.parse(res.stdout)
                    if info.isIPodCompatible {
                        if wantSC && info.soundCheck == 0 {
                            info.soundCheck = await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: file, runner: worker) ?? 0
                        }
                        prepared.append((file, info))
                    } else {
                        infoBanner = "Converting \(i + 1)/\(files.count) to 16-bit / 44.1 kHz ALAC · \(file.lastPathComponent)"
                        let staged = tempDir.appendingPathComponent("\(i).m4a")
                        let conv = try await worker.run(ffmpeg, Conversion.arguments(source: file, output: staged, preset: .ipod, info: info, overwrite: true))
                        guard conv.status == 0 else { throw failure(conv.stderr) }
                        let reProbed = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", staged.path])
                        var convertedInfo = (reProbed.status == 0 ? try? MediaInfo.parse(reProbed.stdout) : nil) ?? info
                        if wantSC && convertedInfo.soundCheck == 0 {
                            convertedInfo.soundCheck = await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: staged, runner: worker) ?? 0
                        }
                        prepared.append((staged, convertedInfo))
                    }
                }
                let synced = try await syncTracksToIPodWithIDs(prepared, volume: vol, overwrite: allowOverwrite) { done, total, title in
                    Task { @MainActor in self.infoBanner = "Pushing to \(vol.lastPathComponent) (\(done)/\(total)) · \(title)" }
                }
                if let playlistName, !synced.trackIDs.isEmpty {
                    let plID = try IPod.upsertPlaylist(name: playlistName, trackIDs: synced.trackIDs, on: vol)
                    reloadIPodData()
                    selectedPlaylistID = plID
                    infoBanner = "\(formatIPodSummary(volumeName: vol.lastPathComponent, result: synced.result)) Synced playlist '\(playlistName)'."
                } else {
                    reloadIPodData()
                    infoBanner = formatIPodSummary(volumeName: vol.lastPathComponent, result: synced.result)
                }
                if autoSyncMusicApp {
                    let archiveRoot = output
                    let serial = deviceInfo?.serialNumber ?? ""
                    let token = SyncCancelToken()
                    syncCancelToken = token
                    musicSyncActive = true
                    bannerProgress = nil
                    let report = try? await Task.detached(priority: .utility) {
                        try MusicAppBridge.synchronizeWithMusicApp(
                            on: vol,
                            macArchiveRoot: archiveRoot,
                            serialNumber: serial,
                            isCancelled: { token.isCancelled }
                        ) { progress in
                            Task { @MainActor in
                                self.infoBanner = progress.message
                                self.bannerProgress = progress.fraction
                            }
                        }
                    }.value
                    if report != nil { lastMusicSyncDate = Date() }
                    musicSyncActive = false
                    bannerProgress = nil
                    syncCancelToken = nil
                    reloadIPodData()
                }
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
        try await syncTracksToIPodWithIDs(items, volume: volume, overwrite: overwrite, progress: progress).result
    }

    private nonisolated func syncTracksToIPodWithIDs(
        _ items: [(url: URL, info: MediaInfo)],
        volume: URL,
        overwrite: Bool,
        progress: @escaping @Sendable (Int, Int, String) -> Void
    ) async throws -> (result: IPodSyncResult, trackIDs: [UInt32]) {
        try await Task.detached(priority: .userInitiated) {
            try IPod.pushWithTrackIDs(files: items, to: volume, overwrite: overwrite, progress: progress)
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
            persistQueue()
            section = .addMusic
            addPane = .queue
        }
    }

    func addURL() {
        do {
            for url in try Gamdl.parseURLs(urlInput) where !jobs.contains(where: { $0.source == url && $0.state == "Waiting" }) {
                jobs.append(Job(source: url))
            }
            persistQueue()
            urlInput = ""; message = ""
            addPane = .queue
        } catch { message = error.localizedDescription }
    }

    func handleDeepLink(_ url: URL) {
        guard let action = AgentBridge.parseDeepLink(url) else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        switch action {
        case .startQueue:
            reloadExternalQueueChanges()
            section = .addMusic
            addPane = .queue
            if !running && jobs.contains(where: { $0.state == "Waiting" }) {
                start()
            }

        case .search(let query, let entity):
            section = .addMusic
            addPane = .search
            catalogEntity = entity
            catalogQuery = query
            performCatalogSearch()

        case .enqueue(let urls, let queries, let entity, let playlistName, let autostart):
            section = .addMusic
            addPane = .queue
            for u in urls where !jobs.contains(where: { $0.source == u && $0.state == "Waiting" }) {
                jobs.append(Job(source: u, targetPlaylist: playlistName))
            }
            persistQueue()
            if queries.isEmpty {
                if autostart && !running && jobs.contains(where: { $0.state == "Waiting" }) {
                    start()
                }
            } else {
                infoBanner = "Resolving \(queries.count) catalog recommendation\(queries.count == 1 ? "" : "s")…"
                Task {
                    var resolvedCount = 0
                    for q in queries {
                        if let best = (try? await Gamdl.searchCatalog(term: q, entity: entity, limit: 3))?.first {
                            if !jobs.contains(where: { $0.source == best.appleMusicURL && $0.state == "Waiting" }) {
                                let label = best.kind == .album ? "\(best.title) — \(best.artist) (Album)" : "\(best.title) — \(best.artist)"
                                jobs.append(Job(source: best.appleMusicURL, customTitle: label, targetPlaylist: playlistName))
                                resolvedCount += 1
                            }
                        }
                    }
                    persistQueue()
                    if resolvedCount > 0 {
                        infoBanner = "Saved \(resolvedCount) recommended item\(resolvedCount == 1 ? "" : "s") in transfer queue."
                    } else if urls.isEmpty {
                        message = "No Apple Music catalog matches found for: \(queries.joined(separator: ", "))"
                    }
                    if autostart && !running && jobs.contains(where: { $0.state == "Waiting" }) {
                        start()
                    }
                }
            }
        }
    }

    func chooseGamdlVirtualEnvironment() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "Select the virtual environment folder containing bin/gamdl."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard Gamdl.executable(in: url) != nil else {
            message = "That folder does not contain an executable bin/gamdl."
            return
        }
        UserDefaults(suiteName: "local.clickwheel.app")?.set(url.path, forKey: Gamdl.virtualEnvironmentKey)
        infoBanner = "Gamdl environment set to \(url.path)"
        message = ""
    }

    func resetGamdlVirtualEnvironment() {
        UserDefaults(suiteName: "local.clickwheel.app")?.removeObject(forKey: Gamdl.virtualEnvironmentKey)
        infoBanner = "Saved gamdl environment cleared."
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

    func cancel() { stopping = true; syncCancelToken?.cancel(); runner?.cancel() }

    func retry() {
        for i in jobs.indices where ["Failed", "Cancelled"].contains(jobs[i].state) {
            jobs[i].state = "Waiting"; jobs[i].progress = nil; jobs[i].status = ""; jobs[i].detail = ""
        }
        persistQueue()
    }

    func start() {
        guard !running else { return }
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else {
            message = "FFmpeg and ffprobe are required. Install FFmpeg with Homebrew, then try again."; return
        }
        let needsGamdl = jobs.contains { $0.state == "Waiting" && !$0.source.isFileURL }
        let gamdl = needsGamdl ? Gamdl.discover() : nil
        if needsGamdl && gamdl == nil {
            message = "Gamdl is required for Apple Music URLs. Install it with 'pipx install gamdl', then try again."; return
        }
        let targetIPod = pushToIPod ? ipodVolume : nil
        if pushToIPod && targetIPod == nil {
            message = "Connect your iPod or turn off 'Push to iPod' before starting."; return
        }
        running = true; stopping = false; message = ""; infoBanner = ""
        let chosenPreset = preset, root = output, allowOverwrite = overwrite, wantSC = autoSoundCheck
        Task {
            while !stopping, let index = jobs.firstIndex(where: { $0.state == "Waiting" }) {
                var stagingDir: URL?
                var temporary: URL?
                do {
                    let sources: [URL]
                    var discoveredM3Us = [ParsedM3UPlaylist]()
                    if jobs[index].source.isFileURL {
                        sources = [jobs[index].source]
                    } else {
                        jobs[index].state = "Downloading"
                        jobs[index].progress = nil
                        jobs[index].status = "Starting Gamdl…"
                        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                        let stage = root.appendingPathComponent(".clickwheel-gamdl-\(UUID().uuidString)")
                        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
                        stagingDir = stage
                        let tracker = GamdlProgressTracker()
                        let dl = CommandRunner(); runner = dl
                        let downloaded = try await dl.run(
                            gamdl!,
                            Gamdl.arguments(url: jobs[index].source, outputDir: stage, preset: chosenPreset, overwrite: allowOverwrite),
                            environment: Gamdl.environment()
                        ) { chunk in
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
                            throw NSError(domain: "ClickWheel", code: 2, userInfo: [NSLocalizedDescriptionKey: Gamdl.errorMessage(stdout: downloaded.stdout, stderr: downloaded.stderr)])
                        }
                        sources = Gamdl.downloadedFiles(in: stage)
                        discoveredM3Us = Gamdl.discoveredPlaylists(in: stage)
                        guard !sources.isEmpty else {
                            throw NSError(domain: "ClickWheel", code: 2, userInfo: [NSLocalizedDescriptionKey: "Gamdl finished without producing audio files."])
                        }
                    }

                    var outputs = [URL]()
                    var convertedInfos = [(url: URL, info: MediaInfo)]()
                    var sourceIndexByPath = [String: Int]()
                    var reusedExisting = 0

                    for (offset, file) in sources.enumerated() {
                        sourceIndexByPath[file.standardizedFileURL.path.lowercased()] = offset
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
                            var existingInfo = (existingProbe.status == 0 ? try? MediaInfo.parse(existingProbe.stdout) : nil) ?? info
                            if wantSC && existingInfo.soundCheck == 0 && targetIPod != nil {
                                existingInfo.soundCheck = await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: target, runner: worker) ?? 0
                            }
                            convertedInfos.append((target, existingInfo))
                            jobs[index].progress = Double(offset + 1) / Double(sources.count)
                            continue
                        }
                        let staging = target.deletingLastPathComponent().appendingPathComponent(".clickwheel-\(UUID().uuidString).m4a"); temporary = staging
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
                        var finalInfo = (finalProbe.status == 0 ? try? MediaInfo.parse(finalProbe.stdout) : nil) ?? info
                        if wantSC && finalInfo.soundCheck == 0 && targetIPod != nil {
                            finalInfo.soundCheck = await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: target, runner: worker) ?? 0
                        }
                        convertedInfos.append((target, finalInfo))
                        jobs[index].progress = (base + 1) / total
                    }

                    jobs[index].convertedFiles = outputs
                    jobs[index].output = outputs.count == 1 ? outputs[0] : outputs.first?.deletingLastPathComponent()

                    if autoSyncMusicApp && !convertedInfos.isEmpty {
                        let itemsForMusic = convertedInfos
                        _ = try? await Task.detached(priority: .utility) {
                            try MusicAppBridge.importFilesIntoMusicApp(itemsForMusic)
                        }.value
                    }

                    if let vol = targetIPod {
                        jobs[index].state = "Syncing iPod"
                        let synced = try await syncTracksToIPodWithIDs(convertedInfos, volume: vol, overwrite: allowOverwrite) { done, total, title in
                            Task { @MainActor in
                                self.jobs[index].progress = total > 0 ? Double(done) / Double(total) : nil
                                self.jobs[index].status = "Pushing to \(vol.lastPathComponent) (\(done)/\(total)) · \(title)"
                            }
                        }

                        var syncedPlaylistNames = [String]()
                        if let explicitPL = jobs[index].targetPlaylist, !explicitPL.isEmpty, !synced.trackIDs.isEmpty {
                            let lib = try? IPod.loadLibrary(from: vol)
                            let existing = lib?.playlists.first { !$0.isMaster && !$0.isSmart && $0.name.caseInsensitiveCompare(explicitPL) == .orderedSame }
                            var merged = existing?.trackIDs ?? []
                            for tid in synced.trackIDs where !merged.contains(tid) { merged.append(tid) }
                            _ = try? IPod.upsertPlaylist(name: explicitPL, trackIDs: merged, on: vol)
                            syncedPlaylistNames.append(explicitPL)
                        }
                        for m3u in discoveredM3Us {
                            let orderedIDs = m3u.trackURLs.compactMap { url -> UInt32? in
                                guard let idx = sourceIndexByPath[url.standardizedFileURL.path.lowercased()],
                                      synced.trackIDs.indices.contains(idx) else { return nil }
                                return synced.trackIDs[idx]
                            }
                            if !orderedIDs.isEmpty {
                                _ = try? IPod.upsertPlaylist(name: m3u.name, trackIDs: orderedIDs, on: vol)
                                syncedPlaylistNames.append(m3u.name)
                            }
                        }
                        if discoveredM3Us.isEmpty && Gamdl.isPlaylistURL(jobs[index].source) && !synced.trackIDs.isEmpty {
                            let fallbackName = jobs[index].source.pathComponents
                                .dropLast()
                                .last
                                .map { $0.replacingOccurrences(of: "-", with: " ").capitalized } ?? "Apple Music Playlist"
                            _ = try? IPod.upsertPlaylist(name: fallbackName, trackIDs: synced.trackIDs, on: vol)
                            syncedPlaylistNames.append(fallbackName)
                        }

                        reloadIPodData()
                        jobs[index].pushedToIPod = true
                        let baseSummary = formatIPodSummary(volumeName: vol.lastPathComponent, result: synced.result)
                        if !syncedPlaylistNames.isEmpty {
                            jobs[index].status = "\(baseSummary) Playlist: \(syncedPlaylistNames.joined(separator: ", "))"
                        } else {
                            jobs[index].status = baseSummary
                        }
                    } else if reusedExisting == outputs.count {
                        jobs[index].pushedToIPod = false
                        jobs[index].status = "Already downloaded (enable 'Overwrite existing files' to replace)"
                    } else if reusedExisting > 0 {
                        jobs[index].pushedToIPod = false
                        jobs[index].status = "\(outputs.count - reusedExisting) converted, \(reusedExisting) already existed"
                    } else {
                        jobs[index].pushedToIPod = false
                        jobs[index].status = outputs.count > 1 ? "\(outputs.count) tracks ready on Mac" : "Ready on Mac (connect iPod to push)"
                    }
                    jobs[index].progress = 1
                    jobs[index].state = "Completed"
                    persistQueue()
                } catch {
                    jobs[index].progress = nil
                    jobs[index].status = ""
                    jobs[index].state = stopping ? "Cancelled" : "Failed"
                    jobs[index].detail = stopping ? "Cancelled. Existing files were preserved." : error.localizedDescription
                    persistQueue()
                }
                if let temporary { try? FileManager.default.removeItem(at: temporary) }
                if let stagingDir { try? FileManager.default.removeItem(at: stagingDir) }
            }
            if let vol = targetIPod, autoSyncMusicApp, !stopping {
                let archiveRoot = root
                let serial = deviceInfo?.serialNumber ?? ""
                let token = SyncCancelToken()
                syncCancelToken = token
                musicSyncActive = true
                bannerProgress = nil
                let report = try? await Task.detached(priority: .utility) {
                    try MusicAppBridge.synchronizeWithMusicApp(
                        on: vol,
                        macArchiveRoot: archiveRoot,
                        serialNumber: serial,
                        isCancelled: { token.isCancelled }
                    ) { progress in
                        Task { @MainActor in
                            self.infoBanner = progress.message
                            self.bannerProgress = progress.fraction
                        }
                    }
                }.value
                if report != nil { lastMusicSyncDate = Date() }
                musicSyncActive = false
                bannerProgress = nil
                syncCancelToken = nil
                reloadIPodData()
            }
            runner = nil; running = false
            if notifications && !stopping {
                let content = UNMutableNotificationContent(); content.title = "ClickWheel queue finished"
                content.body = "\(jobs.filter { $0.state == "Completed" }.count) completed · \(jobs.filter { $0.state == "Failed" }.count) failed"
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            }
        }
    }

    private func failure(_ text: String) -> NSError {
        NSError(domain: "ClickWheel", code: 1, userInfo: [NSLocalizedDescriptionKey: text.isEmpty ? "The audio tool exited unsuccessfully. Check that the input is readable, unprotected audio." : text + "\nUse a readable DRM-free source file; ClickWheel cannot unlock protected audio."])
    }

    // MARK: - Over-the-Air Updates (GitHub Releases)

    func checkForUpdates(silent: Bool = false) {
        guard !checkingForUpdates && !installingUpdate else { return }
        checkingForUpdates = true
        if !silent {
            message = ""
            infoBanner = "Checking for ClickWheel updates…"
        }
        Task { [weak self] in
            defer { self?.checkingForUpdates = false }
            do {
                let manifest = try await Updater.fetchLatestManifest()
                guard let self else { return }
                let current = Updater.currentVersionAndBuild()
                if Updater.isNewer(
                    remoteVersion: manifest.version,
                    remoteBuild: manifest.build,
                    currentVersion: current.version,
                    currentBuild: current.build
                ) {
                    let dismissed = UserDefaults.standard.string(forKey: "dismissedUpdateVersion")
                    if !silent || dismissed != UpdateManifest.cleanVersion(manifest.version) {
                        self.availableUpdate = manifest
                        if !silent { self.infoBanner = "" }
                    }
                } else if !silent {
                    self.availableUpdate = nil
                    self.infoBanner = "ClickWheel \(current.version) is up to date."
                }
            } catch {
                guard let self else { return }
                if !silent {
                    self.infoBanner = ""
                    self.message = "Could not check for updates: \(error.localizedDescription)"
                }
            }
        }
    }

    func dismissAvailableUpdate() {
        if let v = availableUpdate?.version {
            UserDefaults.standard.set(UpdateManifest.cleanVersion(v), forKey: "dismissedUpdateVersion")
        }
        availableUpdate = nil
    }

    func openAvailableUpdateReleaseNotes() {
        guard let urlStr = availableUpdate?.releaseNotesURL, let url = URL(string: urlStr) else { return }
        NSWorkspace.shared.open(url)
    }

    func installAvailableUpdate() {
        guard let manifest = availableUpdate, !running, !installingUpdate else { return }
        let targetBundle = Bundle.main.bundleURL
        guard Updater.canSelfReplace(bundleURL: targetBundle) else {
            if let fallback = URL(string: manifest.releaseNotesURL) ?? URL(string: manifest.downloadURL) {
                NSWorkspace.shared.open(fallback)
            }
            infoBanner = "Opened ClickWheel \(UpdateManifest.cleanVersion(manifest.version)) release. Move ClickWheel.app to /Applications for 1-click OTA updates."
            return
        }

        running = true
        installingUpdate = true
        Telemetry.send("ClickWheel.Update.installed", parameters: ["targetVersion": manifest.version])
        message = ""
        bannerProgress = 0
        infoBanner = "Downloading ClickWheel \(UpdateManifest.cleanVersion(manifest.version))…"

        Task { [weak self] in
            do {
                let stagedApp = try await Updater.downloadAndPrepareUpdate(manifest: manifest) { status, fraction in
                    Task { @MainActor in
                        self?.infoBanner = status
                        self?.bannerProgress = fraction
                    }
                }
                await MainActor.run {
                    self?.infoBanner = "Installing ClickWheel \(UpdateManifest.cleanVersion(manifest.version)) and restarting…"
                    self?.bannerProgress = 1.0
                }
                try Updater.launchSwapScript(stagedAppURL: stagedApp, targetAppURL: targetBundle)
                NSApplication.shared.terminate(nil)
            } catch {
                guard let self else { return }
                self.running = false
                self.installingUpdate = false
                self.bannerProgress = nil
                self.infoBanner = ""
                self.message = "Update failed: \(error.localizedDescription)"
            }
        }
    }

    func enableNotifications() {
        Task {
            do { notifications = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
            catch { message = error.localizedDescription }
        }
    }
}
