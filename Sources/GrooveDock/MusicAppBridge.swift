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

    var stars: Int { min(5, max(0, rating / 20)) }
    var isLocalDRMFree: Bool { localFileURL != nil }
    var dedupKey: String { "\(artist.lowercased())|\(album.lowercased())|\(title.lowercased())" }
    var looseKey: String { "\(artist.lowercased())|\(title.lowercased())" }
    var catalogSearchTerm: String {
        [artist, title, album]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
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

enum MusicAppBridge {
    private static let appleVendorID = 0x05AC
    private static let drmProtectedExtensions: Set<String> = ["m4p", "movpkg"]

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
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iter) == KERN_SUCCESS else { continue }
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
                    domain: "GrooveDock",
                    code: 5,
                    userInfo: [
                        NSLocalizedDescriptionKey: "Music.app library access was blocked by macOS Privacy. Allow GrooveDock in System Settings → Privacy & Security → Media & Apple Music, then click Reload."
                    ]
                )
            }
            throw err
        }
    }

    static func loadPlaylists() throws -> [MusicAppPlaylist] {
        let lib = try openITLibrary()
        var result = [MusicAppPlaylist]()
        for pl in lib.allPlaylists {
            guard !pl.isMaster,
                  pl.isVisible,
                  pl.distinguishedKind != .kindMusic,
                  !pl.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let songs = pl.items.compactMap(mapMediaItem)
            guard !songs.isEmpty else { continue }
            let hexID = String(format: "%016llX", pl.persistentID.uint64Value)
            result.append(MusicAppPlaylist(id: hexID, name: pl.name, tracks: songs))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func loadAllTracks() throws -> [MusicAppTrack] {
        let lib = try openITLibrary()
        return lib.allMediaItems.compactMap(mapMediaItem)
    }

    private static func mapMediaItem(_ item: ITLibMediaItem) -> MusicAppTrack? {
        guard item.mediaKind == .kindSong else { return nil }
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let artist = (item.artist?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let album = (item.album.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let albumArtist = (item.album.albumArtist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let genre = item.genre.trimmingCharacters(in: .whitespacesAndNewlines)
        let hexID = String(format: "%016llX", item.persistentID.uint64Value)

        var validLocalURL: URL?
        if item.locationType == .file, let loc = item.location {
            let ext = loc.pathExtension.lowercased()
            if !drmProtectedExtensions.contains(ext), FileManager.default.fileExists(atPath: loc.path) {
                validLocalURL = loc
            }
        }

        return MusicAppTrack(
            id: hexID,
            title: title,
            artist: artist.isEmpty ? "Unknown Artist" : artist,
            album: album.isEmpty ? "Unknown Album" : album,
            albumArtist: albumArtist,
            genre: genre,
            year: item.year,
            trackNumber: item.trackNumber,
            rating: item.isRatingComputed ? 0 : item.rating,
            playCount: item.playCount,
            localFileURL: validLocalURL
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
            let exact = "\(t.artist.lowercased())|\(t.album.lowercased())|\(t.title.lowercased())"
            let loose = "\(t.artist.lowercased())|\(t.title.lowercased())"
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

    // MARK: - Two-Way Ratings & Play Counts (Music.app <-> iPod)

    static func pullRatingsFromMusicApp(to volumeURL: URL) throws -> Int {
        let musicTracks = try loadAllTracks()
        let ipodLib = try IPod.loadLibrary(from: volumeURL)

        var musicRatingByExact = [String: Int]()
        var musicRatingByLoose = [String: Int]()
        for m in musicTracks where m.stars > 0 {
            musicRatingByExact[m.dedupKey] = max(musicRatingByExact[m.dedupKey] ?? 0, m.rating)
            musicRatingByLoose[m.looseKey] = max(musicRatingByLoose[m.looseKey] ?? 0, m.rating)
        }

        var idsByStarRating = [UInt8: Set<UInt32>]()
        for t in ipodLib.tracks {
            let exact = "\(t.artist.lowercased())|\(t.album.lowercased())|\(t.title.lowercased())"
            let loose = "\(t.artist.lowercased())|\(t.title.lowercased())"
            guard let mRating = musicRatingByExact[exact] ?? musicRatingByLoose[loose] else { continue }
            let clamped = UInt8(min(100, max(0, (mRating / 20) * 20)))
            if clamped > 0 && t.rating != clamped {
                idsByStarRating[clamped, default: []].insert(t.id)
            }
        }

        var totalUpdated = 0
        for (newRating, ids) in idsByStarRating {
            totalUpdated += try IPod.updateTracksMetadata(
                ids: ids,
                patch: IPodTrackMetadataPatch(rating: newRating),
                on: volumeURL
            )
        }
        return totalUpdated
    }

    static func pushIPodRatingsAndPlaysToMusicApp(ipodTracks: [IPodTrack]) throws -> (ratingsUpdated: Int, playsUpdated: Int) {
        let musicTracks = try loadAllTracks()
        var musicByExact = [String: MusicAppTrack]()
        var musicByLoose = [String: MusicAppTrack]()
        for m in musicTracks {
            if musicByExact[m.dedupKey] == nil { musicByExact[m.dedupKey] = m }
            if musicByLoose[m.looseKey] == nil { musicByLoose[m.looseKey] = m }
        }

        struct PendingUpdate {
            var persistentIDHex: String
            var newRating: Int?
            var newPlayCount: Int?
        }

        var updates = [PendingUpdate]()
        var ratingsCount = 0
        var playsCount = 0

        for t in ipodTracks where t.stars > 0 || t.playCount > 0 {
            let exact = "\(t.artist.lowercased())|\(t.album.lowercased())|\(t.title.lowercased())"
            let loose = "\(t.artist.lowercased())|\(t.title.lowercased())"
            guard let matched = musicByExact[exact] ?? musicByLoose[loose] else { continue }

            let ipodRating = t.stars * 20
            let wantRating: Int? = (ipodRating > 0 && ipodRating != matched.rating) ? ipodRating : nil
            let wantPlays: Int? = (Int(t.playCount) > matched.playCount) ? Int(t.playCount) : nil
            guard wantRating != nil || wantPlays != nil else { continue }

            if wantRating != nil { ratingsCount += 1 }
            if wantPlays != nil { playsCount += 1 }
            updates.append(PendingUpdate(persistentIDHex: matched.id, newRating: wantRating, newPlayCount: wantPlays))
        }

        guard !updates.isEmpty else { return (0, 0) }

        var lines = ["tell application \"Music\""]
        for u in updates {
            lines.append("  try")
            lines.append("    set matchedTrack to (first track of library playlist 1 whose persistent ID is \"\(u.persistentIDHex)\")")
            if let r = u.newRating {
                lines.append("    set rating of matchedTrack to \(r)")
            }
            if let p = u.newPlayCount {
                lines.append("    set played count of matchedTrack to \(p)")
            }
            lines.append("  end try")
        }
        lines.append("end tell")

        let source = lines.joined(separator: "\n")
        var errDict: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            throw NSError(domain: "GrooveDock", code: 5, userInfo: [NSLocalizedDescriptionKey: "Could not initialize AppleScript for Music.app."])
        }
        _ = script.executeAndReturnError(&errDict)
        if let errDict, let msg = errDict[NSAppleScript.errorMessage] as? String {
            throw NSError(domain: "GrooveDock", code: 5, userInfo: [NSLocalizedDescriptionKey: "Music.app Automation error: \(msg)"])
        }
        return (ratingsCount, playsCount)
    }
}
