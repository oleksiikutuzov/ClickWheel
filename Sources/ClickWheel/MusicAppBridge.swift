import Foundation
import IOKit
import IOKit.ps
import iTunesLibrary

struct IPodPowerStatus: Equatable, Sendable {
    var batteryPercent: Int?
    var isCharging: Bool
    var usbCurrentMa: Int?

    var summaryLabel: String {
        if let pct = batteryPercent {
            return isCharging ? "\(pct)% · Charging" : "\(pct)% Battery"
        }
        if let ma = usbCurrentMa, ma > 0 {
            return ma >= 500 ? "USB Charging · \(ma) mA" : "USB Low Power · \(ma) mA"
        }
        return isCharging ? "USB Charging" : "USB Connected"
    }

    var detailNote: String {
        if batteryPercent != nil {
            return summaryLabel
        }
        if let ma = usbCurrentMa, ma > 0 {
            return "\(summaryLabel) (4G stock firmware does not report % over USB)"
        }
        return "Charging over USB (stock Mass Storage firmware does not report battery %)"
    }

    var symbolName: String {
        if let pct = batteryPercent {
            if isCharging { return "battery.100percent.bolt" }
            return pct < 25 ? "battery.25percent" : "battery.75percent"
        }
        if let ma = usbCurrentMa, ma > 0, ma < 500 {
            return "exclamationmark.triangle.fill"
        }
        return "bolt.fill"
    }
}

struct MusicAppTrack: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var genre: String
    var year: Int
    var trackNumber: Int
    var rating: Int
    var playCount: Int
    var localFileURL: URL?
    var skipCount: Int = 0
    var lastPlayedDate: Date? = nil

    var stars: Int { min(5, max(0, rating / 20)) }
    var isLocalDRMFree: Bool { localFileURL != nil }
    var dedupKey: String { Self.makeDedupKey(artist: artist, album: album, title: title) }
    var looseKey: String { Self.makeLooseKey(artist: artist, title: title) }
    var catalogSearchTerm: String {
        [artist, title, album]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func makeDedupKey(artist: String, album: String, title: String) -> String {
        let a = artist.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let al = album.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let t = title.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(a)|\(al)|\(t)"
    }

    static func makeLooseKey(artist: String, title: String) -> String {
        let a = artist.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let t = title.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(a)|\(t)"
    }
}

struct MusicAppPlaylist: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var tracks: [MusicAppTrack]

    var localCount: Int { tracks.filter(\.isLocalDRMFree).count }
    var cloudCount: Int { tracks.count - localCount }
}

enum PinnedPlaylistSource: String, Codable, Equatable, Sendable {
    case musicApp
    case appleMusicURL
}

struct PinnedPlaylist: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var name: String
    var source: PinnedPlaylistSource
    var musicAppPersistentID: String?
    var appleMusicURLString: String?
    var lastSyncedAt: Date?
}

struct PlaylistSyncPlan: Equatable, Sendable {
    var existingTrackIDByOffset: [Int: UInt32]
    var missingOffsets: [Int]
    var needsOrderUpdate: Bool
}

// MARK: - Lossless Two-Way Sync Ledger & Diff Models

struct SyncedTrackBaseline: Codable, Equatable, Sendable {
    var ipodTrackID: UInt32
    var dedupKey: String
    var musicPersistentID: String?
    var ipodPlayCount: UInt32
    var ipodSkipCount: UInt32
    var ipodLastPlayedMac: UInt32
    var ipodRating: UInt8
}

struct MusicDeviceLedger: Codable, Equatable, Sendable {
    var tracksByKey: [String: SyncedTrackBaseline] = [:]
    var lastSyncedAt: Date?

    static func key(for trackID: UInt32) -> String { "id:\(trackID)" }

    func baseline(for track: IPodTrack) -> SyncedTrackBaseline? {
        if let byID = tracksByKey[Self.key(for: track.id)] {
            return byID
        }
        let dKey = MusicAppTrack.makeDedupKey(artist: track.artist, album: track.album, title: track.title)
        return tracksByKey.values.first { $0.dedupKey == dKey }
    }

    mutating func removeTracks(ids: Set<UInt32>) {
        for tid in ids {
            tracksByKey.removeValue(forKey: Self.key(for: tid))
        }
    }
}

enum ClickWheelStorage {
    static func appSupportDirectory(baseAppSupport: URL? = nil) -> URL {
        let base = baseAppSupport
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("ClickWheel", isDirectory: true)
    }

    static func migrateLegacyFileIfNeeded(named filename: String, baseAppSupport: URL? = nil) -> URL {
        let fm = FileManager.default
        let base = baseAppSupport
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let targetDir = base.appendingPathComponent("ClickWheel", isDirectory: true)
        let target = targetDir.appendingPathComponent(filename)
        let legacy = base.appendingPathComponent("GrooveDock", isDirectory: true).appendingPathComponent(filename)
        if !fm.fileExists(atPath: target.path), fm.fileExists(atPath: legacy.path) {
            try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            try? fm.copyItem(at: legacy, to: target)
        }
        return target
    }

    static func defaultMusicArchiveRoot(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        savedOutputPath: String? = UserDefaults.standard.string(forKey: "output")
    ) -> URL {
        if let saved = savedOutputPath, !saved.isEmpty {
            return URL(fileURLWithPath: saved)
        }
        let legacy = home.appendingPathComponent("Music/GrooveDock")
        if FileManager.default.fileExists(atPath: legacy.path) {
            return legacy
        }
        return home.appendingPathComponent("Music/ClickWheel")
    }
}

struct MusicSyncLedger: Codable, Equatable, Sendable {
    var devices: [String: MusicDeviceLedger] = [:]

    static func defaultLedgerFileURL() -> URL {
        ClickWheelStorage.migrateLegacyFileIfNeeded(named: "music-sync-ledger.json")
    }

    static func load(from fileURL: URL = defaultLedgerFileURL()) -> MusicSyncLedger {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(MusicSyncLedger.self, from: data) else {
            return MusicSyncLedger()
        }
        return decoded
    }

    func save(to fileURL: URL = defaultLedgerFileURL()) {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(self)
            try data.write(to: fileURL, options: .atomic)
        } catch {}
    }
}

struct IPodTrackToImport: Equatable, Sendable {
    var track: IPodTrack
    var initialPlayCount: Int
    var initialSkipCount: Int
    var lastPlayedDate: Date?
    var rating: Int
    var markFavorited: Bool
}

struct MusicTrackMutation: Equatable, Sendable {
    var ipodTrackID: UInt32
    var persistentIDHex: String
    var newPlayCount: Int?
    var newSkipCount: Int?
    var newPlayedDate: Date?
    var newRating: Int?
    var markFavorited: Bool
}

struct IPodPlaylistMirrorItem: Equatable, Sendable {
    var name: String
    var orderedIPodTrackIDs: [UInt32]
}

struct MirrorTrackSpec: Equatable, Sendable {
    var ipodTrackID: UInt32
    var persistentIDHex: String?
    var title: String
    var artist: String
    var sourcePlaylistName: String? = nil
}

struct PlaylistMirrorSummary: Equatable, Sendable {
    var name: String
    var requestedTracks: Int
    var addedTracks: Int
    var alreadyPresentTracks: Int
    var failedTracks: Int
    var errors: [String]
}

struct PlaylistMirrorExecutionResult: Equatable, Sendable {
    var playlists: [PlaylistMirrorSummary]

    var playlistsMirrored: Int {
        playlists.filter { $0.addedTracks > 0 }.count
    }

    var tracksAdded: Int {
        playlists.reduce(0) { $0 + $1.addedTracks }
    }

    var tracksFailed: Int {
        playlists.reduce(0) { $0 + $1.failedTracks }
    }

    var errors: [String] {
        playlists.flatMap(\.errors)
    }
}

struct MusicLibraryDiffPlan: Equatable, Sendable {
    var tracksToDeleteFromIPod: [IPodTrack]
    var tracksToImportIntoMusicApp: [IPodTrackToImport]
    var musicAppMutations: [MusicTrackMutation]
    var ipodTelemetryPatches: [UInt32: IPodTrackTelemetryPatch]
    var playlistsToMirrorToMusicApp: [IPodPlaylistMirrorItem]
    var convergedBaselinesByTrackID: [UInt32: SyncedTrackBaseline]
}

struct MusicBridgeProgress: Equatable, Sendable {
    var message: String
    var fraction: Double?

    static func clampedFraction(completed: Int, total: Int) -> Double {
        guard total > 0 else { return 1.0 }
        return min(1.0, max(0.0, Double(completed) / Double(total)))
    }
}

struct MusicBridgeSyncReport: Equatable, Sendable {
    var importedToMusicApp: Int = 0
    var removedFromIPod: Int = 0
    var musicPlaysAdded: Int = 0
    var musicRatingsUpdated: Int = 0
    var ipodTracksUpdated: Int = 0
    var playlistsMirrored: Int = 0
    var playlistTracksAdded: Int = 0
    var playlistTracksFailed: Int = 0
    var playlistErrors: [String] = []

    var hasChanges: Bool {
        importedToMusicApp > 0
            || removedFromIPod > 0
            || musicPlaysAdded > 0
            || musicRatingsUpdated > 0
            || ipodTracksUpdated > 0
            || playlistsMirrored > 0
            || playlistTracksAdded > 0
            || playlistTracksFailed > 0
    }

    var summaryBanner: String {
        var parts = [String]()
        if importedToMusicApp > 0 { parts.append("+\(importedToMusicApp) added to Music.app") }
        if removedFromIPod > 0 { parts.append("\(removedFromIPod) removed from iPod") }
        if musicPlaysAdded > 0 { parts.append("+\(musicPlaysAdded) Click Wheel play\(musicPlaysAdded == 1 ? "" : "s") synced") }
        if musicRatingsUpdated > 0 { parts.append("\(musicRatingsUpdated) rating\(musicRatingsUpdated == 1 ? "" : "s") updated") }
        if playlistsMirrored > 0 {
            parts.append("\(playlistsMirrored) playlist\(playlistsMirrored == 1 ? "" : "s") mirrored (+\(playlistTracksAdded) track\(playlistTracksAdded == 1 ? "" : "s"))")
        }
        if playlistTracksFailed > 0 {
            parts.append("\(playlistTracksFailed) playlist track\(playlistTracksFailed == 1 ? "" : "s") failed")
        }
        if ipodTracksUpdated > 0 && parts.isEmpty { parts.append("\(ipodTracksUpdated) iPod track\(ipodTracksUpdated == 1 ? "" : "s") updated from Music.app") }
        return parts.isEmpty ? "iPod and Music.app are completely in sync." : "Apple Music Bridge: " + parts.joined(separator: " · ") + "."
    }
}

enum MusicAppBridge {
    private static let appleVendorID = 0x05AC
    private static let drmProtectedExtensions: Set<String> = ["m4p", "movpkg"]
    private static let supportedLocalExtensions: Set<String> = ["m4a", "mp3", "aac", "wav", "flac", "aif", "aiff"]
    private static let trackPrefixRegex = try? NSRegularExpression(pattern: #"^(?:\d{1,2}-)?\d{1,3}(?:\s*-\s*|\s+)"#)

    struct LocalArchiveIndex: Sendable {
        var exact: [String: URL] = [:]
        var loose: [String: URL] = [:]

        func match(artist: String, albumArtist: String, album: String, title: String) -> URL? {
            if !albumArtist.isEmpty {
                let k = MusicAppBridge.archiveExactKey(artist: albumArtist, album: album, title: title)
                if let url = exact[k] { return url }
            }
            let artistExact = MusicAppBridge.archiveExactKey(artist: artist, album: album, title: title)
            if let url = exact[artistExact] { return url }

            if !albumArtist.isEmpty {
                let k = MusicAppBridge.archiveLooseKey(artist: albumArtist, title: title)
                if let url = loose[k] { return url }
            }
            let artistLoose = MusicAppBridge.archiveLooseKey(artist: artist, title: title)
            return loose[artistLoose]
        }

        func match(for track: MusicAppTrack) -> URL? {
            match(artist: track.artist, albumArtist: track.albumArtist, album: track.album, title: track.title)
        }
    }

    static func archiveExactKey(artist: String, album: String, title: String) -> String {
        MusicAppTrack.makeDedupKey(
            artist: Conversion.component(artist.precomposedStringWithCanonicalMapping),
            album: Conversion.component(album.precomposedStringWithCanonicalMapping),
            title: Conversion.component(title.precomposedStringWithCanonicalMapping)
        )
    }

    static func archiveLooseKey(artist: String, title: String) -> String {
        MusicAppTrack.makeLooseKey(
            artist: Conversion.component(artist.precomposedStringWithCanonicalMapping),
            title: Conversion.component(title.precomposedStringWithCanonicalMapping)
        )
    }

    static func stripTrackNumberPrefix(_ stem: String) -> String {
        let trimmed = stem.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = trackPrefixRegex else { return trimmed }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, range: range),
              let swiftRange = Range(match.range, in: trimmed) else {
            return trimmed
        }
        let remainder = trimmed[swiftRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return remainder.isEmpty ? trimmed : remainder
    }

    static func indexLocalArchive(at archiveRoot: URL?) -> LocalArchiveIndex {
        guard let root = archiveRoot else { return LocalArchiveIndex() }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            return LocalArchiveIndex()
        }
        var index = LocalArchiveIndex()
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return index
        }

        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let ext = url.pathExtension.lowercased()
            guard supportedLocalExtensions.contains(ext) else { continue }

            let albumDir = url.deletingLastPathComponent().lastPathComponent
            let artistDir = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            let rawStem = url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
            let strippedStem = stripTrackNumberPrefix(rawStem)

            let candidates = strippedStem == rawStem ? [rawStem] : [rawStem, strippedStem]
            for candidate in candidates {
                let exactKey = archiveExactKey(artist: artistDir, album: albumDir, title: candidate)
                if index.exact[exactKey] == nil { index.exact[exactKey] = url }
                let looseKey = archiveLooseKey(artist: artistDir, title: candidate)
                if index.loose[looseKey] == nil { index.loose[looseKey] = url }
            }
        }
        return index
    }

    static func deviceKey(serialNumber: String, volumeURL: URL) -> String {
        let clean = serialNumber.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return clean.isEmpty ? "vol:\(volumeURL.lastPathComponent.lowercased())" : "sn:\(clean)"
    }

    static func purgeDeletedIPodTracksFromLedger(
        ids: Set<UInt32>,
        serialNumber: String,
        volumeURL: URL,
        ledgerURL: URL = MusicSyncLedger.defaultLedgerFileURL()
    ) {
        guard !ids.isEmpty else { return }
        var ledger = MusicSyncLedger.load(from: ledgerURL)
        let dKey = deviceKey(serialNumber: serialNumber, volumeURL: volumeURL)
        guard var dev = ledger.devices[dKey] else { return }
        dev.removeTracks(ids: ids)
        ledger.devices[dKey] = dev
        ledger.save(to: ledgerURL)
    }

    // MARK: - IOKit Battery & USB Charging Telemetry

    static func readIPodPowerStatus(serialNumber: String = "") -> IPodPowerStatus? {
        let cleanSerial = serialNumber.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 1. Check IOPMPowerSource for devices exposing a battery percentage (HID / iAP devices)
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for src in list {
                guard let desc = IOPSGetPowerSourceDescription(blob, src)?.takeUnretainedValue() as? [String: Any] else { continue }
                let type = (desc[kIOPSTypeKey as String] as? String ?? "").lowercased()
                if type.contains("internalbattery") { continue }
                let name = (desc[kIOPSNameKey as String] as? String ?? "").lowercased()
                let hwSerial = (desc[kIOPSHardwareSerialNumberKey as String] as? String ?? "").lowercased()
                if name.contains("ipod") || (!cleanSerial.isEmpty && hwSerial.contains(cleanSerial)) {
                    let cur = desc[kIOPSCurrentCapacityKey as String] as? Int
                    let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int ?? 100
                    let pct = cur.map { maxCap > 0 ? Int(round(Double($0) / Double(maxCap) * 100.0)) : $0 }
                    let charging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? true
                    return IPodPowerStatus(batteryPercent: pct, isCharging: charging, usbCurrentMa: nil)
                }
            }
        }

        // 2. Check IOUSBHostDevice for Classic USB Mass Storage iPods (bus charging current in mA)
        for className in ["IOUSBHostDevice", "IOUSBDevice"] {
            var iter: io_iterator_t = 0
            guard IOServiceGetMatchingServices(mach_port_t(MACH_PORT_NULL), IOServiceMatching(className), &iter) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iter) }

            var service = IOIteratorNext(iter)
            while service != 0 {
                defer {
                    IOObjectRelease(service)
                    service = IOIteratorNext(iter)
                }
                var cfProps: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(service, &cfProps, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let props = cfProps?.takeRetainedValue() as? [String: Any] else { continue }

                let vendor = (props["idVendor"] as? NSNumber)?.intValue ?? 0
                let product = ((props["USB Product Name"] as? String) ?? (props["kUSBProductString"] as? String) ?? "").lowercased()
                let usbSerial = ((props["USB Serial Number"] as? String) ?? (props["kUSBSerialNumberString"] as? String) ?? "").lowercased()

                let matchesIPod = (vendor == appleVendorID && product.contains("ipod"))
                    || (!cleanSerial.isEmpty && usbSerial.contains(cleanSerial))
                guard matchesIPod else { continue }

                var currentMa: Int?
                if let reqMa = (props["UsbPower"] as? NSNumber)?.intValue, reqMa > 0 {
                    currentMa = reqMa
                } else if let avail = (props["Current Available"] as? NSNumber)?.intValue, avail > 0 {
                    currentMa = avail
                } else if let bMax = (props["bMaxPower"] as? NSNumber)?.intValue, bMax > 0 {
                    currentMa = bMax <= 250 ? bMax * 2 : bMax
                }
                return IPodPowerStatus(
                    batteryPercent: nil,
                    isCharging: (currentMa ?? 500) >= 500,
                    usbCurrentMa: currentMa
                )
            }
        }

        return IPodPowerStatus(batteryPercent: nil, isCharging: true, usbCurrentMa: nil)
    }

    // MARK: - Music.app Library & Playlists Reader (ITLibrary)

    private static func openITLibrary() throws -> ITLibrary {
        do {
            return try ITLibrary(apiVersion: "1.1")
        } catch let err as NSError {
            if err.domain == NSCocoaErrorDomain && (err.code == 4097 || err.code == 4099) {
                throw NSError(
                    domain: "ClickWheel",
                    code: 5,
                    userInfo: [
                        NSLocalizedDescriptionKey: "Music.app library access was blocked by macOS Privacy. Allow ClickWheel in System Settings → Privacy & Security → Media & Apple Music, then click Reload."
                    ]
                )
            }
            throw err
        }
    }

    static func loadPlaylists(archiveRoot: URL? = nil) throws -> [MusicAppPlaylist] {
        let lib = try openITLibrary()
        let archiveIndex = indexLocalArchive(at: archiveRoot)
        return extractPlaylists(from: lib, archiveIndex: archiveIndex)
    }

    static func loadAllTracks() throws -> [MusicAppTrack] {
        let lib = try openITLibrary()
        return lib.allMediaItems.compactMap { mapMediaItem($0) }
    }

    private static func extractPlaylists(from lib: ITLibrary, archiveIndex: LocalArchiveIndex = LocalArchiveIndex()) -> [MusicAppPlaylist] {
        var result = [MusicAppPlaylist]()
        for pl in lib.allPlaylists {
            guard !pl.isMaster,
                  pl.isVisible,
                  pl.distinguishedKind != .kindMusic,
                  !pl.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let songs = pl.items.compactMap { mapMediaItem($0, archiveIndex: archiveIndex) }
            guard !songs.isEmpty else { continue }
            let hexID = String(format: "%016llX", pl.persistentID.uint64Value)
            result.append(MusicAppPlaylist(id: hexID, name: pl.name, tracks: songs))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func mapMediaItem(_ item: ITLibMediaItem, archiveIndex: LocalArchiveIndex = LocalArchiveIndex()) -> MusicAppTrack? {
        guard item.mediaKind == .kindSong else { return nil }
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let artist = (item.artist?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let album = (item.album.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let albumArtist = (item.album.albumArtist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let genre = item.genre.trimmingCharacters(in: .whitespacesAndNewlines)
        let hexID = String(format: "%016llX", item.persistentID.uint64Value)
        let resolvedArtist = artist.isEmpty ? "Unknown Artist" : artist
        let resolvedAlbum = album.isEmpty ? "Unknown Album" : album

        var validLocalURL: URL?
        if item.locationType == .file, let loc = item.location {
            let ext = loc.pathExtension.lowercased()
            if !drmProtectedExtensions.contains(ext), FileManager.default.fileExists(atPath: loc.path) {
                validLocalURL = loc
            }
        }
        if validLocalURL == nil {
            validLocalURL = archiveIndex.match(
                artist: resolvedArtist,
                albumArtist: albumArtist,
                album: resolvedAlbum,
                title: title
            )
        }

        return MusicAppTrack(
            id: hexID,
            title: title,
            artist: resolvedArtist,
            album: resolvedAlbum,
            albumArtist: albumArtist,
            genre: genre,
            year: item.year,
            trackNumber: item.trackNumber,
            rating: item.isRatingComputed ? 0 : item.rating,
            playCount: item.playCount,
            localFileURL: validLocalURL,
            skipCount: item.skipCount,
            lastPlayedDate: item.lastPlayedDate
        )
    }

    // MARK: - Playlist Diffing (Incremental Sync for Pinned & Music.app Playlists)

    static func planPlaylistSync(
        musicTracks: [MusicAppTrack],
        existingIPodTracks: [IPodTrack],
        existingPlaylist: IPodPlaylist?
    ) -> PlaylistSyncPlan {
        var exactLookup = [String: UInt32]()
        var looseLookup = [String: UInt32]()
        for t in existingIPodTracks {
            let exact = MusicAppTrack.makeDedupKey(artist: t.artist, album: t.album, title: t.title)
            let loose = MusicAppTrack.makeLooseKey(artist: t.artist, title: t.title)
            if exactLookup[exact] == nil { exactLookup[exact] = t.id }
            if looseLookup[loose] == nil { looseLookup[loose] = t.id }
        }

        var byOffset = [Int: UInt32]()
        var missing = [Int]()
        var targetOrder = [UInt32]()

        for (idx, mTrack) in musicTracks.enumerated() {
            if let tid = exactLookup[mTrack.dedupKey] ?? looseLookup[mTrack.looseKey] {
                byOffset[idx] = tid
                targetOrder.append(tid)
            } else {
                missing.append(idx)
            }
        }

        let needsOrder: Bool
        if !missing.isEmpty {
            needsOrder = true
        } else if let existingPlaylist {
            needsOrder = existingPlaylist.trackIDs != targetOrder
        } else {
            needsOrder = !targetOrder.isEmpty
        }

        return PlaylistSyncPlan(
            existingTrackIDByOffset: byOffset,
            missingOffsets: missing,
            needsOrderUpdate: needsOrder
        )
    }

    // MARK: - Pure Lossless Full-Library Sync Planner (iPod <-> Music.app)

    static func planFullLibrarySync(
        ipodTracks: [IPodTrack],
        ipodPlaylists: [IPodPlaylist],
        musicTracks: [MusicAppTrack],
        musicPlaylists: [MusicAppPlaylist],
        deviceLedger: MusicDeviceLedger,
        freshClickWheelDeltas: [UInt32: IPodClickWheelDelta] = [:]
    ) -> MusicLibraryDiffPlan {
        var musicByID = [String: MusicAppTrack]()
        var musicByExact = [String: MusicAppTrack]()
        var musicByLoose = [String: MusicAppTrack]()

        for m in musicTracks {
            musicByID[m.id] = m
            if let prev = musicByExact[m.dedupKey] {
                if m.playCount > prev.playCount || (m.stars > prev.stars) {
                    musicByExact[m.dedupKey] = m
                }
            } else {
                musicByExact[m.dedupKey] = m
            }
            if musicByLoose[m.looseKey] == nil {
                musicByLoose[m.looseKey] = m
            }
        }

        var toDeleteFromIPod = [IPodTrack]()
        var toImportIntoMusic = [IPodTrackToImport]()
        var musicMutations = [MusicTrackMutation]()
        var ipodPatches = [UInt32: IPodTrackTelemetryPatch]()
        var convergedBaselines = [UInt32: SyncedTrackBaseline]()
        var survivingIPodTrackIDs = Set<UInt32>()

        let canEnforceLibraryDeletions = !musicTracks.isEmpty

        for t in ipodTracks {
            let exact = MusicAppTrack.makeDedupKey(artist: t.artist, album: t.album, title: t.title)
            let loose = MusicAppTrack.makeLooseKey(artist: t.artist, title: t.title)
            let baseline = deviceLedger.baseline(for: t)

            let matchedMusic: MusicAppTrack? = {
                if let pid = baseline?.musicPersistentID, let found = musicByID[pid] {
                    return found
                }
                return musicByExact[exact] ?? musicByLoose[loose]
            }()

            guard let matched = matchedMusic else {
                // Not in Music.app: distinguish "deleted from Music.app" vs "not yet imported into Music.app"
                if canEnforceLibraryDeletions, let pid = baseline?.musicPersistentID, !pid.isEmpty {
                    toDeleteFromIPod.append(t)
                } else if t.fileExists {
                    survivingIPodTrackIDs.insert(t.id)
                    let starsRating = t.stars * 20
                    toImportIntoMusic.append(IPodTrackToImport(
                        track: t,
                        initialPlayCount: Int(t.playCount),
                        initialSkipCount: Int(t.skipCount),
                        lastPlayedDate: IPod.date(fromMacTimestamp: t.lastPlayedMac),
                        rating: starsRating,
                        markFavorited: starsRating == 100
                    ))
                    convergedBaselines[t.id] = SyncedTrackBaseline(
                        ipodTrackID: t.id,
                        dedupKey: exact,
                        musicPersistentID: nil,
                        ipodPlayCount: t.playCount,
                        ipodSkipCount: t.skipCount,
                        ipodLastPlayedMac: t.lastPlayedMac,
                        ipodRating: UInt8(starsRating)
                    )
                }
                continue
            }

            survivingIPodTrackIDs.insert(t.id)

            // 1. Lossless additive Play Counts
            let combinedPlays: Int
            if let b = baseline {
                let clickWheelDelta = t.playCount >= b.ipodPlayCount
                    ? Int(t.playCount - b.ipodPlayCount)
                    : Int(t.playCount)
                combinedPlays = matched.playCount + clickWheelDelta
            } else if let cw = freshClickWheelDeltas[t.id], cw.deltaPlays > 0 {
                let preDeltaIPod = t.playCount >= cw.deltaPlays ? Int(t.playCount - cw.deltaPlays) : 0
                combinedPlays = max(matched.playCount, preDeltaIPod) + Int(cw.deltaPlays)
            } else {
                combinedPlays = max(matched.playCount, Int(t.playCount))
            }

            // 2. Lossless additive Skip Counts
            let combinedSkips: Int
            if let b = baseline {
                let skipDelta = t.skipCount >= b.ipodSkipCount
                    ? Int(t.skipCount - b.ipodSkipCount)
                    : Int(t.skipCount)
                combinedSkips = matched.skipCount + skipDelta
            } else if let cw = freshClickWheelDeltas[t.id], cw.deltaSkips > 0 {
                let preDeltaSkips = t.skipCount >= cw.deltaSkips ? Int(t.skipCount - cw.deltaSkips) : 0
                combinedSkips = max(matched.skipCount, preDeltaSkips) + Int(cw.deltaSkips)
            } else {
                combinedSkips = max(matched.skipCount, Int(t.skipCount))
            }

            // 3. Most recent Last Played timestamp
            let ipodDate = IPod.date(fromMacTimestamp: t.lastPlayedMac)
            let musicDate = matched.lastPlayedDate
            var pushDateToMusic: Date? = nil
            var pullMacDateToIPod: UInt32? = nil
            var convergedMacDate = t.lastPlayedMac

            if let iDate = ipodDate, let mDate = musicDate {
                if iDate.timeIntervalSince(mDate) > 2 {
                    pushDateToMusic = iDate
                } else if mDate.timeIntervalSince(iDate) > 2 {
                    let mMac = IPod.macTimestamp(from: mDate)
                    pullMacDateToIPod = mMac
                    convergedMacDate = mMac
                }
            } else if let iDate = ipodDate {
                pushDateToMusic = iDate
            } else if let mDate = musicDate {
                let mMac = IPod.macTimestamp(from: mDate)
                pullMacDateToIPod = mMac
                convergedMacDate = mMac
            }

            // 4. Two-way Star Ratings (+ 5-star Favorited in Music.app)
            let ipodStarsRating = t.stars * 20
            let musicStarsRating = matched.stars * 20
            let resolvedRating: Int
            if let b = baseline {
                let baseRating = (Int(b.ipodRating) / 20) * 20
                if ipodStarsRating != baseRating {
                    resolvedRating = ipodStarsRating
                } else if musicStarsRating != baseRating {
                    resolvedRating = musicStarsRating
                } else {
                    resolvedRating = ipodStarsRating
                }
            } else {
                if ipodStarsRating > 0 && musicStarsRating == 0 {
                    resolvedRating = ipodStarsRating
                } else if musicStarsRating > 0 && ipodStarsRating == 0 {
                    resolvedRating = musicStarsRating
                } else {
                    resolvedRating = max(ipodStarsRating, musicStarsRating)
                }
            }

            let wantMusicPlays: Int? = combinedPlays > matched.playCount ? combinedPlays : nil
            let wantMusicSkips: Int? = combinedSkips > matched.skipCount ? combinedSkips : nil
            let wantMusicRating: Int? = resolvedRating != musicStarsRating ? resolvedRating : nil
            let baseStarsRating = baseline.map { (Int($0.ipodRating) / 20) * 20 } ?? 0
            let shouldFavorite = resolvedRating == 100 && ipodStarsRating == 100 && (baseline == nil || baseStarsRating != 100 || musicStarsRating != 100)

            if wantMusicPlays != nil || wantMusicSkips != nil || pushDateToMusic != nil || wantMusicRating != nil || shouldFavorite {
                musicMutations.append(MusicTrackMutation(
                    ipodTrackID: t.id,
                    persistentIDHex: matched.id,
                    newPlayCount: wantMusicPlays,
                    newSkipCount: wantMusicSkips,
                    newPlayedDate: pushDateToMusic,
                    newRating: wantMusicRating,
                    markFavorited: shouldFavorite
                ))
            }

            let finalIPodPlays = UInt32(clamping: max(Int(t.playCount), combinedPlays))
            let finalIPodSkips = UInt32(clamping: max(Int(t.skipCount), combinedSkips))
            let finalIPodRating = UInt8(clamping: resolvedRating)

            let patchPlays: UInt32? = finalIPodPlays != t.playCount ? finalIPodPlays : nil
            let patchSkips: UInt32? = finalIPodSkips != t.skipCount ? finalIPodSkips : nil
            let patchRating: UInt8? = finalIPodRating != UInt8(ipodStarsRating) ? finalIPodRating : nil

            if patchPlays != nil || patchSkips != nil || pullMacDateToIPod != nil || patchRating != nil {
                ipodPatches[t.id] = IPodTrackTelemetryPatch(
                    playCount: patchPlays,
                    skipCount: patchSkips,
                    lastPlayedMac: pullMacDateToIPod,
                    rating: patchRating
                )
            }

            convergedBaselines[t.id] = SyncedTrackBaseline(
                ipodTrackID: t.id,
                dedupKey: exact,
                musicPersistentID: matched.id,
                ipodPlayCount: finalIPodPlays,
                ipodSkipCount: finalIPodSkips,
                ipodLastPlayedMac: convergedMacDate,
                ipodRating: finalIPodRating
            )
        }

        // 5. Mirror On-The-Go & user iPod playlists -> Music.app
        var playlistsToMirror = [IPodPlaylistMirrorItem]()
        let ipodTrackMap = Dictionary(uniqueKeysWithValues: ipodTracks.map { ($0.id, $0) })

        for pl in ipodPlaylists {
            guard !pl.isMaster,
                  !pl.isSmart,
                  pl.name.caseInsensitiveCompare("Podcasts") != .orderedSame else { continue }
            let validTrackIDs = pl.trackIDs.filter { survivingIPodTrackIDs.contains($0) && ipodTrackMap[$0] != nil }
            guard !validTrackIDs.isEmpty else { continue }

            let matchingMusicPL = musicPlaylists.first { $0.name.caseInsensitiveCompare(pl.name) == .orderedSame }
            if let existingMPL = matchingMusicPL {
                let desiredKeys = validTrackIDs.compactMap { tid -> String? in
                    guard let t = ipodTrackMap[tid] else { return nil }
                    return MusicAppTrack.makeLooseKey(artist: t.artist, title: t.title)
                }
                let existingKeys = existingMPL.tracks.map(\.looseKey)
                let existingKeySet = Set(existingKeys)
                let hasMissing = desiredKeys.contains { !existingKeySet.contains($0) }
                let orderMismatch = !hasMissing
                    && existingKeys.count == desiredKeys.count
                    && existingKeys != desiredKeys
                if hasMissing || orderMismatch {
                    playlistsToMirror.append(IPodPlaylistMirrorItem(name: pl.name, orderedIPodTrackIDs: validTrackIDs))
                }
            } else {
                playlistsToMirror.append(IPodPlaylistMirrorItem(name: pl.name, orderedIPodTrackIDs: validTrackIDs))
            }
        }

        return MusicLibraryDiffPlan(
            tracksToDeleteFromIPod: toDeleteFromIPod,
            tracksToImportIntoMusicApp: toImportIntoMusic,
            musicAppMutations: musicMutations,
            ipodTelemetryPatches: ipodPatches,
            playlistsToMirrorToMusicApp: playlistsToMirror,
            convergedBaselinesByTrackID: convergedBaselines
        )
    }

    // MARK: - Full Two-Way Synchronization Execution (iPod <-> Music.app)

    static func synchronizeWithMusicApp(
        on volumeURL: URL,
        macArchiveRoot: URL,
        serialNumber: String = "",
        freshClickWheelDeltas: [UInt32: IPodClickWheelDelta] = [:],
        ledgerURL: URL = MusicSyncLedger.defaultLedgerFileURL(),
        isCancelled: @Sendable () -> Bool = { false },
        onProgress: @Sendable (MusicBridgeProgress) -> Void = { _ in }
    ) throws -> MusicBridgeSyncReport {
        onProgress(MusicBridgeProgress(message: "Scanning iPod and Music.app libraries…", fraction: nil))
        let lib = try openITLibrary()
        let musicTracks = lib.allMediaItems.compactMap { mapMediaItem($0) }
        let musicPlaylists = extractPlaylists(from: lib)
        let ipodLib = try IPod.loadLibrary(from: volumeURL)

        var ledger = MusicSyncLedger.load(from: ledgerURL)
        let dKey = deviceKey(serialNumber: serialNumber, volumeURL: volumeURL)
        var devLedger = ledger.devices[dKey] ?? MusicDeviceLedger()

        let plan = planFullLibrarySync(
            ipodTracks: ipodLib.tracks,
            ipodPlaylists: ipodLib.playlists,
            musicTracks: musicTracks,
            musicPlaylists: musicPlaylists,
            deviceLedger: devLedger,
            freshClickWheelDeltas: freshClickWheelDeltas
        )

        var report = MusicBridgeSyncReport()
        var persistentIDByIPodTrackID = [UInt32: String]()
        for (tid, base) in plan.convergedBaselinesByTrackID {
            if let pid = base.musicPersistentID {
                persistentIDByIPodTrackID[tid] = pid
            }
        }

        let deleteUnits = plan.tracksToDeleteFromIPod.isEmpty ? 0 : 1
        let copyUnits = plan.tracksToImportIntoMusicApp.count
        let importUnits = plan.tracksToImportIntoMusicApp.count
        let mutationUnits = plan.musicAppMutations.count
        let playlistUnits = plan.playlistsToMirrorToMusicApp.isEmpty ? 0 : 1
        let ipodPatchUnits = plan.ipodTelemetryPatches.isEmpty ? 0 : 1
        let totalUnits = max(1, deleteUnits + copyUnits + importUnits + mutationUnits + playlistUnits + ipodPatchUnits)
        var completedUnits = 0

        func persistLedger(partial: Bool) {
            var newTracksMap = partial ? devLedger.tracksByKey : [String: SyncedTrackBaseline]()
            for (tid, var base) in plan.convergedBaselinesByTrackID {
                let resolvedPID = persistentIDByIPodTrackID[tid] ?? base.musicPersistentID
                guard let resolvedPID else { continue }
                base.musicPersistentID = resolvedPID
                // Only lock in a baseline once matched or successfully imported into Music.app
                newTracksMap[MusicDeviceLedger.key(for: tid)] = base
            }
            devLedger.tracksByKey = newTracksMap
            if !partial {
                devLedger.lastSyncedAt = Date()
            }
            ledger.devices[dKey] = devLedger
            ledger.save(to: ledgerURL)
        }

        // Snapshot before applying bulk iPod mutations (deletes or telemetry patches)
        if !plan.tracksToDeleteFromIPod.isEmpty || !plan.ipodTelemetryPatches.isEmpty {
            _ = try? IPod.createSnapshotIfChanged(on: volumeURL, label: "pre-sync")
        }

        // 1. Remove offline tracks from iPod that were deleted from Music.app Library
        if !plan.tracksToDeleteFromIPod.isEmpty {
            if isCancelled() { throw CancellationError() }
            onProgress(MusicBridgeProgress(
                message: "Removing \(plan.tracksToDeleteFromIPod.count) track\(plan.tracksToDeleteFromIPod.count == 1 ? "" : "s") deleted in Apple Music…",
                fraction: MusicBridgeProgress.clampedFraction(completed: completedUnits, total: totalUnits)
            ))
            let idsToRemove = Set(plan.tracksToDeleteFromIPod.map(\.id))
            report.removedFromIPod = try IPod.deleteTracks(ids: idsToRemove, from: volumeURL, deleteFiles: true)
            devLedger.removeTracks(ids: idsToRemove)
            completedUnits += deleteUnits
        }

        // 2. Import missing iPod tracks into Music.app Library (staging permanent Mac copy first if needed)
        if !plan.tracksToImportIntoMusicApp.isEmpty {
            let importTotal = plan.tracksToImportIntoMusicApp.count
            let archiveIndex = indexLocalArchive(at: macArchiveRoot)
            var stagedImports = [(item: IPodTrackToImport, macFileURL: URL)]()
            for (idx, item) in plan.tracksToImportIntoMusicApp.enumerated() {
                if isCancelled() {
                    persistLedger(partial: true)
                    throw CancellationError()
                }
                onProgress(MusicBridgeProgress(
                    message: "Copying iPod tracks to Mac (\(idx + 1)/\(importTotal)) · \(item.track.title)",
                    fraction: MusicBridgeProgress.clampedFraction(completed: completedUnits, total: totalUnits)
                ))
                if let permanentURL = try ensurePermanentMacAudioFile(for: item.track, archiveRoot: macArchiveRoot, archiveIndex: archiveIndex) {
                    stagedImports.append((item, permanentURL))
                }
                completedUnits += 1
            }

            let skippedImportUnits = max(0, importTotal - stagedImports.count)
            completedUnits += skippedImportUnits

            // Batch AppleScript imports in chunks of 5 so Music.app stays responsive and progress updates smoothly
            let chunkSize = 5
            var offset = 0
            while offset < stagedImports.count {
                if isCancelled() {
                    persistLedger(partial: true)
                    throw CancellationError()
                }
                let end = min(offset + chunkSize, stagedImports.count)
                let slice = Array(stagedImports[offset..<end])
                let rangeLabel = (offset + 1 == end) ? "\(end)/\(stagedImports.count)" : "\(offset + 1)–\(end) of \(stagedImports.count)"
                onProgress(MusicBridgeProgress(
                    message: "Importing into Music.app (\(rangeLabel))…",
                    fraction: MusicBridgeProgress.clampedFraction(completed: completedUnits, total: totalUnits)
                ))
                let importedIDs: [UInt32: String]
                do {
                    importedIDs = try executeImportBatchAppleScript(slice)
                } catch {
                    persistLedger(partial: true)
                    throw error
                }
                for (tid, pid) in importedIDs {
                    persistentIDByIPodTrackID[tid] = pid
                    report.importedToMusicApp += 1
                    if let importedItem = slice.first(where: { $0.item.track.id == tid })?.item, importedItem.initialPlayCount > 0 {
                        report.musicPlaysAdded += importedItem.initialPlayCount
                    }
                }
                completedUnits += slice.count
                onProgress(MusicBridgeProgress(
                    message: "Imported \(end)/\(stagedImports.count) tracks into Music.app…",
                    fraction: MusicBridgeProgress.clampedFraction(completed: completedUnits, total: totalUnits)
                ))
                offset = end
            }
        }

        // 3. Push Click Wheel play deltas, skip deltas, Last Played dates, star ratings & Favorites to Music.app
        if !plan.musicAppMutations.isEmpty {
            let totalMutations = plan.musicAppMutations.count
            let chunkSize = 30
            var offset = 0
            while offset < totalMutations {
                if isCancelled() {
                    persistLedger(partial: true)
                    throw CancellationError()
                }
                let end = min(offset + chunkSize, totalMutations)
                let slice = Array(plan.musicAppMutations[offset..<end])
                let rangeLabel = (offset + 1 == end) ? "\(end)/\(totalMutations)" : "\(offset + 1)–\(end) of \(totalMutations)"
                onProgress(MusicBridgeProgress(
                    message: "Syncing plays & ratings to Music.app (\(rangeLabel))…",
                    fraction: MusicBridgeProgress.clampedFraction(completed: completedUnits, total: totalUnits)
                ))
                do {
                    try executeMutationsAppleScript(slice)
                } catch {
                    persistLedger(partial: true)
                    throw error
                }
                completedUnits += slice.count
                offset = end
            }
            for m in plan.musicAppMutations {
                if let newP = m.newPlayCount {
                    let oldP = musicTracks.first(where: { $0.id == m.persistentIDHex })?.playCount ?? 0
                    report.musicPlaysAdded += max(0, newP - oldP)
                }
                if m.newRating != nil || m.markFavorited {
                    report.musicRatingsUpdated += 1
                }
            }
        }

        // 4. Mirror On-The-Go & iPod playlists into Music.app
        if !plan.playlistsToMirrorToMusicApp.isEmpty {
            if isCancelled() {
                persistLedger(partial: true)
                throw CancellationError()
            }
            let ipodTracksByID = Dictionary(uniqueKeysWithValues: ipodLib.tracks.map { ($0.id, $0) })
            let mirrorBaseFraction = MusicBridgeProgress.clampedFraction(completed: completedUnits, total: totalUnits)
            let mirrorResult = try executeMirrorPlaylistsAppleScript(
                plan.playlistsToMirrorToMusicApp,
                persistentIDByIPodTrackID: persistentIDByIPodTrackID,
                ipodTracksByID: ipodTracksByID,
                existingMusicPlaylists: musicPlaylists,
                isCancelled: isCancelled
            ) { idx, total, name in
                onProgress(MusicBridgeProgress(
                    message: "Mirroring playlist \(idx)/\(total) · \(name)…",
                    fraction: mirrorBaseFraction
                ))
            }
            report.playlistsMirrored = mirrorResult.playlistsMirrored
            report.playlistTracksAdded = mirrorResult.tracksAdded
            report.playlistTracksFailed = mirrorResult.tracksFailed
            report.playlistErrors = mirrorResult.errors
            completedUnits += playlistUnits
        }

        // 5. Apply converged Music.app play counts, dates & star ratings back onto iPod
        if !plan.ipodTelemetryPatches.isEmpty {
            if isCancelled() {
                persistLedger(partial: true)
                throw CancellationError()
            }
            onProgress(MusicBridgeProgress(
                message: "Updating iPod library metadata…",
                fraction: MusicBridgeProgress.clampedFraction(completed: completedUnits, total: totalUnits)
            ))
            report.ipodTracksUpdated = try IPod.applyTrackTelemetry(plan.ipodTelemetryPatches, on: volumeURL)
            completedUnits += ipodPatchUnits
        }

        // 6. Save updated convergence baselines to disk
        persistLedger(partial: false)
        onProgress(MusicBridgeProgress(message: "Music.app sync complete.", fraction: 1.0))

        return report
    }

    // MARK: - Auto-Add Newly Downloaded ClickWheel Files Straight Into Music.app

    @discardableResult
    static func importFilesIntoMusicApp(_ entries: [(url: URL, info: MediaInfo)]) throws -> [String] {
        guard !entries.isEmpty else { return [] }
        let existingTracks = (try? loadAllTracks()) ?? []
        let existingExact = Set(existingTracks.map(\.dedupKey))
        let existingLoose = Set(existingTracks.map(\.looseKey))

        var missingURLs = [URL]()
        for entry in entries where FileManager.default.fileExists(atPath: entry.url.path) {
            let tags = entry.info.tags
            let title = (tags["title"] ?? entry.url.deletingPathExtension().lastPathComponent).trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = (tags["artist"] ?? tags["album_artist"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let album = (tags["album"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let dKey = MusicAppTrack.makeDedupKey(artist: artist, album: album, title: title)
            let lKey = MusicAppTrack.makeLooseKey(artist: artist, title: title)
            if !artist.isEmpty && (existingExact.contains(dKey) || existingLoose.contains(lKey)) {
                continue
            }
            missingURLs.append(entry.url)
        }

        guard !missingURLs.isEmpty else { return [] }

        var lines = [
            "tell application \"Music\"",
            "  with timeout of 600 seconds",
            "    set outIDs to {}"
        ]
        for fileURL in missingURLs {
            let escapedPath = escapeAppleScript(fileURL.path)
            lines.append("    try")
            lines.append("      set addedItem to (add (POSIX file \"\(escapedPath)\"))")
            lines.append("      if class of addedItem is list then set addedItem to item 1 of addedItem")
            lines.append("      set end of outIDs to (persistent ID of addedItem)")
            lines.append("    end try")
        }
        lines.append("    set AppleScript's text item delimiters to \",\"")
        lines.append("    return outIDs as text")
        lines.append("  end timeout")
        lines.append("end tell")

        let raw = try runAppleScript(lines.joined(separator: "\n"))
        return raw.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    // MARK: - Legacy Entry Points (Backed by Lossless Bridge)

    static func pullRatingsFromMusicApp(to volumeURL: URL) throws -> Int {
        let info = IPod.deviceInfo(for: volumeURL)
        let defaultArchive = ClickWheelStorage.defaultMusicArchiveRoot()
        let report = try synchronizeWithMusicApp(on: volumeURL, macArchiveRoot: defaultArchive, serialNumber: info.serialNumber)
        return report.ipodTracksUpdated
    }

    static func pushIPodRatingsAndPlaysToMusicApp(ipodTracks: [IPodTrack]) throws -> (ratingsUpdated: Int, playsUpdated: Int) {
        if let vol = IPod.connectedVolumes().first {
            let info = IPod.deviceInfo(for: vol)
            let defaultArchive = ClickWheelStorage.defaultMusicArchiveRoot()
            let report = try synchronizeWithMusicApp(on: vol, macArchiveRoot: defaultArchive, serialNumber: info.serialNumber)
            return (report.musicRatingsUpdated, report.musicPlaysAdded)
        }
        return (0, 0)
    }

    // MARK: - Permanent Mac Archive Staging & AppleScript Helpers

    static func ensurePermanentMacAudioFile(
        for track: IPodTrack,
        archiveRoot: URL,
        archiveIndex: LocalArchiveIndex? = nil
    ) throws -> URL? {
        guard let srcURL = track.fileURL, FileManager.default.fileExists(atPath: srcURL.path) else { return nil }

        // Reuse any matching file already in the local Mac archive (NFC/NFD, %02d-%02d, %d-%02d, %02d, bare title)
        let idx = archiveIndex ?? indexLocalArchive(at: archiveRoot)
        if let existing = idx.match(
            artist: track.artist,
            albumArtist: track.albumArtist,
            album: track.album,
            title: track.title
        ) {
            return existing
        }

        let artistFolder = Conversion.component(track.effectiveAlbumArtist)
        let albumFolder = Conversion.component(track.album)
        let safeTitle = Conversion.component(track.title)
        let trackPrefix = track.trackNumber > 0 ? String(format: "%02d ", track.trackNumber) : ""
        let paddedDiscPrefix = (track.discNumber > 0 && track.trackNumber > 0) ? String(format: "%02d-", track.discNumber) : ""
        let rawDiscPrefix = (track.discNumber > 0 && track.trackNumber > 0) ? "\(track.discNumber)-" : ""
        let ext = srcURL.pathExtension.isEmpty ? "m4a" : srcURL.pathExtension.lowercased()
        let destDir = archiveRoot
            .appendingPathComponent(artistFolder, isDirectory: true)
            .appendingPathComponent(albumFolder, isDirectory: true)

        let preferredURL = destDir.appendingPathComponent(paddedDiscPrefix + trackPrefix + safeTitle + "." + ext)
        let candidates = [
            preferredURL,
            destDir.appendingPathComponent(rawDiscPrefix + trackPrefix + safeTitle + "." + ext),
            destDir.appendingPathComponent(trackPrefix + safeTitle + "." + ext),
            destDir.appendingPathComponent(safeTitle + "." + ext)
        ]
        for candidate in candidates {
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: srcURL, to: preferredURL)
        return preferredURL
    }

    static func escapeAppleScript(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func executeImportBatchAppleScript(_ items: [(item: IPodTrackToImport, macFileURL: URL)]) throws -> [UInt32: String] {
        guard !items.isEmpty else { return [:] }
        let now = Date()
        var lines = [
            "tell application \"Music\"",
            "  with timeout of 600 seconds",
            "    set outPairs to {}"
        ]

        for entry in items {
            let item = entry.item
            let escapedPath = escapeAppleScript(entry.macFileURL.path)
            lines.append("    try")
            lines.append("      set addedTrack to (add (POSIX file \"\(escapedPath)\"))")
            lines.append("      if class of addedTrack is list then set addedTrack to item 1 of addedTrack")
            if item.initialPlayCount > 0 {
                lines.append("      set played count of addedTrack to \(item.initialPlayCount)")
            }
            if item.initialSkipCount > 0 {
                lines.append("      set skipped count of addedTrack to \(item.initialSkipCount)")
            }
            if let pDate = item.lastPlayedDate {
                let secsAgo = max(0, Int(now.timeIntervalSince(pDate).rounded()))
                lines.append("      set played date of addedTrack to ((current date) - \(secsAgo))")
            }
            if item.rating > 0 {
                lines.append("      set rating of addedTrack to \(item.rating)")
            }
            if item.markFavorited {
                lines.append("      try")
                lines.append("        set favorited of addedTrack to true")
                lines.append("      end try")
            }
            lines.append("      set end of outPairs to \"\(item.track.id):\" & (persistent ID of addedTrack)")
            lines.append("    end try")
        }

        lines.append("    set AppleScript's text item delimiters to \",\"")
        lines.append("    return outPairs as text")
        lines.append("  end timeout")
        lines.append("end tell")

        let output = try runAppleScript(lines.joined(separator: "\n"))
        var map = [UInt32: String]()
        for token in output.split(separator: ",") {
            let parts = token.split(separator: ":", maxSplits: 1)
            if parts.count == 2,
               let tid = UInt32(parts[0].trimmingCharacters(in: .whitespacesAndNewlines)) {
                let pid = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !pid.isEmpty { map[tid] = pid }
            }
        }
        return map
    }

    private static func executeMutationsAppleScript(_ mutations: [MusicTrackMutation]) throws {
        guard !mutations.isEmpty else { return }
        let now = Date()
        var lines = [
            "tell application \"Music\"",
            "  with timeout of 600 seconds"
        ]

        for m in mutations {
            let pid = escapeAppleScript(m.persistentIDHex)
            lines.append("    try")
            lines.append("      set matchedTrack to (first track of library playlist 1 whose persistent ID is \"\(pid)\")")
            if let p = m.newPlayCount {
                lines.append("      set played count of matchedTrack to \(p)")
            }
            if let s = m.newSkipCount {
                lines.append("      set skipped count of matchedTrack to \(s)")
            }
            if let pDate = m.newPlayedDate {
                let secsAgo = max(0, Int(now.timeIntervalSince(pDate).rounded()))
                lines.append("      set played date of matchedTrack to ((current date) - \(secsAgo))")
            }
            if let r = m.newRating {
                lines.append("      set rating of matchedTrack to \(r)")
            }
            if m.markFavorited {
                lines.append("      try")
                lines.append("        set favorited of matchedTrack to true")
                lines.append("      end try")
            }
            lines.append("    end try")
        }
        lines.append("  end timeout")
        lines.append("end tell")
        _ = try runAppleScript(lines.joined(separator: "\n"))
    }

    static func buildMirrorPlaylistAppleScript(name: String, tracks: [MirrorTrackSpec]) -> String {
        let safeName = escapeAppleScript(name)
        var lines = [
            "on cleanText(t)",
            "  set s to (t as text)",
            "  set oldTID to AppleScript's text item delimiters",
            "  set AppleScript's text item delimiters to {tab, return, linefeed}",
            "  set parts to text items of s",
            "  set AppleScript's text item delimiters to \" \"",
            "  set cleaned to parts as text",
            "  set AppleScript's text item delimiters to oldTID",
            "  return cleaned",
            "end cleanText",
            "",
            "tell application \"Music\"",
            "  with timeout of 600 seconds",
            "    set addedCount to 0",
            "    set existingCount to 0",
            "    set failedCount to 0",
            "    set firstErr to \"\"",
            "    try",
            "      -- Phase 1: Resolve all source tracks in exact order (library, hinted playlist, subscription playlists)",
            "      set resolvedTracks to {}",
            "      set resolvedPIDs to {}"
        ]

        for spec in tracks {
            let safePID = spec.persistentIDHex.map { escapeAppleScript($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? ""
            let safeTitle = escapeAppleScript(spec.title.trimmingCharacters(in: .whitespacesAndNewlines))
            let safeArtist = escapeAppleScript(spec.artist.trimmingCharacters(in: .whitespacesAndNewlines))
            let safeSourcePL = spec.sourcePlaylistName.map { escapeAppleScript($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? ""
            let hasUsefulArtist = !safeArtist.isEmpty && spec.artist.caseInsensitiveCompare("Unknown Artist") != .orderedSame

            lines.append("      try")
            lines.append("        set srcTrack to missing value")
            if !safePID.isEmpty {
                lines.append("        try")
                lines.append("          set srcTrack to (first track of library playlist 1 whose persistent ID is \"\(safePID)\")")
                lines.append("        end try")
                if !safeSourcePL.isEmpty {
                    lines.append("        if srcTrack is missing value then")
                    lines.append("          try")
                    lines.append("            set srcTrack to (first track of playlist \"\(safeSourcePL)\" whose persistent ID is \"\(safePID)\")")
                    lines.append("          end try")
                    lines.append("        end if")
                }
                lines.append("        if srcTrack is missing value then")
                lines.append("          try")
                lines.append("            repeat with sp in (subscription playlists)")
                lines.append("              try")
                lines.append("                set srcTrack to (first track of sp whose persistent ID is \"\(safePID)\")")
                lines.append("                exit repeat")
                lines.append("              end try")
                lines.append("            end repeat")
                lines.append("          end try")
                lines.append("        end if")
                lines.append("        if srcTrack is missing value then")
                lines.append("          try")
                lines.append("            set srcTrack to (first track whose persistent ID is \"\(safePID)\")")
                lines.append("          end try")
                lines.append("        end if")
            }
            if !safeTitle.isEmpty {
                lines.append("        if srcTrack is missing value then")
                if hasUsefulArtist {
                    lines.append("          try")
                    lines.append("            set srcTrack to (first track of library playlist 1 whose name is \"\(safeTitle)\" and artist is \"\(safeArtist)\")")
                    lines.append("          end try")
                    if !safeSourcePL.isEmpty {
                        lines.append("          if srcTrack is missing value then")
                        lines.append("            try")
                        lines.append("              set srcTrack to (first track of playlist \"\(safeSourcePL)\" whose name is \"\(safeTitle)\" and artist is \"\(safeArtist)\")")
                        lines.append("            end try")
                        lines.append("          end if")
                    }
                }
                lines.append("          if srcTrack is missing value then")
                lines.append("            try")
                lines.append("              set srcTrack to (first track of library playlist 1 whose name is \"\(safeTitle)\")")
                lines.append("            end try")
                lines.append("          end if")
                lines.append("        end if")
            }
            lines.append("        if srcTrack is missing value then")
            lines.append("          set failedCount to failedCount + 1")
            lines.append("          if firstErr is \"\" then set firstErr to my cleanText(\"Track not found in Music.app: \(safeTitle.isEmpty ? safePID : safeTitle)\")")
            lines.append("        else")
            lines.append("          set actualPID to (persistent ID of srcTrack)")
            lines.append("          if resolvedPIDs does not contain actualPID then")
            lines.append("            set end of resolvedTracks to srcTrack")
            lines.append("            set end of resolvedPIDs to actualPID")
            lines.append("          end if")
            lines.append("        end if")
            lines.append("      on error errMsg number errNum")
            lines.append("        set failedCount to failedCount + 1")
            lines.append("        if firstErr is \"\" then set firstErr to my cleanText(\"Track \" & \"\(safeTitle.isEmpty ? safePID : safeTitle)\" & \" (\" & errNum & \"): \" & errMsg)")
            lines.append("      end try")
        }

        lines.append("      -- Phase 2: Find or create non-smart user playlist and apply in exact order")
        lines.append("      set targetPL to missing value")
        lines.append("      set matchingPLs to (user playlists whose name is \"\(safeName)\")")
        lines.append("      repeat with candidatePL in matchingPLs")
        lines.append("        if (smart of candidatePL) is false then")
        lines.append("          set targetPL to candidatePL")
        lines.append("          exit repeat")
        lines.append("        end if")
        lines.append("      end repeat")
        lines.append("      if targetPL is missing value then")
        lines.append("        set targetPL to (make new user playlist with properties {name:\"\(safeName)\"})")
        lines.append("      end if")
        lines.append("      set existingIDs to {}")
        lines.append("      if (count of tracks of targetPL) > 0 then")
        lines.append("        set rawIDs to (persistent ID of every track of targetPL)")
        lines.append("        if class of rawIDs is list then")
        lines.append("          set existingIDs to rawIDs")
        lines.append("        else")
        lines.append("          set existingIDs to {rawIDs}")
        lines.append("        end if")
        lines.append("      end if")
        lines.append("      set hasExtraTracks to false")
        lines.append("      repeat with eid in existingIDs")
        lines.append("        if resolvedPIDs does not contain (eid as text) then")
        lines.append("          set hasExtraTracks to true")
        lines.append("          exit repeat")
        lines.append("        end if")
        lines.append("      end repeat")
        lines.append("      if (count of resolvedTracks) is 0 then")
        lines.append("        set existingCount to 0")
        lines.append("      else if (existingIDs is equal to resolvedPIDs) then")
        lines.append("        set existingCount to (count of resolvedPIDs)")
        lines.append("      else if (count of existingIDs) is 0 then")
        lines.append("        repeat with i from 1 to (count of resolvedTracks)")
        lines.append("          try")
        lines.append("            duplicate (item i of resolvedTracks) to targetPL")
        lines.append("            set addedCount to addedCount + 1")
        lines.append("          on error errMsg number errNum")
        lines.append("            set failedCount to failedCount + 1")
        lines.append("            if firstErr is \"\" then set firstErr to my cleanText(\"Duplicate error (\" & errNum & \"): \" & errMsg)")
        lines.append("          end try")
        lines.append("        end repeat")
        lines.append("      else if (not hasExtraTracks) then")
        lines.append("        set wasPresentCount to 0")
        lines.append("        repeat with rpid in resolvedPIDs")
        lines.append("          if existingIDs contains (rpid as text) then set wasPresentCount to wasPresentCount + 1")
        lines.append("        end repeat")
        lines.append("        delete every track of targetPL")
        lines.append("        set duplicatedCount to 0")
        lines.append("        repeat with i from 1 to (count of resolvedTracks)")
        lines.append("          try")
        lines.append("            duplicate (item i of resolvedTracks) to targetPL")
        lines.append("            set duplicatedCount to duplicatedCount + 1")
        lines.append("          on error errMsg number errNum")
        lines.append("            set failedCount to failedCount + 1")
        lines.append("            if firstErr is \"\" then set firstErr to my cleanText(\"Duplicate error (\" & errNum & \"): \" & errMsg)")
        lines.append("          end try")
        lines.append("        end repeat")
        lines.append("        if duplicatedCount > wasPresentCount then")
        lines.append("          set addedCount to (duplicatedCount - wasPresentCount)")
        lines.append("          set existingCount to wasPresentCount")
        lines.append("        else")
        lines.append("          set addedCount to 0")
        lines.append("          set existingCount to duplicatedCount")
        lines.append("        end if")
        lines.append("      else")
        lines.append("        repeat with i from 1 to (count of resolvedTracks)")
        lines.append("          set rpid to (item i of resolvedPIDs)")
        lines.append("          if existingIDs contains rpid then")
        lines.append("            set existingCount to existingCount + 1")
        lines.append("          else")
        lines.append("            try")
        lines.append("              duplicate (item i of resolvedTracks) to targetPL")
        lines.append("              set end of existingIDs to rpid")
        lines.append("              set addedCount to addedCount + 1")
        lines.append("            on error errMsg number errNum")
        lines.append("              set failedCount to failedCount + 1")
        lines.append("              if firstErr is \"\" then set firstErr to my cleanText(\"Duplicate error (\" & errNum & \"): \" & errMsg)")
        lines.append("            end try")
        lines.append("          end if")
        lines.append("        end repeat")
        lines.append("      end if")
        lines.append("    on error errMsg number errNum")
        lines.append("      set remaining to \(tracks.count) - addedCount - existingCount - failedCount")
        lines.append("      if remaining < 1 then set remaining to 1")
        lines.append("      set failedCount to failedCount + remaining")
        lines.append("      if firstErr is \"\" then set firstErr to my cleanText(\"Playlist error (\" & errNum & \"): \" & errMsg)")
        lines.append("    end try")
        lines.append("    return \"OK\" & tab & addedCount & tab & existingCount & tab & failedCount & tab & firstErr")
        lines.append("  end timeout")
        lines.append("end tell")
        return lines.joined(separator: "\n")
    }

    static func parseMirrorPlaylistAppleScriptOutput(
        _ raw: String,
        name: String,
        requestedTracks: Int,
        preSkippedExisting: Int = 0,
        unresolvedCount: Int = 0
    ) -> PlaylistMirrorSummary {
        let trimmed = raw.trimmingCharacters(in: .newlines)
        let parts = trimmed.components(separatedBy: "\t")
        guard parts.count >= 4,
              parts[0] == "OK",
              let added = Int(parts[1]),
              let existing = Int(parts[2]),
              let failed = Int(parts[3]) else {
            let fallbackErr = trimmed.isEmpty
                ? "Music.app returned an empty response while mirroring '\(name)'."
                : "Unexpected Music.app response while mirroring '\(name)': \(trimmed)"
            let remaining = max(1, requestedTracks - preSkippedExisting)
            return PlaylistMirrorSummary(
                name: name,
                requestedTracks: requestedTracks,
                addedTracks: 0,
                alreadyPresentTracks: preSkippedExisting,
                failedTracks: remaining,
                errors: ["\(name): \(fallbackErr)"]
            )
        }
        var errors = [String]()
        if parts.count >= 5 {
            let errText = parts[4...].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !errText.isEmpty {
                errors.append("\(name): \(errText)")
            }
        }
        let totalFailed = failed + unresolvedCount
        if unresolvedCount > 0 && errors.isEmpty {
            errors.append("\(name): \(unresolvedCount) track(s) could not be resolved to a Music.app item.")
        }
        return PlaylistMirrorSummary(
            name: name,
            requestedTracks: requestedTracks,
            addedTracks: added,
            alreadyPresentTracks: preSkippedExisting + existing,
            failedTracks: totalFailed,
            errors: errors
        )
    }

    private static func executeMirrorPlaylistsAppleScript(
        _ items: [IPodPlaylistMirrorItem],
        persistentIDByIPodTrackID: [UInt32: String],
        ipodTracksByID: [UInt32: IPodTrack],
        existingMusicPlaylists: [MusicAppPlaylist],
        isCancelled: @Sendable () -> Bool = { false },
        onPlaylistProgress: @Sendable (Int, Int, String) -> Void = { _, _, _ in }
    ) throws -> PlaylistMirrorExecutionResult {
        var summaries = [PlaylistMirrorSummary]()
        let total = items.count

        var sourcePlaylistNameByTrackPID = [String: String]()
        for mpl in existingMusicPlaylists {
            for t in mpl.tracks where sourcePlaylistNameByTrackPID[t.id] == nil {
                sourcePlaylistNameByTrackPID[t.id] = mpl.name
            }
        }

        for (index, pl) in items.enumerated() {
            if isCancelled() { throw CancellationError() }
            onPlaylistProgress(index + 1, total, pl.name)

            // Deduplicate track IDs while keeping exact first-seen order
            var seenIDs = Set<UInt32>()
            let orderedUniqueIDs = pl.orderedIPodTrackIDs.filter { seenIDs.insert($0).inserted }

            var specs = [MirrorTrackSpec]()
            var unresolvedCount = 0

            for tid in orderedUniqueIDs {
                let track = ipodTracksByID[tid]
                let pid = persistentIDByIPodTrackID[tid]
                let title = track?.title ?? ""
                let artist = track?.artist ?? ""

                if pid == nil && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    unresolvedCount += 1
                    continue
                }

                specs.append(MirrorTrackSpec(
                    ipodTrackID: tid,
                    persistentIDHex: pid,
                    title: title,
                    artist: artist,
                    sourcePlaylistName: pid.flatMap { sourcePlaylistNameByTrackPID[$0] }
                ))
            }

            if specs.isEmpty {
                let errs = unresolvedCount > 0 ? ["\(pl.name): \(unresolvedCount) track(s) could not be resolved to a Music.app item."] : []
                summaries.append(PlaylistMirrorSummary(
                    name: pl.name,
                    requestedTracks: orderedUniqueIDs.count,
                    addedTracks: 0,
                    alreadyPresentTracks: 0,
                    failedTracks: unresolvedCount,
                    errors: errs
                ))
                continue
            }

            let source = buildMirrorPlaylistAppleScript(name: pl.name, tracks: specs)
            do {
                let raw = try runAppleScript(source)
                let summary = parseMirrorPlaylistAppleScriptOutput(
                    raw,
                    name: pl.name,
                    requestedTracks: orderedUniqueIDs.count,
                    preSkippedExisting: 0,
                    unresolvedCount: unresolvedCount
                )
                summaries.append(summary)
            } catch {
                summaries.append(PlaylistMirrorSummary(
                    name: pl.name,
                    requestedTracks: orderedUniqueIDs.count,
                    addedTracks: 0,
                    alreadyPresentTracks: 0,
                    failedTracks: specs.count + unresolvedCount,
                    errors: ["\(pl.name): \(error.localizedDescription)"]
                ))
            }
        }

        return PlaylistMirrorExecutionResult(playlists: summaries)
    }

    @discardableResult
    private static func runAppleScript(_ source: String) throws -> String {
        var errDict: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            throw NSError(domain: "ClickWheel", code: 5, userInfo: [NSLocalizedDescriptionKey: "Could not initialize AppleScript for Music.app."])
        }
        let desc = script.executeAndReturnError(&errDict)
        if let errDict, let msg = errDict[NSAppleScript.errorMessage] as? String {
            throw NSError(domain: "ClickWheel", code: 5, userInfo: [NSLocalizedDescriptionKey: "Music.app Automation error: \(msg)"])
        }
        return desc.stringValue ?? ""
    }
}
