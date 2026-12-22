import Foundation

struct IPodSyncResult: Equatable, Sendable {
    var added: Int
    var overwritten: Int = 0
    var skipped: Int
    var totalTracks: Int
}

struct IPodTrack: Identifiable, Equatable, Sendable {
    var id: UInt32
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var genre: String
    var composer: String
    var filetypeDesc: String
    var ipodPath: String
    var fileURL: URL?
    var fileExists: Bool
    var fileSize: UInt32
    var durationMs: UInt32
    var trackNumber: UInt32
    var totalTracks: UInt32
    var discNumber: UInt32
    var totalDiscs: UInt32
    var year: UInt32
    var bitrateKbps: UInt32
    var sampleRate: UInt16
    var playCount: UInt32
    var rating: UInt8
    var lastPlayedMac: UInt32
    var dateAddedMac: UInt32
    var compilation: Bool = false
    var soundCheck: UInt32 = 0
    var skipCount: UInt32 = 0
    var skipWhenShuffling: Bool = false
    var rememberPosition: Bool = false
    var hasLyricsFlag: Bool = false

    var stars: Int { min(5, max(0, Int(rating) / 20)) }
    var isAudiobookMode: Bool { skipWhenShuffling && rememberPosition }
    var effectiveAlbumArtist: String {
        let trimmed = albumArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? artist : trimmed
    }
    var albumKey: String { "\(effectiveAlbumArtist.lowercased())|\(album.lowercased())" }
    var durationFormatted: String {
        let totalSec = Int(durationMs / 1000)
        return String(format: "%d:%02d", totalSec / 60, totalSec % 60)
    }
}

struct IPodTrackMetadataPatch: Equatable, Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var genre: String?
    var composer: String?
    var year: UInt32?
    var trackNumber: UInt32?
    var totalTracks: UInt32?
    var discNumber: UInt32?
    var totalDiscs: UInt32?
    var rating: UInt8?
    var compilation: Bool?
    var skipWhenShuffling: Bool?
    var rememberPosition: Bool?
    var soundCheck: UInt32?
}

struct IPodTrackTelemetryPatch: Equatable, Sendable {
    var playCount: UInt32?
    var skipCount: UInt32?
    var lastPlayedMac: UInt32?
    var rating: UInt8?
}

struct IPodClickWheelDelta: Equatable, Sendable {
    var deltaPlays: UInt32
    var deltaSkips: UInt32
    var lastPlayedMac: UInt32
    var rating: UInt8?
}

struct IPodRankedStat: Identifiable, Equatable, Sendable {
    var id: String { "\(title)|\(subtitle)" }
    var title: String
    var subtitle: String
    var plays: Int
    var trackCount: Int
    var listeningSeconds: Double
}

struct IPodListeningStats: Equatable, Sendable {
    var totalTracks: Int
    var playedTracksCount: Int
    var totalPlays: Int
    var totalLibrarySeconds: Double
    var totalListeningSeconds: Double
    var ratedTracksCount: Int
    var soundCheckTracksCount: Int
    var audiobookTracksCount: Int
    var topArtists: [IPodRankedStat]
    var topAlbums: [IPodRankedStat]
    var topTracks: [IPodRankedStat]
    var topGenres: [IPodRankedStat]
}

struct IPodPlaylist: Identifiable, Equatable, Sendable {
    var id: UInt64
    var name: String
    var isMaster: Bool
    var isSmart: Bool
    var trackIDs: [UInt32]
}

struct IPodLibrary: Equatable, Sendable {
    var tracks: [IPodTrack]
    var playlists: [IPodPlaylist]
}

struct IPodDeviceInfo: Equatable, Sendable {
    var volumeURL: URL
    var name: String
    var fileSystem: String
    var totalBytes: Int64
    var freeBytes: Int64
    var audioBytes: Int64
    var modelNumber: String
    var firmwareVersion: String
    var serialNumber: String
    var boardName: String
    var firewireGUID: String
    var hasPendingPlayCounts: Bool
    var pendingOTGCount: Int
}

struct IPodHealthReport: Equatable, Sendable {
    var totalDBTracks: Int
    var missingTrackIDs: [UInt32]
    var orphanedFiles: [URL]
    var orphanedBytes: Int64
    var unlinkedAlbumTracks: Int = 0
    var hasPendingPlayCounts: Bool
    var pendingOTGCount: Int

    var isHealthy: Bool {
        missingTrackIDs.isEmpty && orphanedFiles.isEmpty && unlinkedAlbumTracks == 0 && !hasPendingPlayCounts && pendingOTGCount == 0
    }
}

struct IPodBackupSnapshot: Identifiable, Equatable, Sendable {
    var id: String { url.lastPathComponent }
    var name: String
    var url: URL
    var date: Date
    var sizeBytes: Int64

    var isInitialBackup: Bool {
        let filename = url.lastPathComponent
        return filename == "iTunesDB.clickwheel.bak" || filename == "iTunesDB.groovedock.bak"
    }

    var isAutomaticBackup: Bool {
        IPod.isAutomaticSnapshotFilename(url.lastPathComponent)
    }
}

struct IPodNote: Identifiable, Equatable, Sendable {
    var id: String { url.standardizedFileURL.path }
    var name: String
    var url: URL
    var content: String
}

enum IPod {
    static let macEpochOffset: UInt32 = 2_082_844_800
    private static let audioExtensions: Set<String> = ["m4a", "mp4", "aac", "mp3", "wav", "alac", "aiff", "aif"]

    static func date(fromMacTimestamp macTimestamp: UInt32) -> Date? {
        guard macTimestamp > macEpochOffset else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(macTimestamp - macEpochOffset))
    }

    static func macTimestamp(from date: Date) -> UInt32 {
        let secs = Int64(date.timeIntervalSince1970.rounded()) + Int64(macEpochOffset)
        return secs > 0 ? UInt32(clamping: secs) : 0
    }

    static func connectedVolumes() -> [URL] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsInternalKey]
        guard let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else { return [] }
        return volumes.filter { url in
            url.path != "/" && resolveCaseInsensitiveChild(in: url, named: "iPod_Control") != nil
        }
    }

    static func isIPodVolume(_ url: URL) -> Bool {
        resolveCaseInsensitiveChild(in: url, named: "iPod_Control") != nil
    }

    // MARK: - Device Info & Health

    static func deviceInfo(for volumeURL: URL) -> IPodDeviceInfo {
        var freshURL = URL(fileURLWithPath: volumeURL.path)
        freshURL.removeAllCachedResourceValues()
        let vals = try? freshURL.resourceValues(forKeys: [.volumeNameKey, .volumeLocalizedFormatDescriptionKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        let fsAttrs = try? FileManager.default.attributesOfFileSystem(forPath: volumeURL.path)
        let name = vals?.volumeName ?? volumeURL.lastPathComponent
        let fs = vals?.volumeLocalizedFormatDescription ?? "USB Storage"
        let total = (fsAttrs?[.systemSize] as? NSNumber)?.int64Value ?? Int64(vals?.volumeTotalCapacity ?? 0)
        let free = (fsAttrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? Int64(vals?.volumeAvailableCapacity ?? 0)

        var audioBytes: Int64 = 0
        if let control = resolveCaseInsensitiveChild(in: volumeURL, named: "iPod_Control"),
           let music = resolveCaseInsensitiveChild(in: control, named: "Music"),
           let enumerator = FileManager.default.enumerator(at: music, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: []) {
            for case let file as URL in enumerator {
                if file.lastPathComponent.hasPrefix(".") {
                    enumerator.skipDescendants()
                    continue
                }
                if let r = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), r.isRegularFile == true {
                    audioBytes += Int64(r.fileSize ?? 0)
                }
            }
        }

        var model = "", firmware = "", serial = "", board = "", guid = ""
        if let control = resolveCaseInsensitiveChild(in: volumeURL, named: "iPod_Control"),
           let deviceDir = resolveCaseInsensitiveChild(in: control, named: "Device"),
           let sysInfoURL = resolveCaseInsensitiveChild(in: deviceDir, named: "SysInfo"),
           let text = try? String(contentsOf: sysInfoURL, encoding: .ascii) {
            for raw in text.components(separatedBy: .newlines) {
                let parts = raw.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2 else { continue }
                switch parts[0] {
                case "ModelNumStr": model = parts[1]
                case "visibleBuildID": firmware = Self.cleanSysInfoHexText(parts[1])
                case "buildID" where firmware.isEmpty: firmware = parts[1]
                case "pszSerialNumber": serial = parts[1]
                case "BoardHwName": board = parts[1]
                case "FirewireGuid": guid = parts[1]
                default: break
                }
            }
        }

        let itunesDir = resolveCaseInsensitiveChild(in: volumeURL, named: "iPod_Control")
            .flatMap { resolveCaseInsensitiveChild(in: $0, named: "iTunes") }
        let hasPLC = itunesDir.flatMap { resolveCaseInsensitiveChild(in: $0, named: "Play Counts") } != nil
        let otgCount = itunesDir.map { findOTGFiles(in: $0).count } ?? 0

        return IPodDeviceInfo(
            volumeURL: volumeURL,
            name: name,
            fileSystem: fs,
            totalBytes: total,
            freeBytes: free,
            audioBytes: audioBytes,
            modelNumber: model,
            firmwareVersion: firmware,
            serialNumber: serial,
            boardName: board,
            firewireGUID: guid,
            hasPendingPlayCounts: hasPLC,
            pendingOTGCount: otgCount
        )
    }

    private static func cleanSysInfoHexText(_ value: String) -> String {
        if let paren = value.range(of: "("), let close = value.range(of: ")", range: paren.upperBound..<value.endIndex) {
            return String(value[paren.upperBound..<close.lowerBound])
        }
        return value
    }

    static func scanHealth(on volumeURL: URL) throws -> IPodHealthReport {
        let library = try loadLibrary(from: volumeURL)
        let missing = library.tracks.filter { !$0.fileExists }.map(\.id)
        let knownPaths = Set(library.tracks.compactMap { $0.fileURL?.standardizedFileURL.path.lowercased() })

        var orphans = [URL]()
        var orphanBytes: Int64 = 0
        if let control = resolveCaseInsensitiveChild(in: volumeURL, named: "iPod_Control"),
           let music = resolveCaseInsensitiveChild(in: control, named: "Music"),
           let enumerator = FileManager.default.enumerator(at: music, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: []) {
            for case let file as URL in enumerator {
                if file.lastPathComponent.hasPrefix(".") {
                    enumerator.skipDescendants()
                    continue
                }
                guard audioExtensions.contains(file.pathExtension.lowercased()) else { continue }
                let key = file.standardizedFileURL.path.lowercased()
                if !knownPaths.contains(key) {
                    orphans.append(file)
                    let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    orphanBytes += Int64(size)
                }
            }
        }
        orphans.sort { $0.path < $1.path }

        let itunesDir = resolveCaseInsensitiveChild(in: volumeURL, named: "iPod_Control")
            .flatMap { resolveCaseInsensitiveChild(in: $0, named: "iTunes") }
        let hasPLC = itunesDir.flatMap { resolveCaseInsensitiveChild(in: $0, named: "Play Counts") } != nil
        let otgCount = itunesDir.map { findOTGFiles(in: $0).count } ?? 0
        let unlinked = itunesDir
            .flatMap { resolveCaseInsensitiveChild(in: $0, named: "iTunesDB") }
            .flatMap { try? Data(contentsOf: $0) }
            .map { countUnlinkedAlbumTracks(in: $0) } ?? 0

        return IPodHealthReport(
            totalDBTracks: library.tracks.count,
            missingTrackIDs: missing,
            orphanedFiles: orphans,
            orphanedBytes: orphanBytes,
            unlinkedAlbumTracks: unlinked,
            hasPendingPlayCounts: hasPLC,
            pendingOTGCount: otgCount
        )
    }

    // MARK: - Load Library & Playlists

    static func loadLibrary(from volumeURL: URL) throws -> IPodLibrary {
        guard let control = resolveCaseInsensitiveChild(in: volumeURL, named: "iPod_Control"),
              let itunes = resolveCaseInsensitiveChild(in: control, named: "iTunes"),
              let dbURL = resolveCaseInsensitiveChild(in: itunes, named: "iTunesDB"),
              FileManager.default.fileExists(atPath: dbURL.path) else {
            return IPodLibrary(tracks: [], playlists: [])
        }
        let data = try Data(contentsOf: dbURL)
        guard data.count >= 32, data.readASCII(at: 0) == "mhbd" else {
            throw ipodError("Invalid iTunesDB header on iPod.")
        }
        let headerLen = Int(data.readUInt32LE(at: 4))
        let sectionCount = Int(data.readUInt32LE(at: 20))
        var cursor = headerLen
        var tracks = [IPodTrack]()
        var playlists = [IPodPlaylist]()

        for _ in 0..<sectionCount {
            guard cursor + 16 <= data.count, data.readASCII(at: cursor) == "mhsd" else { break }
            let secHeader = Int(data.readUInt32LE(at: cursor + 4))
            let secTotal = Int(data.readUInt32LE(at: cursor + 8))
            let secType = Int(data.readUInt32LE(at: cursor + 12))
            guard secHeader >= 16, secTotal >= secHeader, cursor + secTotal <= data.count else { break }
            let slice = Data(data[cursor ..< cursor + secTotal])
            if secType == 1 {
                tracks = readTracks(from: slice, secHeader: secHeader, volumeURL: volumeURL)
            } else if secType == 2, playlists.isEmpty {
                playlists = readPlaylists(from: slice, secHeader: secHeader)
            }
            cursor += secTotal
        }
        return IPodLibrary(tracks: tracks, playlists: playlists)
    }

    private static func readTracks(from section: Data, secHeader: Int, volumeURL: URL) -> [IPodTrack] {
        guard secHeader + 12 <= section.count, section.readASCII(at: secHeader) == "mhlt" else { return [] }
        let mhltHeader = Int(section.readUInt32LE(at: secHeader + 4))
        let count = Int(section.readUInt32LE(at: secHeader + 8))
        var pos = secHeader + mhltHeader
        var result = [IPodTrack]()
        result.reserveCapacity(count)
        var dirCache = [String: [String: URL]]()

        for _ in 0..<count {
            guard pos + 36 <= section.count, section.readASCII(at: pos) == "mhit" else { break }
            let hLen = Int(section.readUInt32LE(at: pos + 4))
            let tLen = Int(section.readUInt32LE(at: pos + 8))
            let mCount = Int(section.readUInt32LE(at: pos + 12))
            guard tLen >= hLen, pos + tLen <= section.count else { break }

            let id = section.readUInt32LE(at: pos + 16)
            let compilation = pos + 30 < section.count ? section[pos + 30] != 0 : false
            let rating = pos + 31 < section.count ? section[pos + 31] : 0
            let fileSize = pos + 40 <= section.count ? section.readUInt32LE(at: pos + 36) : 0
            let durationMs = pos + 44 <= section.count ? section.readUInt32LE(at: pos + 40) : 0
            let trackNumber = pos + 48 <= section.count ? section.readUInt32LE(at: pos + 44) : 0
            let totalTracks = pos + 52 <= section.count ? section.readUInt32LE(at: pos + 48) : 0
            let year = pos + 56 <= section.count ? section.readUInt32LE(at: pos + 52) : 0
            let bitrate = pos + 60 <= section.count ? section.readUInt32LE(at: pos + 56) : 0
            let srate = pos + 64 <= section.count ? section.readUInt16LE(at: pos + 62) : 44100
            let soundCheck = (hLen >= 80 && pos + 80 <= section.count) ? section.readUInt32LE(at: pos + 76) : 0
            let playCount = pos + 84 <= section.count ? section.readUInt32LE(at: pos + 80) : 0
            let lastPlay = pos + 92 <= section.count ? section.readUInt32LE(at: pos + 88) : 0
            let discNum = pos + 96 <= section.count ? section.readUInt32LE(at: pos + 92) : 0
            let totalDiscs = pos + 100 <= section.count ? section.readUInt32LE(at: pos + 96) : 0
            let dateAdded = pos + 108 <= section.count ? section.readUInt32LE(at: pos + 104) : 0
            let skipCount = (hLen >= 164 && pos + 160 <= section.count) ? section.readUInt32LE(at: pos + 156) : 0
            let skipWhenShuffling = (hLen >= 168 && pos + 166 <= section.count) ? section[pos + 165] != 0 : false
            let rememberPosition = (hLen >= 168 && pos + 167 <= section.count) ? section[pos + 166] != 0 : false
            let hasLyricsFlag = (hLen >= 180 && pos + 177 <= section.count) ? section[pos + 176] != 0 : false

            var strings = [Int: String]()
            var mPos = pos + hLen
            for _ in 0..<mCount {
                guard mPos + 16 <= pos + tLen, section.readASCII(at: mPos) == "mhod" else { break }
                let mHeader = Int(section.readUInt32LE(at: mPos + 4))
                let mTotal = Int(section.readUInt32LE(at: mPos + 8))
                let mType = Int(section.readUInt16LE(at: mPos + 12))
                guard mHeader >= 24, mTotal >= mHeader, mPos + mTotal <= pos + tLen else { break }
                if [1, 2, 3, 4, 5, 6, 12, 22].contains(mType), mTotal >= mHeader + 16 {
                    let sLen = Int(section.readUInt32LE(at: mPos + mHeader + 4))
                    let enc = section.readUInt32LE(at: mPos + mHeader + 8)
                    let strStart = mPos + mHeader + 16
                    if sLen > 0, strStart + sLen <= mPos + mTotal {
                        strings[mType] = decodeMhodString(section[strStart ..< (strStart + sLen)], encoding: enc)
                    }
                }
                mPos += mTotal
            }

            let ipodPath = strings[2] ?? ""
            let pathLookup = resolveIPodPathCached(ipodPath, volumeURL: volumeURL, dirCache: &dirCache)
            let resolved = pathLookup.url
            let exists = pathLookup.exists

            result.append(IPodTrack(
                id: id,
                title: strings[1] ?? "Track \(id)",
                artist: strings[4] ?? "Unknown Artist",
                album: strings[3] ?? "Unknown Album",
                albumArtist: strings[22] ?? "",
                genre: strings[5] ?? "",
                composer: strings[12] ?? "",
                filetypeDesc: strings[6] ?? "",
                ipodPath: ipodPath,
                fileURL: resolved,
                fileExists: exists,
                fileSize: fileSize,
                durationMs: durationMs,
                trackNumber: trackNumber,
                totalTracks: totalTracks,
                discNumber: discNum,
                totalDiscs: totalDiscs,
                year: year,
                bitrateKbps: bitrate,
                sampleRate: srate,
                playCount: playCount,
                rating: rating,
                lastPlayedMac: lastPlay,
                dateAddedMac: dateAdded,
                compilation: compilation,
                soundCheck: soundCheck,
                skipCount: skipCount,
                skipWhenShuffling: skipWhenShuffling,
                rememberPosition: rememberPosition,
                hasLyricsFlag: hasLyricsFlag
            ))
            pos += tLen
        }
        return result
    }

    private static func readPlaylists(from section: Data, secHeader: Int) -> [IPodPlaylist] {
        guard secHeader + 12 <= section.count, section.readASCII(at: secHeader) == "mhlp" else { return [] }
        let mhlpHeader = Int(section.readUInt32LE(at: secHeader + 4))
        let plCount = Int(section.readUInt32LE(at: secHeader + 8))
        var pos = secHeader + mhlpHeader
        var result = [IPodPlaylist]()

        for idx in 0..<plCount {
            guard pos + 24 <= section.count, section.readASCII(at: pos) == "mhyp" else { break }
            let pHeader = Int(section.readUInt32LE(at: pos + 4))
            let pTotal = Int(section.readUInt32LE(at: pos + 8))
            let mhodCount = Int(section.readUInt32LE(at: pos + 12))
            let mhipCount = Int(section.readUInt32LE(at: pos + 16))
            let isMaster = section[pos + 20] == 1
            let isPodcastList = pos + 44 <= section.count && section.readUInt16LE(at: pos + 42) == 1
            let plid = pos + 36 <= section.count ? section.readUInt64LE(at: pos + 28) : UInt64(idx + 1)
            guard pTotal >= pHeader, pos + pTotal <= section.count else { break }

            var name = isMaster ? "iPod Library" : "Playlist \(idx + 1)"
            var isSmart = isPodcastList
            var cPos = pos + pHeader
            for _ in 0..<mhodCount {
                guard cPos + 16 <= pos + pTotal, section.readASCII(at: cPos) == "mhod" else { break }
                let mHeader = Int(section.readUInt32LE(at: cPos + 4))
                let mTotal = Int(section.readUInt32LE(at: cPos + 8))
                let mType = Int(section.readUInt16LE(at: cPos + 12))
                guard mHeader >= 24, mTotal >= mHeader, cPos + mTotal <= pos + pTotal else { break }
                if mType == 50 || mType == 51 { isSmart = true }
                if mType == 1, mTotal >= mHeader + 16 {
                    let sLen = Int(section.readUInt32LE(at: cPos + mHeader + 4))
                    let enc = section.readUInt32LE(at: cPos + mHeader + 8)
                    let strStart = cPos + mHeader + 16
                    if sLen > 0, strStart + sLen <= cPos + mTotal {
                        name = decodeMhodString(section[strStart ..< (strStart + sLen)], encoding: enc)
                    }
                }
                cPos += mTotal
            }

            var trackIDs = [UInt32]()
            trackIDs.reserveCapacity(mhipCount)
            for _ in 0..<mhipCount {
                guard cPos + 28 <= pos + pTotal, section.readASCII(at: cPos) == "mhip" else { break }
                let len = Int(section.readUInt32LE(at: cPos + 8))
                trackIDs.append(section.readUInt32LE(at: cPos + 24))
                guard len >= 36, cPos + len <= pos + pTotal else { break }
                cPos += len
            }

            result.append(IPodPlaylist(id: plid, name: name, isMaster: isMaster, isSmart: isSmart, trackIDs: trackIDs))
            pos += pTotal
        }
        return result
    }

    // MARK: - Push / Add Tracks

    static func push(
        files: [(url: URL, info: MediaInfo)],
        to volumeURL: URL,
        initializeIfNeeded: Bool = false,
        overwrite: Bool = false,
        progress: @Sendable (Int, Int, String) -> Void = { _, _, _ in }
    ) throws -> IPodSyncResult {
        try pushWithTrackIDs(
            files: files,
            to: volumeURL,
            initializeIfNeeded: initializeIfNeeded,
            overwrite: overwrite,
            progress: progress
        ).result
    }

    static func pushWithTrackIDs(
        files: [(url: URL, info: MediaInfo)],
        to volumeURL: URL,
        initializeIfNeeded: Bool = false,
        overwrite: Bool = false,
        progress: @Sendable (Int, Int, String) -> Void = { _, _, _ in }
    ) throws -> (result: IPodSyncResult, trackIDs: [UInt32]) {
        let fm = FileManager.default
        let (controlDir, musicDir, itunesDir, musicFolders, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: initializeIfNeeded)
        let hadExistingDB = fm.fileExists(atPath: dbURL.path)
        let originalData = hadExistingDB ? try Data(contentsOf: dbURL) : makeEmptyDatabase(name: volumeURL.lastPathComponent)

        var parsed = try parseDatabase(originalData)
        var added = 0
        var overwritten = 0
        var skipped = 0
        var resolvedIDs = [UInt32]()
        resolvedIDs.reserveCapacity(files.count)
        var newMhits = Data()
        var newMhips = Data()
        var copiedFiles = [URL]()
        let macNow = currentMacTime()

        do {
            for (idx, entry) in files.enumerated() {
                let tags = entry.info.tags
                let title = (tags["title"]?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                    ?? entry.url.deletingPathExtension().lastPathComponent
                let artist = (tags["artist"] ?? tags["album_artist"] ?? "Unknown Artist").trimmingCharacters(in: .whitespacesAndNewlines)
                let album = (tags["album"] ?? "Unknown Album").trimmingCharacters(in: .whitespacesAndNewlines)
                let dedupKey = "\(artist.lowercased())|\(album.lowercased())|\(title.lowercased())"

                progress(idx, files.count, title)
                if let existing = parsed.tracks[dedupKey] {
                    if !overwrite {
                        skipped += 1
                        resolvedIDs.append(existing.trackID)
                        continue
                    }
                    if let existingFile = resolveIPodPath(existing.ipodPath, volumeURL: volumeURL),
                       existing.sectionIndex >= 0, existing.sectionIndex < parsed.sections.count {
                        try fm.createDirectory(at: existingFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                        if entry.url.standardizedFileURL != existingFile.standardizedFileURL {
                            let staging = existingFile.deletingLastPathComponent().appendingPathComponent(".gd-\(UUID().uuidString).tmp")
                            try fm.copyItem(at: entry.url, to: staging)
                            syncFile(at: staging)
                            if fm.fileExists(atPath: existingFile.path) {
                                _ = try fm.replaceItemAt(existingFile, withItemAt: staging)
                            } else {
                                try fm.moveItem(at: staging, to: existingFile)
                            }
                        }
                        let attrs = try fm.attributesOfItem(atPath: existingFile.path)
                        let fileSize = UInt32(clamping: (attrs[.size] as? NSNumber)?.uint64Value ?? 0)
                        patchExistingMhit(
                            in: &parsed.sections[existing.sectionIndex],
                            at: existing.mhitOffset,
                            info: entry.info,
                            fileSize: fileSize,
                            macNow: macNow
                        )
                        overwritten += 1
                        resolvedIDs.append(existing.trackID)
                        continue
                    }
                }

                parsed.maxTrackID += 1
                parsed.maxPlaylistOrderID += 1
                let trackID = parsed.maxTrackID
                let folder = musicFolders[Int(trackID) % musicFolders.count]
                let ext = entry.url.pathExtension.isEmpty ? "m4a" : entry.url.pathExtension.lowercased()
                let destURL = uniqueTrackDestination(in: folder, seed: trackID, ext: ext)

                try fm.copyItem(at: entry.url, to: destURL)
                syncFile(at: destURL)
                copiedFiles.append(destURL)

                let attrs = try fm.attributesOfItem(atPath: destURL.path)
                let fileSize = UInt32(clamping: (attrs[.size] as? NSNumber)?.uint64Value ?? 0)
                let ipodPath = ":\(controlDir.lastPathComponent):\(musicDir.lastPathComponent):\(folder.lastPathComponent):\(destURL.lastPathComponent)"
                let dbid = nextDBID(seed: trackID, timestamp: macNow)

                newMhits.append(makeMhit(
                    trackID: trackID,
                    dbid: dbid,
                    ipodPath: ipodPath,
                    title: title,
                    artist: artist,
                    album: album,
                    info: entry.info,
                    fileSize: fileSize,
                    ext: ext,
                    macNow: macNow
                ))
                newMhips.append(makeMhip(
                    orderID: parsed.maxPlaylistOrderID,
                    trackID: trackID,
                    position: UInt32(parsed.songCount + added + 1),
                    macNow: macNow
                ))
                parsed.tracks[dedupKey] = ExistingTrack(trackID: trackID, sectionIndex: -1, mhitOffset: 0, ipodPath: ipodPath)
                resolvedIDs.append(trackID)
                added += 1
            }

            if added > 0 || overwritten > 0 || !hadExistingDB {
                let updatedData = try spliceDatabase(parsed: parsed, addedCount: added, newMhits: newMhits, newMhips: newMhips)
                if hadExistingDB { ensureDefaultBackup(originalData: originalData, itunesDir: itunesDir) }
                try writeDatabaseAtomically(updatedData, to: dbURL, in: itunesDir)
            }
        } catch {
            for file in copiedFiles { try? fm.removeItem(at: file) }
            throw error
        }

        progress(files.count, files.count, "Done")
        let res = IPodSyncResult(added: added, overwritten: overwritten, skipped: skipped, totalTracks: parsed.songCount + added)
        return (res, resolvedIDs)
    }

    // MARK: - Delete Tracks

    @discardableResult
    static func deleteTracks(ids: Set<UInt32>, from volumeURL: URL, deleteFiles: Bool = true) throws -> Int {
        guard !ids.isEmpty else { return 0 }
        _ = try? syncPlayCountsAndOTG(on: volumeURL)
        let (_, _, itunesDir, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return 0 }
        let originalData = try Data(contentsOf: dbURL)
        let parsed = try parseDatabase(originalData)

        var removedCount = 0
        var filesToRemove = [URL]()
        var updatedSections = [Data]()

        for section in parsed.sections {
            let secHeader = Int(section.readUInt32LE(at: 4))
            let secType = Int(section.readUInt32LE(at: 12))
            if secType == 1 {
                let filtered = try removeTracksFromSection(section, secHeader: secHeader, ids: ids, volumeURL: volumeURL)
                removedCount = filtered.removedCount
                filesToRemove = filtered.removedFiles
                updatedSections.append(filtered.data)
            } else if (secType == 2 || secType == 3), secHeader + 12 <= section.count, section.readASCII(at: secHeader) == "mhlp" {
                updatedSections.append(removeTracksFromPlaylists(section, secHeader: secHeader, ids: ids))
            } else {
                updatedSections.append(section)
            }
        }

        guard removedCount > 0 else { return 0 }
        ensureDefaultBackup(originalData: originalData, itunesDir: itunesDir)
        if deleteFiles {
            _ = try? createSnapshotIfChanged(on: volumeURL, label: "pre-delete")
        }
        let finalData = assembleDatabase(mhbdHeader: parsed.mhbdHeader, sections: updatedSections)
        try writeDatabaseAtomically(finalData, to: dbURL, in: itunesDir)

        if deleteFiles {
            for file in filesToRemove { try? FileManager.default.removeItem(at: file) }
        }
        return removedCount
    }

    // MARK: - Playlist Management

    @discardableResult
    static func createPlaylist(name: String, trackIDs: [UInt32], on volumeURL: URL) throws -> UInt64 {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ipodError("Playlist name cannot be empty.") }
        let (_, _, itunesDir, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        let originalData = FileManager.default.fileExists(atPath: dbURL.path)
            ? try Data(contentsOf: dbURL)
            : makeEmptyDatabase(name: volumeURL.lastPathComponent)
        var parsed = try parseDatabase(originalData)
        let macNow = currentMacTime()
        let plid = nextDBID(seed: UInt32.random(in: 1...0xFFFF_FFFF), timestamp: macNow)
        let newMhyp = makePlaylistMhyp(name: trimmed, playlistID: plid, isMaster: false, trackIDs: trackIDs, orderSeed: &parsed.maxPlaylistOrderID, macNow: macNow)

        var updatedSections = [Data]()
        for var section in parsed.sections {
            let secHeader = Int(section.readUInt32LE(at: 4))
            let secType = Int(section.readUInt32LE(at: 12))
            if (secType == 2 || secType == 3), secHeader + 12 <= section.count, section.readASCII(at: secHeader) == "mhlp" {
                let oldCount = section.readUInt32LE(at: secHeader + 8)
                section.writeUInt32LE(oldCount + 1, at: secHeader + 8)
                section.append(newMhyp)
                section.writeUInt32LE(UInt32(section.count), at: 8)
            }
            updatedSections.append(section)
        }

        ensureDefaultBackup(originalData: originalData, itunesDir: itunesDir)
        try writeDatabaseAtomically(assembleDatabase(mhbdHeader: parsed.mhbdHeader, sections: updatedSections), to: dbURL, in: itunesDir)
        return plid
    }

    @discardableResult
    static func upsertPlaylist(name: String, trackIDs: [UInt32], on volumeURL: URL) throws -> UInt64 {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ipodError("Playlist name cannot be empty.") }
        let existing = try loadLibrary(from: volumeURL).playlists
        if let match = existing.first(where: { !$0.isMaster && !$0.isSmart && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            try updatePlaylistTracks(playlistID: match.id, trackIDs: trackIDs, on: volumeURL)
            return match.id
        }
        return try createPlaylist(name: trimmed, trackIDs: trackIDs, on: volumeURL)
    }

    // MARK: - On-Device Metadata, Ratings, Sound Check & Audiobook Mode

    @discardableResult
    static func updateTracksMetadata(ids: Set<UInt32>, patch: IPodTrackMetadataPatch, on volumeURL: URL) throws -> Int {
        guard !ids.isEmpty else { return 0 }
        _ = try? syncPlayCountsAndOTG(on: volumeURL)
        let (_, _, itunesDir, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return 0 }
        let originalData = try Data(contentsOf: dbURL)
        let parsed = try parseDatabase(originalData)
        let macNow = currentMacTime()

        var updatedCount = 0
        var updatedSections = [Data]()

        for section in parsed.sections {
            let secHeader = Int(section.readUInt32LE(at: 4))
            let secType = Int(section.readUInt32LE(at: 12))
            if secType == 1, secHeader + 12 <= section.count, section.readASCII(at: secHeader) == "mhlt" {
                let res = patchTracksInSection(section, secHeader: secHeader, ids: ids, patch: patch, macNow: macNow)
                updatedCount = res.updatedCount
                updatedSections.append(res.data)
            } else {
                updatedSections.append(section)
            }
        }

        guard updatedCount > 0 else { return 0 }
        ensureDefaultBackup(originalData: originalData, itunesDir: itunesDir)
        try writeDatabaseAtomically(assembleDatabase(mhbdHeader: parsed.mhbdHeader, sections: updatedSections), to: dbURL, in: itunesDir)
        return updatedCount
    }

    @discardableResult
    static func applySoundCheck(_ valuesByTrackID: [UInt32: UInt32], on volumeURL: URL) throws -> Int {
        guard !valuesByTrackID.isEmpty else { return 0 }
        _ = try? syncPlayCountsAndOTG(on: volumeURL)
        let (_, _, itunesDir, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return 0 }
        let originalData = try Data(contentsOf: dbURL)
        var parsed = try parseDatabase(originalData)
        guard let secIdx = parsed.trackSectionIndex else { return 0 }

        var count = 0
        let macNow = currentMacTime()
        for entry in scanOrderedMhitOffsets(in: parsed.sections[secIdx]) {
            guard let sc = valuesByTrackID[entry.trackID], sc > 0 else { continue }
            let pos = entry.offset
            let hLen = Int(parsed.sections[secIdx].readUInt32LE(at: pos + 4))
            guard hLen >= 80, pos + 80 <= parsed.sections[secIdx].count else { continue }
            parsed.sections[secIdx].writeUInt32LE(sc, at: pos + 76)
            parsed.sections[secIdx].writeUInt32LE(macNow, at: pos + 32)
            count += 1
        }
        guard count > 0 else { return 0 }
        ensureDefaultBackup(originalData: originalData, itunesDir: itunesDir)
        try writeDatabaseAtomically(assembleDatabase(mhbdHeader: parsed.mhbdHeader, sections: parsed.sections), to: dbURL, in: itunesDir)
        return count
    }

    @discardableResult
    static func applyTrackTelemetry(_ patchesByTrackID: [UInt32: IPodTrackTelemetryPatch], on volumeURL: URL) throws -> Int {
        guard !patchesByTrackID.isEmpty else { return 0 }
        let (_, _, itunesDir, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return 0 }
        let originalData = try Data(contentsOf: dbURL)
        var parsed = try parseDatabase(originalData)
        guard let secIdx = parsed.trackSectionIndex else { return 0 }

        var count = 0
        let macNow = currentMacTime()
        for entry in scanOrderedMhitOffsets(in: parsed.sections[secIdx]) {
            guard let patch = patchesByTrackID[entry.trackID] else { continue }
            let pos = entry.offset
            let hLen = Int(parsed.sections[secIdx].readUInt32LE(at: pos + 4))
            guard hLen >= 92, pos + hLen <= parsed.sections[secIdx].count else { continue }

            var changed = false
            if let plays = patch.playCount, parsed.sections[secIdx].readUInt32LE(at: pos + 80) != plays {
                parsed.sections[secIdx].writeUInt32LE(plays, at: pos + 80)
                parsed.sections[secIdx].writeUInt32LE(plays, at: pos + 84)
                if plays > 0 && hLen >= 180 { parsed.sections[secIdx][pos + 178] = 1 }
                changed = true
            }
            if let lastPlayed = patch.lastPlayedMac, lastPlayed > 0, parsed.sections[secIdx].readUInt32LE(at: pos + 88) != lastPlayed {
                parsed.sections[secIdx].writeUInt32LE(lastPlayed, at: pos + 88)
                if hLen >= 180 { parsed.sections[secIdx][pos + 178] = 1 }
                changed = true
            }
            if let skips = patch.skipCount, hLen >= 164, parsed.sections[secIdx].readUInt32LE(at: pos + 156) != skips {
                parsed.sections[secIdx].writeUInt32LE(skips, at: pos + 156)
                changed = true
            }
            if let r = patch.rating, r <= 100, parsed.sections[secIdx][pos + 31] != r {
                parsed.sections[secIdx][pos + 31] = r
                changed = true
            }
            if changed {
                parsed.sections[secIdx].writeUInt32LE(macNow, at: pos + 32)
                count += 1
            }
        }

        guard count > 0 else { return 0 }
        ensureDefaultBackup(originalData: originalData, itunesDir: itunesDir)
        try writeDatabaseAtomically(assembleDatabase(mhbdHeader: parsed.mhbdHeader, sections: parsed.sections), to: dbURL, in: itunesDir)
        return count
    }

    static func deletePlaylist(id: UInt64, on volumeURL: URL) throws {
        let (_, _, itunesDir, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        let originalData = try Data(contentsOf: dbURL)
        let parsed = try parseDatabase(originalData)

        var updatedSections = [Data]()
        for section in parsed.sections {
            let secHeader = Int(section.readUInt32LE(at: 4))
            let secType = Int(section.readUInt32LE(at: 12))
            if (secType == 2 || secType == 3), secHeader + 12 <= section.count, section.readASCII(at: secHeader) == "mhlp" {
                updatedSections.append(try removePlaylistFromSection(section, secHeader: secHeader, targetID: id))
            } else {
                updatedSections.append(section)
            }
        }
        ensureDefaultBackup(originalData: originalData, itunesDir: itunesDir)
        try writeDatabaseAtomically(assembleDatabase(mhbdHeader: parsed.mhbdHeader, sections: updatedSections), to: dbURL, in: itunesDir)
    }

    static func updatePlaylistTracks(playlistID: UInt64, trackIDs: [UInt32], on volumeURL: URL) throws {
        let (_, _, itunesDir, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        let originalData = try Data(contentsOf: dbURL)
        var parsed = try parseDatabase(originalData)
        let macNow = currentMacTime()

        var mhips = Data()
        for (idx, tid) in trackIDs.enumerated() {
            parsed.maxPlaylistOrderID += 1
            mhips.append(makeMhip(orderID: parsed.maxPlaylistOrderID, trackID: tid, position: UInt32(idx + 1), macNow: macNow))
        }

        var updatedSections = [Data]()
        for section in parsed.sections {
            let secHeader = Int(section.readUInt32LE(at: 4))
            let secType = Int(section.readUInt32LE(at: 12))
            if (secType == 2 || secType == 3), secHeader + 12 <= section.count, section.readASCII(at: secHeader) == "mhlp" {
                updatedSections.append(try replacePlaylistItems(in: section, secHeader: secHeader, targetID: playlistID, newCount: UInt32(trackIDs.count), newMhips: mhips))
            } else {
                updatedSections.append(section)
            }
        }
        ensureDefaultBackup(originalData: originalData, itunesDir: itunesDir)
        try writeDatabaseAtomically(assembleDatabase(mhbdHeader: parsed.mhbdHeader, sections: updatedSections), to: dbURL, in: itunesDir)
    }

    // MARK: - Sync Play Counts & On-The-Go Playlists

    static func syncPlayCountsAndOTG(on volumeURL: URL) throws -> (updatedTracks: Int, savedOTGPlaylists: Int) {
        let detailed = try syncPlayCountsAndOTGDetailed(on: volumeURL)
        return (detailed.updatedTracks, detailed.savedOTGPlaylists)
    }

    static func syncPlayCountsAndOTGDetailed(on volumeURL: URL) throws -> (
        updatedTracks: Int,
        savedOTGPlaylists: Int,
        deltasByTrackID: [UInt32: IPodClickWheelDelta],
        createdOTGPlaylistNames: [String]
    ) {
        let (_, _, itunesDir, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return (0, 0, [:], []) }

        let plcURL = resolveCaseInsensitiveChild(in: itunesDir, named: "Play Counts")
        let otgFiles = findOTGFiles(in: itunesDir)
        guard plcURL != nil || !otgFiles.isEmpty else { return (0, 0, [:], []) }

        let originalData = try Data(contentsOf: dbURL)
        var parsed = try parseDatabase(originalData)
        guard let trackSecIdx = parsed.trackSectionIndex else { return (0, 0, [:], []) }

        var updatedTrackCount = 0
        var deltasByTrackID = [UInt32: IPodClickWheelDelta]()
        let orderedOffsets = scanOrderedMhitOffsets(in: parsed.sections[trackSecIdx])

        if let plcURL, let plcData = try? Data(contentsOf: plcURL), plcData.count >= 16 {
            let hLen = Int(plcData.readUInt32LE(at: 4))
            let entrySize = Int(plcData.readUInt32LE(at: 8))
            let entries = Int(plcData.readUInt32LE(at: 12))
            if hLen >= 16, entrySize >= 4, hLen + entrySize * entries <= plcData.count {
                let limit = min(entries, orderedOffsets.count)
                for i in 0..<limit {
                    let eOff = hLen + i * entrySize
                    let deltaPlays = plcData.readUInt32LE(at: eOff)
                    let lastPlayed = entrySize >= 8 ? plcData.readUInt32LE(at: eOff + 4) : 0
                    let bookmark = entrySize >= 12 ? plcData.readUInt32LE(at: eOff + 8) : 0
                    let rating = entrySize >= 16 ? plcData.readUInt32LE(at: eOff + 12) : 0
                    let deltaSkips = entrySize >= 24 ? plcData.readUInt32LE(at: eOff + 20) : 0
                    let lastSkip = entrySize >= 28 ? plcData.readUInt32LE(at: eOff + 24) : 0

                    if deltaPlays > 0 || lastPlayed > 0 || rating > 0 || deltaSkips > 0 || bookmark > 0 {
                        let mPos = orderedOffsets[i].offset
                        let tid = orderedOffsets[i].trackID
                        let mHeader = Int(parsed.sections[trackSecIdx].readUInt32LE(at: mPos + 4))
                        if deltaPlays > 0 {
                            let cur = parsed.sections[trackSecIdx].readUInt32LE(at: mPos + 80)
                            parsed.sections[trackSecIdx].writeUInt32LE(cur &+ deltaPlays, at: mPos + 80)
                            parsed.sections[trackSecIdx].writeUInt32LE(cur &+ deltaPlays, at: mPos + 84)
                        }
                        if lastPlayed > 0 {
                            parsed.sections[trackSecIdx].writeUInt32LE(lastPlayed, at: mPos + 88)
                            if mHeader >= 180 { parsed.sections[trackSecIdx][mPos + 178] = 1 }
                        }
                        if bookmark > 0 {
                            parsed.sections[trackSecIdx].writeUInt32LE(bookmark, at: mPos + 108)
                        }
                        let validRating: UInt8? = (rating > 0 && rating <= 100) ? UInt8(rating) : nil
                        if let validRating {
                            parsed.sections[trackSecIdx][mPos + 31] = validRating
                        }
                        if deltaSkips > 0, mHeader >= 164 {
                            let curSkip = parsed.sections[trackSecIdx].readUInt32LE(at: mPos + 156)
                            parsed.sections[trackSecIdx].writeUInt32LE(curSkip &+ deltaSkips, at: mPos + 156)
                        }
                        if lastSkip > 0, mHeader >= 164 {
                            parsed.sections[trackSecIdx].writeUInt32LE(lastSkip, at: mPos + 160)
                        }
                        deltasByTrackID[tid] = IPodClickWheelDelta(
                            deltaPlays: deltaPlays,
                            deltaSkips: deltaSkips,
                            lastPlayedMac: lastPlayed,
                            rating: validRating
                        )
                        updatedTrackCount += 1
                    }
                }
            }
        }

        let existingPlaylists = try loadLibrary(from: volumeURL).playlists
        var nextOTGNumber = 1
        while existingPlaylists.contains(where: { $0.name.caseInsensitiveCompare("On-The-Go \(nextOTGNumber)") == .orderedSame }) {
            nextOTGNumber += 1
        }

        var newOTGPlaylists = [Data]()
        var createdOTGNames = [String]()
        let macNow = currentMacTime()
        for otgFile in otgFiles {
            guard let otgData = try? Data(contentsOf: otgFile), otgData.count >= 20, otgData.readASCII(at: 0) == "mhpo" else { continue }
            let hLen = Int(otgData.readUInt32LE(at: 4))
            let itemSize = max(4, Int(otgData.readUInt32LE(at: 8)))
            let count = Int(otgData.readUInt32LE(at: 12))
            guard hLen >= 16, hLen + count * itemSize <= otgData.count else { continue }
            var tids = [UInt32]()
            for i in 0..<count {
                let idx = Int(otgData.readUInt32LE(at: hLen + i * itemSize))
                if idx >= 0 && idx < orderedOffsets.count {
                    tids.append(orderedOffsets[idx].trackID)
                }
            }
            if !tids.isEmpty {
                let otgName = "On-The-Go \(nextOTGNumber)"
                let plid = nextDBID(seed: UInt32(nextOTGNumber), timestamp: macNow)
                newOTGPlaylists.append(makePlaylistMhyp(name: otgName, playlistID: plid, isMaster: false, trackIDs: tids, orderSeed: &parsed.maxPlaylistOrderID, macNow: macNow))
                createdOTGNames.append(otgName)
                nextOTGNumber += 1
            }
        }

        if updatedTrackCount > 0 || !newOTGPlaylists.isEmpty {
            var updatedSections = [Data]()
            for var section in parsed.sections {
                let secHeader = Int(section.readUInt32LE(at: 4))
                let secType = Int(section.readUInt32LE(at: 12))
                if (secType == 2 || secType == 3), !newOTGPlaylists.isEmpty, secHeader + 12 <= section.count, section.readASCII(at: secHeader) == "mhlp" {
                    let oldCount = section.readUInt32LE(at: secHeader + 8)
                    section.writeUInt32LE(oldCount + UInt32(newOTGPlaylists.count), at: secHeader + 8)
                    for pl in newOTGPlaylists { section.append(pl) }
                    section.writeUInt32LE(UInt32(section.count), at: 8)
                }
                updatedSections.append(section)
            }
            ensureDefaultBackup(originalData: originalData, itunesDir: itunesDir)
            try writeDatabaseAtomically(assembleDatabase(mhbdHeader: parsed.mhbdHeader, sections: updatedSections), to: dbURL, in: itunesDir)
        }

        if let plcURL { try? FileManager.default.removeItem(at: plcURL) }
        for otg in otgFiles { try? FileManager.default.removeItem(at: otg) }
        return (updatedTrackCount, newOTGPlaylists.count, deltasByTrackID, createdOTGNames)
    }

    // MARK: - Repair & Rebuild

    static func repairDatabase(
        on volumeURL: URL,
        orphanInfos: [(url: URL, info: MediaInfo)],
        deleteUnreadableOrphans: [URL] = []
    ) throws -> (prunedDead: Int, recoveredOrphans: Int, syncedOTG: Int) {
        _ = try? createSnapshotIfChanged(on: volumeURL, label: "pre-repair")
        let otgSync = try syncPlayCountsAndOTG(on: volumeURL)
        let report = try scanHealth(on: volumeURL)
        let pruned = try deleteTracks(ids: Set(report.missingTrackIDs), from: volumeURL, deleteFiles: false)

        let (_, _, itunesDir, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        if orphanInfos.isEmpty && report.unlinkedAlbumTracks > 0 && FileManager.default.fileExists(atPath: dbURL.path) {
            let originalData = try Data(contentsOf: dbURL)
            let parsed = try parseDatabase(originalData)
            let updatedData = assembleDatabase(mhbdHeader: parsed.mhbdHeader, sections: parsed.sections)
            try writeDatabaseAtomically(updatedData, to: dbURL, in: itunesDir)
        }
        var recovered = 0
        if !orphanInfos.isEmpty {
            let (controlDir, _, _, _, _) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
            let originalData = FileManager.default.fileExists(atPath: dbURL.path)
                ? try Data(contentsOf: dbURL)
                : makeEmptyDatabase(name: volumeURL.lastPathComponent)
            var parsed = try parseDatabase(originalData)
            let macNow = currentMacTime()
            var newMhits = Data()
            var newMhips = Data()

            for entry in orphanInfos {
                guard let relPath = relativeIPodColonPath(for: entry.url, volumeURL: volumeURL, controlName: controlDir.lastPathComponent) else { continue }
                let tags = entry.info.tags
                let title = (tags["title"]?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                    ?? entry.url.deletingPathExtension().lastPathComponent
                let artist = (tags["artist"] ?? tags["album_artist"] ?? "Unknown Artist").trimmingCharacters(in: .whitespacesAndNewlines)
                let album = (tags["album"] ?? "Unknown Album").trimmingCharacters(in: .whitespacesAndNewlines)

                parsed.maxTrackID += 1
                parsed.maxPlaylistOrderID += 1
                let trackID = parsed.maxTrackID
                let attrs = try FileManager.default.attributesOfItem(atPath: entry.url.path)
                let fileSize = UInt32(clamping: (attrs[.size] as? NSNumber)?.uint64Value ?? 0)
                let ext = entry.url.pathExtension.lowercased()
                let dbid = nextDBID(seed: trackID, timestamp: macNow)

                newMhits.append(makeMhit(trackID: trackID, dbid: dbid, ipodPath: relPath, title: title, artist: artist, album: album, info: entry.info, fileSize: fileSize, ext: ext, macNow: macNow))
                newMhips.append(makeMhip(orderID: parsed.maxPlaylistOrderID, trackID: trackID, position: UInt32(parsed.songCount + recovered + 1), macNow: macNow))
                recovered += 1
            }

            if recovered > 0 {
                let updatedData = try spliceDatabase(parsed: parsed, addedCount: recovered, newMhits: newMhits, newMhips: newMhips)
                try writeDatabaseAtomically(updatedData, to: dbURL, in: itunesDir)
            }
        }

        for bad in deleteUnreadableOrphans { try? FileManager.default.removeItem(at: bad) }
        return (pruned, recovered, otgSync.savedOTGPlaylists)
    }

    // MARK: - Backup / Extract to Mac & Snapshots

    static func extractTracks(
        _ tracks: [IPodTrack],
        to destinationRoot: URL,
        overwrite: Bool = false,
        progress: @Sendable (Int, Int, String) -> Void = { _, _, _ in }
    ) throws -> (copied: Int, skipped: Int) {
        let fm = FileManager.default
        var copied = 0, skipped = 0
        for (idx, track) in tracks.enumerated() {
            progress(idx, tracks.count, track.title)
            guard let src = track.fileURL, fm.fileExists(atPath: src.path) else {
                skipped += 1
                continue
            }
            let artistFolder = Conversion.component(track.albumArtist.isEmpty ? track.artist : track.albumArtist)
            let albumFolder = Conversion.component(track.album)
            let discPrefix = track.discNumber > 0 && track.totalDiscs > 1 ? String(format: "%02u-", track.discNumber) : ""
            let trackPrefix = track.trackNumber > 0 ? String(format: "%02u ", track.trackNumber) : ""
            let ext = src.pathExtension.isEmpty ? "m4a" : src.pathExtension.lowercased()
            let fileName = discPrefix + trackPrefix + Conversion.component(track.title) + "." + ext
            let dest = destinationRoot.appendingPathComponent(artistFolder).appendingPathComponent(albumFolder).appendingPathComponent(fileName)

            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: dest.path) {
                if !overwrite { skipped += 1; continue }
                let tmp = dest.deletingLastPathComponent().appendingPathComponent(".extract-\(UUID().uuidString).\(ext)")
                try fm.copyItem(at: src, to: tmp)
                _ = try fm.replaceItemAt(dest, withItemAt: tmp)
            } else {
                try fm.copyItem(at: src, to: dest)
            }
            copied += 1
        }
        progress(tracks.count, tracks.count, "Done")
        return (copied, skipped)
    }

    static let maxAutomaticSnapshots = 20
    static let automaticSnapshotLabels: Set<String> = ["auto", "pre-repair", "pre-restore", "pre-sync", "pre-delete"]
    static let dailyAutoSnapshotInterval: TimeInterval = 24 * 60 * 60

    static func isAutomaticSnapshotFilename(_ filename: String) -> Bool {
        let lower = filename.lowercased()
        return automaticSnapshotLabels.contains { lower.hasSuffix("-\($0).bak") }
    }

    @discardableResult
    static func createSnapshot(on volumeURL: URL, label: String = "manual", now: Date = Date()) throws -> IPodBackupSnapshot {
        let (_, _, itunesDir, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        guard FileManager.default.fileExists(atPath: dbURL.path) else {
            throw ipodError("No iTunesDB found on iPod to back up.")
        }
        let backupsDir = itunesDir.appendingPathComponent("Backups")
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let stamp = formatter.string(from: now)
        let dest = backupsDir.appendingPathComponent("iTunesDB-\(stamp)-\(label).bak")
        if FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.removeItem(at: dest) }
        try FileManager.default.copyItem(at: dbURL, to: dest)
        syncFile(at: dest)
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: dest.path)
        if automaticSnapshotLabels.contains(label.lowercased()) {
            pruneAutomaticSnapshots(in: backupsDir)
        }
        let size = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return IPodBackupSnapshot(name: dest.lastPathComponent, url: dest, date: now, sizeBytes: Int64(size))
    }

    @discardableResult
    static func createSnapshotIfChanged(on volumeURL: URL, label: String, now: Date = Date()) throws -> IPodBackupSnapshot? {
        let (_, _, _, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return nil }
        let currentData = try Data(contentsOf: dbURL)
        guard currentData.count >= 32 else { return nil }
        if let latest = listSnapshots(on: volumeURL).first,
           latest.sizeBytes == Int64(currentData.count),
           (try? Data(contentsOf: latest.url)) == currentData {
            return nil
        }
        return try createSnapshot(on: volumeURL, label: label, now: now)
    }

    @discardableResult
    static func ensureDailyAutoSnapshot(on volumeURL: URL, minimumInterval: TimeInterval = dailyAutoSnapshotInterval, now: Date = Date()) -> IPodBackupSnapshot? {
        if let latest = listSnapshots(on: volumeURL).first {
            let elapsed = now.timeIntervalSince(latest.date)
            if elapsed < minimumInterval && elapsed >= -60 {
                return nil
            }
        }
        return (try? createSnapshotIfChanged(on: volumeURL, label: "auto", now: now)) ?? nil
    }

    static func backupsDirectoryURL(on volumeURL: URL) -> URL? {
        guard let control = resolveCaseInsensitiveChild(in: volumeURL, named: "iPod_Control"),
              let itunes = resolveCaseInsensitiveChild(in: control, named: "iTunes") else {
            return nil
        }
        let backupsDir = resolveCaseInsensitiveChild(in: itunes, named: "Backups") ?? itunes.appendingPathComponent("Backups")
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: backupsDir.path, isDirectory: &isDir), isDir.boolValue {
            return backupsDir
        }
        return itunes
    }

    static func deleteSnapshot(_ snapshot: IPodBackupSnapshot, on volumeURL: URL) throws {
        guard !snapshot.isInitialBackup else {
            throw ipodError("The Initial Automatic Backup is protected and cannot be deleted.")
        }
        let (_, _, itunesDir, _, _) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        let backupsDir = itunesDir.appendingPathComponent("Backups").standardizedFileURL.resolvingSymlinksInPath()
        let targetURL = snapshot.url.standardizedFileURL.resolvingSymlinksInPath()
        guard targetURL.deletingLastPathComponent().path == backupsDir.path,
              targetURL.pathExtension.lowercased() == "bak" else {
            throw ipodError("Refusing to delete a snapshot outside iPod_Control/iTunes/Backups.")
        }
        guard FileManager.default.fileExists(atPath: targetURL.path) else {
            throw ipodError("Snapshot file no longer exists.")
        }
        try FileManager.default.removeItem(at: targetURL)
    }

    @discardableResult
    static func pruneAutomaticSnapshots(in backupsDir: URL, keepNewest: Int = maxAutomaticSnapshots) -> Int {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: backupsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: []
        ) else { return 0 }

        let autoFiles: [(url: URL, date: Date)] = files.compactMap { file in
            let name = file.lastPathComponent
            guard !name.hasPrefix("."), file.pathExtension.lowercased() == "bak" else { return nil }
            guard isAutomaticSnapshotFilename(name) else { return nil }
            let modDate = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            return (file, modDate)
        }
        .sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.url.lastPathComponent > $1.url.lastPathComponent
        }

        let keepCount = max(0, keepNewest)
        guard autoFiles.count > keepCount else { return 0 }
        var deleted = 0
        for entry in autoFiles[keepCount...] {
            if (try? fm.removeItem(at: entry.url)) != nil {
                deleted += 1
            }
        }
        return deleted
    }

    static func listSnapshots(on volumeURL: URL) -> [IPodBackupSnapshot] {
        guard let control = resolveCaseInsensitiveChild(in: volumeURL, named: "iPod_Control"),
              let itunes = resolveCaseInsensitiveChild(in: control, named: "iTunes") else { return [] }
        var snapshots = [IPodBackupSnapshot]()
        let defaultBak = itunes.appendingPathComponent("iTunesDB.clickwheel.bak")
        let legacyBak = itunes.appendingPathComponent("iTunesDB.groovedock.bak")
        if FileManager.default.fileExists(atPath: defaultBak.path) {
            let vals = try? defaultBak.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            snapshots.append(IPodBackupSnapshot(name: "Initial Automatic Backup", url: defaultBak, date: vals?.contentModificationDate ?? Date.distantPast, sizeBytes: Int64(vals?.fileSize ?? 0)))
        } else if FileManager.default.fileExists(atPath: legacyBak.path) {
            let vals = try? legacyBak.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            snapshots.append(IPodBackupSnapshot(name: "Initial Automatic Backup", url: legacyBak, date: vals?.contentModificationDate ?? Date.distantPast, sizeBytes: Int64(vals?.fileSize ?? 0)))
        }
        let backupsDir = itunes.appendingPathComponent("Backups")
        if let files = try? FileManager.default.contentsOfDirectory(at: backupsDir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: []) {
            for file in files where !file.lastPathComponent.hasPrefix(".") && file.pathExtension == "bak" {
                let vals = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                snapshots.append(IPodBackupSnapshot(name: file.deletingPathExtension().lastPathComponent, url: file, date: vals?.contentModificationDate ?? Date.distantPast, sizeBytes: Int64(vals?.fileSize ?? 0)))
            }
        }
        return snapshots.sorted { $0.date > $1.date }
    }

    static func restoreSnapshot(_ snapshot: IPodBackupSnapshot, on volumeURL: URL) throws {
        let (_, _, itunesDir, _, dbURL) = try prepareDirectories(on: volumeURL, initializeIfNeeded: false)
        let data = try Data(contentsOf: snapshot.url)
        guard data.count >= 32, data.readASCII(at: 0) == "mhbd" else {
            throw ipodError("Selected backup is not a valid iTunesDB file.")
        }
        try writeDatabaseAtomically(data, to: dbURL, in: itunesDir)
    }

    // MARK: - 4th-Gen Notes Manager (/Notes & Pocket Lyrics)

    static func listNotes(on volumeURL: URL) -> [IPodNote] {
        let notesDir = resolveCaseInsensitiveChild(in: volumeURL, named: "Notes") ?? volumeURL.appendingPathComponent("Notes")
        guard let enumerator = FileManager.default.enumerator(at: notesDir, includingPropertiesForKeys: [.isRegularFileKey], options: []) else { return [] }
        let baseComponents = notesDir.standardizedFileURL.pathComponents
        var notes = [IPodNote]()
        for case let url as URL in enumerator {
            if url.lastPathComponent.hasPrefix(".") {
                enumerator.skipDescendants()
                continue
            }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let ext = url.pathExtension.lowercased()
            guard ext == "txt" || ext.isEmpty || ext == "linx" else { continue }
            let content = (try? String(contentsOf: url, encoding: .utf8))
                ?? (try? String(contentsOf: url, encoding: .macOSRoman)) ?? ""
            let parts = Array(url.standardizedFileURL.deletingPathExtension().pathComponents.dropFirst(baseComponents.count))
            let display = parts.isEmpty ? url.deletingPathExtension().lastPathComponent : parts.joined(separator: "/")
            notes.append(IPodNote(name: display, url: url, content: content))
        }
        return notes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func saveNote(title: String, content: String, on volumeURL: URL) throws -> IPodNote {
        let segments = title
            .split(separator: "/")
            .map { Conversion.component(String($0)) }
            .filter { !$0.isEmpty }
        let safeSegments = segments.isEmpty ? ["Note"] : segments
        let notesDir = resolveCaseInsensitiveChild(in: volumeURL, named: "Notes") ?? volumeURL.appendingPathComponent("Notes")
        var dir = notesDir
        for folder in safeSegments.dropLast() {
            dir = dir.appendingPathComponent(folder)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let leaf = safeSegments.last!
        let url = dir.appendingPathComponent(leaf + ".txt")
        try Data(content.utf8).write(to: url, options: .atomic)
        syncFile(at: url)
        return IPodNote(name: safeSegments.joined(separator: "/"), url: url, content: content)
    }

    static func deleteNote(_ note: IPodNote) throws {
        try FileManager.default.removeItem(at: note.url)
    }

    static func formatPocketLyricsPages(
        title: String,
        artist: String,
        album: String,
        lyrics: String,
        baseStem: String,
        maxBytes: Int = 3900
    ) -> [(stem: String, content: String)] {
        let cleanLyrics = lyrics
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanLyrics.isEmpty else { return [] }

        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let qSong = title.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let playLink = "<a href=\"ipod:music?song=\(qSong)\">▶ Play: \(title)</a>"
        let metaLine = album.isEmpty ? artist : "\(artist) — \(album)"
        let firstHeader = "<title>\(String(title.prefix(48)))</title>\n\(metaLine)\n\(playLink)\n\n"
        let contHeader = "<title>\(String(title.prefix(40)))</title>\n"

        let lines = cleanLyrics.components(separatedBy: "\n")
        var chunks = [String]()
        var current = ""
        let bodyBudget = max(600, maxBytes - 260)

        for rawLine in lines {
            let line = rawLine
            let candidate = current.isEmpty ? line : (current + "\n" + line)
            if candidate.utf8.count <= bodyBudget {
                current = candidate
            } else {
                if !current.isEmpty { chunks.append(current) }
                if line.utf8.count <= bodyBudget {
                    current = line
                } else {
                    var slice = ""
                    for ch in line {
                        let next = slice + String(ch)
                        if next.utf8.count > bodyBudget {
                            if !slice.isEmpty { chunks.append(slice) }
                            slice = String(ch)
                        } else {
                            slice = next
                        }
                    }
                    current = slice
                }
            }
        }
        if !current.isEmpty { chunks.append(current) }
        guard !chunks.isEmpty else { return [] }

        if chunks.count == 1 {
            return [(baseStem, firstHeader + chunks[0])]
        }

        var pages = [(stem: String, content: String)]()
        for (idx, body) in chunks.enumerated() {
            let stem = idx == 0 ? baseStem : "\(baseStem) (\(idx + 1))"
            let header = idx == 0 ? firstHeader : "\(contHeader)(\(idx + 1)/\(chunks.count))\n\n"
            let footer: String
            if idx + 1 < chunks.count {
                let nextFile = "\(baseStem) (\(idx + 2)).txt"
                footer = "\n\n<a href=\"\(nextFile)\">Next Page (\(idx + 2)/\(chunks.count)) →</a>"
            } else {
                footer = "\n\n\(playLink)"
            }
            pages.append((stem, header + body + footer))
        }
        return pages
    }

    @discardableResult
    static func exportPocketLyrics(_ items: [(track: IPodTrack, lyrics: String)], on volumeURL: URL) throws -> [IPodNote] {
        var saved = [IPodNote]()
        for entry in items {
            let base = String(Conversion.component("\(entry.track.artist) - \(entry.track.title)").prefix(80))
            let pages = formatPocketLyricsPages(
                title: entry.track.title,
                artist: entry.track.artist,
                album: entry.track.album,
                lyrics: entry.lyrics,
                baseStem: base
            )
            for page in pages {
                saved.append(try saveNote(title: "Lyrics/\(page.stem)", content: page.content, on: volumeURL))
            }
        }
        return saved
    }

    // MARK: - Listening Stats ("iPod Wrapped")

    static func listeningStats(from tracks: [IPodTrack], limit: Int = 5) -> IPodListeningStats {
        var playedCount = 0
        var totalPlays = 0
        var libSeconds = 0.0
        var listenedSeconds = 0.0
        var ratedCount = 0
        var scCount = 0
        var abCount = 0

        struct Bucket {
            var title: String
            var subtitle: String
            var plays: Int = 0
            var count: Int = 0
            var seconds: Double = 0
        }
        var artists = [String: Bucket]()
        var albums = [String: Bucket]()
        var genres = [String: Bucket]()

        for t in tracks {
            let durSec = Double(t.durationMs) / 1000.0
            let plays = Int(t.playCount)
            let playedSec = durSec * Double(plays)
            libSeconds += durSec
            listenedSeconds += playedSec
            totalPlays += plays
            if plays > 0 { playedCount += 1 }
            if t.stars > 0 { ratedCount += 1 }
            if t.soundCheck > 0 { scCount += 1 }
            if t.isAudiobookMode { abCount += 1 }

            let artistName = t.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unknown Artist" : t.artist
            let aKey = artistName.lowercased()
            var aBucket = artists[aKey] ?? Bucket(title: artistName, subtitle: "")
            aBucket.plays += plays
            aBucket.count += 1
            aBucket.seconds += playedSec
            artists[aKey] = aBucket

            let albumName = t.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unknown Album" : t.album
            let albArtist = t.effectiveAlbumArtist.isEmpty ? artistName : t.effectiveAlbumArtist
            let bKey = "\(albArtist.lowercased())|\(albumName.lowercased())"
            var bBucket = albums[bKey] ?? Bucket(title: albumName, subtitle: albArtist)
            bBucket.plays += plays
            bBucket.count += 1
            bBucket.seconds += playedSec
            albums[bKey] = bBucket

            let genreName = t.genre.trimmingCharacters(in: .whitespacesAndNewlines)
            if !genreName.isEmpty {
                let gKey = genreName.lowercased()
                var gBucket = genres[gKey] ?? Bucket(title: genreName, subtitle: "")
                gBucket.plays += plays
                gBucket.count += 1
                gBucket.seconds += playedSec
                genres[gKey] = gBucket
            }
        }

        func rank(_ dict: [String: Bucket]) -> [IPodRankedStat] {
            dict.values
                .sorted {
                    if $0.plays != $1.plays { return $0.plays > $1.plays }
                    if $0.seconds != $1.seconds { return $0.seconds > $1.seconds }
                    if $0.count != $1.count { return $0.count > $1.count }
                    return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                .prefix(limit)
                .map {
                    IPodRankedStat(
                        title: $0.title,
                        subtitle: $0.subtitle.isEmpty ? "\($0.count) song\($0.count == 1 ? "" : "s")" : $0.subtitle,
                        plays: $0.plays,
                        trackCount: $0.count,
                        listeningSeconds: $0.seconds
                    )
                }
        }

        let topTracks = tracks
            .filter { $0.playCount > 0 || $0.stars > 0 }
            .sorted {
                if $0.playCount != $1.playCount { return $0.playCount > $1.playCount }
                if $0.rating != $1.rating { return $0.rating > $1.rating }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            .prefix(limit)
            .map {
                IPodRankedStat(
                    title: $0.title,
                    subtitle: $0.artist,
                    plays: Int($0.playCount),
                    trackCount: 1,
                    listeningSeconds: Double($0.durationMs) / 1000.0 * Double($0.playCount)
                )
            }

        return IPodListeningStats(
            totalTracks: tracks.count,
            playedTracksCount: playedCount,
            totalPlays: totalPlays,
            totalLibrarySeconds: libSeconds,
            totalListeningSeconds: listenedSeconds,
            ratedTracksCount: ratedCount,
            soundCheckTracksCount: scCount,
            audiobookTracksCount: abCount,
            topArtists: rank(artists),
            topAlbums: rank(albums),
            topTracks: topTracks,
            topGenres: rank(genres)
        )
    }

    // MARK: - Internal iTunesDB Engine

    private struct ExistingTrack {
        var trackID: UInt32
        var sectionIndex: Int
        var mhitOffset: Int
        var ipodPath: String
    }

    private struct ParsedDatabase {
        var mhbdHeader: Data
        var sections: [Data]
        var trackSectionIndex: Int?
        var songCount: Int
        var maxTrackID: UInt32
        var maxPlaylistOrderID: UInt32
        var tracks: [String: ExistingTrack]
    }

    private static func prepareDirectories(on volumeURL: URL, initializeIfNeeded: Bool) throws -> (URL, URL, URL, [URL], URL) {
        let fm = FileManager.default
        let controlDir: URL
        if let existing = resolveCaseInsensitiveChild(in: volumeURL, named: "iPod_Control") {
            controlDir = existing
        } else if initializeIfNeeded {
            controlDir = volumeURL.appendingPathComponent("iPod_Control")
            try fm.createDirectory(at: controlDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: volumeURL.appendingPathComponent("Notes"), withIntermediateDirectories: true)
        } else {
            throw ipodError("Selected folder does not look like an iPod (missing iPod_Control).")
        }

        let musicDir = resolveCaseInsensitiveChild(in: controlDir, named: "Music") ?? controlDir.appendingPathComponent("Music")
        let itunesDir = resolveCaseInsensitiveChild(in: controlDir, named: "iTunes") ?? controlDir.appendingPathComponent("iTunes")
        try fm.createDirectory(at: musicDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: itunesDir, withIntermediateDirectories: true)

        var musicFolders = (try? fm.contentsOfDirectory(at: musicDir, includingPropertiesForKeys: [.isDirectoryKey], options: []))?
            .filter { !$0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent.uppercased().hasPrefix("F") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
        if musicFolders.isEmpty {
            for i in 0..<20 {
                let folder = musicDir.appendingPathComponent(String(format: "F%02d", i))
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                musicFolders.append(folder)
            }
        }
        let dbURL = resolveCaseInsensitiveChild(in: itunesDir, named: "iTunesDB") ?? itunesDir.appendingPathComponent("iTunesDB")
        return (controlDir, musicDir, itunesDir, musicFolders, dbURL)
    }

    private static func ensureDefaultBackup(originalData: Data, itunesDir: URL) {
        let backupURL = itunesDir.appendingPathComponent("iTunesDB.clickwheel.bak")
        let legacyBackupURL = itunesDir.appendingPathComponent("iTunesDB.groovedock.bak")
        if !FileManager.default.fileExists(atPath: backupURL.path)
            && !FileManager.default.fileExists(atPath: legacyBackupURL.path) {
            try? originalData.write(to: backupURL, options: .atomic)
        }
        let volumeURL = itunesDir.deletingLastPathComponent().deletingLastPathComponent()
        _ = ensureDailyAutoSnapshot(on: volumeURL)
    }

    private static func writeDatabaseAtomically(_ data: Data, to dbURL: URL, in itunesDir: URL) throws {
        let fm = FileManager.default
        let tempDB = itunesDir.appendingPathComponent(".iTunesDB.clickwheel.\(UUID().uuidString)")
        try data.write(to: tempDB)
        syncFile(at: tempDB)
        if fm.fileExists(atPath: dbURL.path) {
            _ = try fm.replaceItemAt(dbURL, withItemAt: tempDB)
        } else {
            try fm.moveItem(at: tempDB, to: dbURL)
        }
    }

    private static func assembleDatabase(mhbdHeader: Data, sections: [Data]) -> Data {
        var syncedSections = sections
        synchronizeAlbumList(sections: &syncedSections, macNow: currentMacTime())
        var result = mhbdHeader
        let total = result.count + syncedSections.reduce(0) { $0 + $1.count }
        result.writeUInt32LE(UInt32(total), at: 8)
        for sec in syncedSections { result.append(sec) }
        return result
    }

    private static func countUnlinkedAlbumTracks(in data: Data) -> Int {
        guard data.count >= 32, data.readASCII(at: 0) == "mhbd" else { return 0 }
        let headerLen = Int(data.readUInt32LE(at: 4))
        let sectionCount = Int(data.readUInt32LE(at: 20))
        guard headerLen >= 32, headerLen <= data.count else { return 0 }
        var cursor = headerLen
        var albumIDs = Set<UInt32>()
        var hasAlbumList = false
        var trackSlice: Data?
        for _ in 0..<sectionCount {
            guard cursor + 16 <= data.count, data.readASCII(at: cursor) == "mhsd" else { break }
            let sh = Int(data.readUInt32LE(at: cursor + 4))
            let st = Int(data.readUInt32LE(at: cursor + 8))
            let stype = Int(data.readUInt32LE(at: cursor + 12))
            guard sh >= 16, st >= sh, cursor + st <= data.count else { break }
            let slice = Data(data[cursor ..< cursor + st])
            if stype == 4, sh + 12 <= slice.count, slice.readASCII(at: sh) == "mhla" {
                hasAlbumList = true
                let lh = Int(slice.readUInt32LE(at: sh + 4))
                let cnt = Int(slice.readUInt32LE(at: sh + 8))
                var p = sh + lh
                for _ in 0..<cnt {
                    guard p + 20 <= slice.count, slice.readASCII(at: p) == "mhia" else { break }
                    let it = Int(slice.readUInt32LE(at: p + 8))
                    albumIDs.insert(slice.readUInt32LE(at: p + 16))
                    guard it >= 20, p + it <= slice.count else { break }
                    p += it
                }
            } else if stype == 1 {
                trackSlice = slice
            }
            cursor += st
        }
        guard hasAlbumList, let tracks = trackSlice else { return 0 }
        let sh = Int(tracks.readUInt32LE(at: 4))
        guard sh + 12 <= tracks.count, tracks.readASCII(at: sh) == "mhlt" else { return 0 }
        let lh = Int(tracks.readUInt32LE(at: sh + 4))
        let cnt = Int(tracks.readUInt32LE(at: sh + 8))
        var pos = sh + lh
        var unlinked = 0
        for _ in 0..<cnt {
            guard pos + 20 <= tracks.count, tracks.readASCII(at: pos) == "mhit" else { break }
            let hLen = Int(tracks.readUInt32LE(at: pos + 4))
            let tLen = Int(tracks.readUInt32LE(at: pos + 8))
            guard tLen >= hLen, pos + tLen <= tracks.count else { break }
            if hLen >= 292 {
                let aid = tracks.readUInt32LE(at: pos + 288)
                if aid == 0 || !albumIDs.contains(aid) { unlinked += 1 }
            }
            pos += tLen
        }
        return unlinked
    }

    private static func synchronizeAlbumList(sections: inout [Data], macNow: UInt32) {
        guard let albumSecIdx = sections.firstIndex(where: {
            $0.count >= 16 && Int($0.readUInt32LE(at: 12)) == 4
        }), let trackSecIdx = sections.firstIndex(where: {
            $0.count >= 16 && Int($0.readUInt32LE(at: 12)) == 1
        }) else { return }

        let aSecHeader = Int(sections[albumSecIdx].readUInt32LE(at: 4))
        guard aSecHeader + 12 <= sections[albumSecIdx].count,
              sections[albumSecIdx].readASCII(at: aSecHeader) == "mhla" else { return }

        let mhlaHeader = Int(sections[albumSecIdx].readUInt32LE(at: aSecHeader + 4))
        var albumCount = sections[albumSecIdx].readUInt32LE(at: aSecHeader + 8)
        var maxAlbumID: UInt32 = 1000
        var existingIDs = Set<UInt32>()
        var albumsByKey = [String: UInt32]()

        var p = aSecHeader + mhlaHeader
        for _ in 0..<albumCount {
            guard p + 20 <= sections[albumSecIdx].count, sections[albumSecIdx].readASCII(at: p) == "mhia" else { break }
            let ih = Int(sections[albumSecIdx].readUInt32LE(at: p + 4))
            let it = Int(sections[albumSecIdx].readUInt32LE(at: p + 8))
            let mc = Int(sections[albumSecIdx].readUInt32LE(at: p + 12))
            let aid = sections[albumSecIdx].readUInt32LE(at: p + 16)
            guard it >= ih, p + it <= sections[albumSecIdx].count else { break }
            existingIDs.insert(aid)
            maxAlbumID = max(maxAlbumID, aid)

            var albTitle = "", albArtist = ""
            var mp = p + ih
            for _ in 0..<mc {
                guard mp + 16 <= p + it, sections[albumSecIdx].readASCII(at: mp) == "mhod" else { break }
                let mh = Int(sections[albumSecIdx].readUInt32LE(at: mp + 4))
                let mt = Int(sections[albumSecIdx].readUInt32LE(at: mp + 8))
                let mtype = Int(sections[albumSecIdx].readUInt16LE(at: mp + 12))
                guard mh >= 24, mt >= mh, mp + mt <= p + it else { break }
                if (mtype == 200 || mtype == 201), mt >= mh + 16 {
                    let sLen = Int(sections[albumSecIdx].readUInt32LE(at: mp + mh + 4))
                    let enc = sections[albumSecIdx].readUInt32LE(at: mp + mh + 8)
                    let sStart = mp + mh + 16
                    if sLen > 0, sStart + sLen <= mp + mt {
                        let str = decodeMhodString(sections[albumSecIdx][sStart ..< (sStart + sLen)], encoding: enc)
                        if mtype == 200 { albTitle = str }
                        else { albArtist = str }
                    }
                }
                mp += mt
            }
            if !albTitle.isEmpty {
                albumsByKey["\(albArtist.lowercased())|\(albTitle.lowercased())"] = aid
            }
            p += it
        }

        let tSecHeader = Int(sections[trackSecIdx].readUInt32LE(at: 4))
        guard tSecHeader + 12 <= sections[trackSecIdx].count,
              sections[trackSecIdx].readASCII(at: tSecHeader) == "mhlt" else { return }
        let mhltHeader = Int(sections[trackSecIdx].readUInt32LE(at: tSecHeader + 4))
        let songCount = Int(sections[trackSecIdx].readUInt32LE(at: tSecHeader + 8))
        var tPos = tSecHeader + mhltHeader
        var newMhias = Data()

        for _ in 0..<songCount {
            guard tPos + 20 <= sections[trackSecIdx].count, sections[trackSecIdx].readASCII(at: tPos) == "mhit" else { break }
            let hLen = Int(sections[trackSecIdx].readUInt32LE(at: tPos + 4))
            let tLen = Int(sections[trackSecIdx].readUInt32LE(at: tPos + 8))
            let mCount = Int(sections[trackSecIdx].readUInt32LE(at: tPos + 12))
            guard tLen >= hLen, tPos + tLen <= sections[trackSecIdx].count else { break }

            if hLen >= 292 {
                let currentAID = sections[trackSecIdx].readUInt32LE(at: tPos + 288)
                if currentAID == 0 || !existingIDs.contains(currentAID) {
                    var album = "", artist = "", albumArtist = ""
                    var mp = tPos + hLen
                    for _ in 0..<mCount {
                        guard mp + 16 <= tPos + tLen, sections[trackSecIdx].readASCII(at: mp) == "mhod" else { break }
                        let mh = Int(sections[trackSecIdx].readUInt32LE(at: mp + 4))
                        let mt = Int(sections[trackSecIdx].readUInt32LE(at: mp + 8))
                        let mtype = Int(sections[trackSecIdx].readUInt16LE(at: mp + 12))
                        guard mh >= 24, mt >= mh, mp + mt <= tPos + tLen else { break }
                        if [3, 4, 22].contains(mtype), mt >= mh + 16 {
                            let sLen = Int(sections[trackSecIdx].readUInt32LE(at: mp + mh + 4))
                            let enc = sections[trackSecIdx].readUInt32LE(at: mp + mh + 8)
                            let sStart = mp + mh + 16
                            if sLen > 0, sStart + sLen <= mp + mt {
                                let str = decodeMhodString(sections[trackSecIdx][sStart ..< (sStart + sLen)], encoding: enc)
                                if mtype == 3 { album = str }
                                else if mtype == 4 { artist = str }
                                else if mtype == 22 { albumArtist = str }
                            }
                        }
                        mp += mt
                    }
                    let effAlbum = album.isEmpty ? "Unknown Album" : album
                    let effArtist = albumArtist.isEmpty ? (artist.isEmpty ? "Unknown Artist" : artist) : albumArtist
                    let key = "\(effArtist.lowercased())|\(effAlbum.lowercased())"
                    let aid: UInt32
                    if let found = albumsByKey[key] {
                        aid = found
                    } else {
                        maxAlbumID += 1
                        aid = maxAlbumID
                        albumsByKey[key] = aid
                        existingIDs.insert(aid)
                        albumCount += 1
                        newMhias.append(makeMhia(albumID: aid, album: effAlbum, artist: effArtist, macNow: macNow))
                    }
                    sections[trackSecIdx].writeUInt32LE(aid, at: tPos + 288)
                }
            }
            tPos += tLen
        }

        if !newMhias.isEmpty {
            sections[albumSecIdx].writeUInt32LE(albumCount, at: aSecHeader + 8)
            sections[albumSecIdx].append(newMhias)
            sections[albumSecIdx].writeUInt32LE(UInt32(sections[albumSecIdx].count), at: 8)
        }
    }

    private static func makeMhia(albumID: UInt32, album: String, artist: String, macNow: UInt32) -> Data {
        var mhods = makeStringMhod(type: 200, string: album)
        var count: UInt32 = 1
        if !artist.isEmpty {
            mhods.append(makeStringMhod(type: 201, string: artist))
            count += 1
        }
        var d = Data()
        d.appendASCII("mhia")
        d.appendUInt32LE(88)
        d.appendUInt32LE(UInt32(88 + mhods.count))
        d.appendUInt32LE(count)
        d.appendUInt32LE(albumID)
        d.appendUInt64LE(nextDBID(seed: albumID, timestamp: macNow))
        d.appendUInt32LE(2)
        d.appendZeros(56)
        precondition(d.count == 88)
        d.append(mhods)
        return d
    }

    private static func parseDatabase(_ data: Data) throws -> ParsedDatabase {
        guard data.count >= 32, data.readASCII(at: 0) == "mhbd" else {
            throw ipodError("Invalid iTunesDB header on iPod.")
        }
        let headerLen = Int(data.readUInt32LE(at: 4))
        let sectionCount = Int(data.readUInt32LE(at: 20))
        guard headerLen >= 32, headerLen <= data.count else {
            throw ipodError("Corrupt iTunesDB header length.")
        }

        var sections = [Data]()
        var trackSecIdx: Int?
        var cursor = headerLen
        var songCount = 0
        var maxTrackID: UInt32 = 100
        var maxOrderID: UInt32 = 1000
        var tracks = [String: ExistingTrack]()

        for secIndex in 0..<sectionCount {
            guard cursor + 16 <= data.count, data.readASCII(at: cursor) == "mhsd" else {
                throw ipodError("Unexpected section while reading iTunesDB.")
            }
            let secHeaderLen = Int(data.readUInt32LE(at: cursor + 4))
            let secTotalLen = Int(data.readUInt32LE(at: cursor + 8))
            let secType = Int(data.readUInt32LE(at: cursor + 12))
            guard secHeaderLen >= 16, secTotalLen >= secHeaderLen, cursor + secTotalLen <= data.count else {
                throw ipodError("Truncated mhsd section in iTunesDB.")
            }
            let slice = Data(data[cursor ..< cursor + secTotalLen])
            if secType == 1 {
                trackSecIdx = secIndex
                let stats = try scanTrackSection(slice, headerLen: secHeaderLen, sectionIndex: secIndex)
                songCount = stats.count
                maxTrackID = max(maxTrackID, stats.maxID)
                for (k, v) in stats.tracks { tracks[k] = v }
            } else if secType == 2 || secType == 3 {
                maxOrderID = max(maxOrderID, scanPlaylistMaxOrderID(slice, headerLen: secHeaderLen))
            }
            sections.append(slice)
            cursor += secTotalLen
        }

        return ParsedDatabase(
            mhbdHeader: Data(data[0..<headerLen]),
            sections: sections,
            trackSectionIndex: trackSecIdx,
            songCount: songCount,
            maxTrackID: maxTrackID,
            maxPlaylistOrderID: maxOrderID,
            tracks: tracks
        )
    }

    private static func scanOrderedMhitOffsets(in section: Data) -> [(offset: Int, trackID: UInt32)] {
        let secHeader = Int(section.readUInt32LE(at: 4))
        guard secHeader + 12 <= section.count, section.readASCII(at: secHeader) == "mhlt" else { return [] }
        let mhltHeader = Int(section.readUInt32LE(at: secHeader + 4))
        let count = Int(section.readUInt32LE(at: secHeader + 8))
        var pos = secHeader + mhltHeader
        var list = [(Int, UInt32)]()
        for _ in 0..<count {
            guard pos + 20 <= section.count, section.readASCII(at: pos) == "mhit" else { break }
            let total = Int(section.readUInt32LE(at: pos + 8))
            let tid = section.readUInt32LE(at: pos + 16)
            guard total >= 20, pos + total <= section.count else { break }
            list.append((pos, tid))
            pos += total
        }
        return list
    }

    private static func scanTrackSection(_ section: Data, headerLen: Int, sectionIndex: Int) throws -> (count: Int, maxID: UInt32, tracks: [String: ExistingTrack]) {
        guard headerLen + 12 <= section.count, section.readASCII(at: headerLen) == "mhlt" else {
            throw ipodError("Missing mhlt track list in iTunesDB.")
        }
        let mhltHeaderLen = Int(section.readUInt32LE(at: headerLen + 4))
        let count = Int(section.readUInt32LE(at: headerLen + 8))
        var pos = headerLen + mhltHeaderLen
        var maxID: UInt32 = 0
        var tracks = [String: ExistingTrack]()

        for _ in 0..<count {
            guard pos + 20 <= section.count, section.readASCII(at: pos) == "mhit" else {
                throw ipodError("Corrupt mhit track entry in iTunesDB.")
            }
            let mhitHeader = Int(section.readUInt32LE(at: pos + 4))
            let mhitTotal = Int(section.readUInt32LE(at: pos + 8))
            let mhodCount = Int(section.readUInt32LE(at: pos + 12))
            let trackID = section.readUInt32LE(at: pos + 16)
            guard mhitTotal >= mhitHeader, pos + mhitTotal <= section.count else {
                throw ipodError("Truncated mhit entry in iTunesDB.")
            }
            maxID = max(maxID, trackID)

            var title = "", artist = "", album = "", ipodPath = ""
            var mPos = pos + mhitHeader
            for _ in 0..<mhodCount {
                guard mPos + 16 <= pos + mhitTotal, section.readASCII(at: mPos) == "mhod" else { break }
                let mHeader = Int(section.readUInt32LE(at: mPos + 4))
                let mTotal = Int(section.readUInt32LE(at: mPos + 8))
                let mType = Int(section.readUInt16LE(at: mPos + 12))
                guard mHeader >= 24, mTotal >= mHeader, mPos + mTotal <= pos + mhitTotal else { break }
                if [1, 2, 3, 4].contains(mType), mTotal >= mHeader + 16 {
                    let sLen = Int(section.readUInt32LE(at: mPos + mHeader + 4))
                    let enc = section.readUInt32LE(at: mPos + mHeader + 8)
                    let strStart = mPos + mHeader + 16
                    if sLen > 0, strStart + sLen <= mPos + mTotal {
                        let decoded = decodeMhodString(section[strStart ..< (strStart + sLen)], encoding: enc)
                        if mType == 1 { title = decoded }
                        else if mType == 2 { ipodPath = decoded }
                        else if mType == 3 { album = decoded }
                        else if mType == 4 { artist = decoded }
                    }
                }
                mPos += mTotal
            }
            if !title.isEmpty {
                let a = artist.isEmpty ? "unknown artist" : artist.lowercased()
                let b = album.isEmpty ? "unknown album" : album.lowercased()
                tracks["\(a)|\(b)|\(title.lowercased())"] = ExistingTrack(trackID: trackID, sectionIndex: sectionIndex, mhitOffset: pos, ipodPath: ipodPath)
            }
            pos += mhitTotal
        }
        return (count, maxID, tracks)
    }

    private static func scanPlaylistMaxOrderID(_ section: Data, headerLen: Int) -> UInt32 {
        guard headerLen + 12 <= section.count, section.readASCII(at: headerLen) == "mhlp" else { return 0 }
        let mhlpHeader = Int(section.readUInt32LE(at: headerLen + 4))
        let plCount = Int(section.readUInt32LE(at: headerLen + 8))
        var pos = headerLen + mhlpHeader
        var maxOrder: UInt32 = 0

        for _ in 0..<plCount {
            guard pos + 24 <= section.count, section.readASCII(at: pos) == "mhyp" else { break }
            let pHeader = Int(section.readUInt32LE(at: pos + 4))
            let pTotal = Int(section.readUInt32LE(at: pos + 8))
            let mhodCount = Int(section.readUInt32LE(at: pos + 12))
            let mhipCount = Int(section.readUInt32LE(at: pos + 16))
            guard pTotal >= pHeader, pos + pTotal <= section.count else { break }
            var cPos = pos + pHeader
            for _ in 0..<mhodCount {
                guard cPos + 12 <= pos + pTotal, section.readASCII(at: cPos) == "mhod" else { break }
                let len = Int(section.readUInt32LE(at: cPos + 8))
                guard len >= 24, cPos + len <= pos + pTotal else { break }
                cPos += len
            }
            for _ in 0..<mhipCount {
                guard cPos + 28 <= pos + pTotal, section.readASCII(at: cPos) == "mhip" else { break }
                let len = Int(section.readUInt32LE(at: cPos + 8))
                maxOrder = max(maxOrder, section.readUInt32LE(at: cPos + 20))
                guard len >= 36, cPos + len <= pos + pTotal else { break }
                cPos += len
            }
            pos += pTotal
        }
        return maxOrder
    }

    private static func removeTracksFromSection(_ section: Data, secHeader: Int, ids: Set<UInt32>, volumeURL: URL) throws -> (data: Data, removedCount: Int, removedFiles: [URL]) {
        let mhltHeader = Int(section.readUInt32LE(at: secHeader + 4))
        let count = Int(section.readUInt32LE(at: secHeader + 8))
        var out = Data(section[0 ..< (secHeader + mhltHeader)])
        var pos = secHeader + mhltHeader
        var kept: UInt32 = 0
        var removed = 0
        var removedFiles = [URL]()

        for _ in 0..<count {
            guard pos + 20 <= section.count, section.readASCII(at: pos) == "mhit" else { break }
            let hLen = Int(section.readUInt32LE(at: pos + 4))
            let tLen = Int(section.readUInt32LE(at: pos + 8))
            let mCount = Int(section.readUInt32LE(at: pos + 12))
            let tid = section.readUInt32LE(at: pos + 16)
            guard tLen >= hLen, pos + tLen <= section.count else { break }
            if ids.contains(tid) {
                removed += 1
                var mPos = pos + hLen
                for _ in 0..<mCount {
                    guard mPos + 16 <= pos + tLen, section.readASCII(at: mPos) == "mhod" else { break }
                    let mHeader = Int(section.readUInt32LE(at: mPos + 4))
                    let mTotal = Int(section.readUInt32LE(at: mPos + 8))
                    let mType = Int(section.readUInt16LE(at: mPos + 12))
                    guard mHeader >= 24, mTotal >= mHeader, mPos + mTotal <= pos + tLen else { break }
                    if mType == 2, mTotal >= mHeader + 16 {
                        let sLen = Int(section.readUInt32LE(at: mPos + mHeader + 4))
                        let enc = section.readUInt32LE(at: mPos + mHeader + 8)
                        let strStart = mPos + mHeader + 16
                        if sLen > 0, strStart + sLen <= mPos + mTotal {
                            let pathStr = decodeMhodString(section[strStart ..< (strStart + sLen)], encoding: enc)
                            if let fURL = resolveIPodPath(pathStr, volumeURL: volumeURL) { removedFiles.append(fURL) }
                        }
                    }
                    mPos += mTotal
                }
            } else {
                out.append(section[pos ..< (pos + tLen)])
                kept += 1
            }
            pos += tLen
        }
        out.writeUInt32LE(kept, at: secHeader + 8)
        out.writeUInt32LE(UInt32(out.count), at: 8)
        return (out, removed, removedFiles)
    }

    private static func removeTracksFromPlaylists(_ section: Data, secHeader: Int, ids: Set<UInt32>) -> Data {
        let mhlpHeader = Int(section.readUInt32LE(at: secHeader + 4))
        let plCount = Int(section.readUInt32LE(at: secHeader + 8))
        var out = Data(section[0 ..< (secHeader + mhlpHeader)])
        var pos = secHeader + mhlpHeader

        for _ in 0..<plCount {
            guard pos + 24 <= section.count, section.readASCII(at: pos) == "mhyp" else { break }
            let pHeader = Int(section.readUInt32LE(at: pos + 4))
            let pTotal = Int(section.readUInt32LE(at: pos + 8))
            let mhodCount = Int(section.readUInt32LE(at: pos + 12))
            let mhipCount = Int(section.readUInt32LE(at: pos + 16))
            guard pTotal >= pHeader, pos + pTotal <= section.count else { break }

            var cPos = pos + pHeader
            for _ in 0..<mhodCount {
                guard cPos + 12 <= pos + pTotal, section.readASCII(at: cPos) == "mhod" else { break }
                let len = Int(section.readUInt32LE(at: cPos + 8))
                guard len >= 24, cPos + len <= pos + pTotal else { break }
                cPos += len
            }

            var plOut = Data(section[pos..<cPos])
            var keptItems: UInt32 = 0
            for _ in 0..<mhipCount {
                guard cPos + 28 <= pos + pTotal, section.readASCII(at: cPos) == "mhip" else { break }
                let len = Int(section.readUInt32LE(at: cPos + 8))
                let sid = section.readUInt32LE(at: cPos + 24)
                guard len >= 36, cPos + len <= pos + pTotal else { break }
                if !ids.contains(sid) {
                    plOut.append(section[cPos ..< (cPos + len)])
                    keptItems += 1
                }
                cPos += len
            }
            if cPos < pos + pTotal { plOut.append(section[cPos ..< (pos + pTotal)]) }
            plOut.writeUInt32LE(UInt32(plOut.count), at: 8)
            plOut.writeUInt32LE(keptItems, at: 16)
            out.append(plOut)
            pos += pTotal
        }
        out.writeUInt32LE(UInt32(out.count), at: 8)
        return out
    }

    private static func removePlaylistFromSection(_ section: Data, secHeader: Int, targetID: UInt64) throws -> Data {
        let mhlpHeader = Int(section.readUInt32LE(at: secHeader + 4))
        let plCount = Int(section.readUInt32LE(at: secHeader + 8))
        var out = Data(section[0 ..< (secHeader + mhlpHeader)])
        var pos = secHeader + mhlpHeader
        var kept: UInt32 = 0

        for _ in 0..<plCount {
            guard pos + 36 <= section.count, section.readASCII(at: pos) == "mhyp" else { break }
            let pTotal = Int(section.readUInt32LE(at: pos + 8))
            let isMaster = section[pos + 20] == 1
            let plid = section.readUInt64LE(at: pos + 28)
            guard pTotal >= 36, pos + pTotal <= section.count else { break }
            if plid == targetID {
                if isMaster { throw ipodError("Cannot delete the iPod Master Library playlist.") }
            } else {
                out.append(section[pos ..< (pos + pTotal)])
                kept += 1
            }
            pos += pTotal
        }
        out.writeUInt32LE(kept, at: secHeader + 8)
        out.writeUInt32LE(UInt32(out.count), at: 8)
        return out
    }

    private static func replacePlaylistItems(in section: Data, secHeader: Int, targetID: UInt64, newCount: UInt32, newMhips: Data) throws -> Data {
        let mhlpHeader = Int(section.readUInt32LE(at: secHeader + 4))
        let plCount = Int(section.readUInt32LE(at: secHeader + 8))
        var out = Data(section[0 ..< (secHeader + mhlpHeader)])
        var pos = secHeader + mhlpHeader

        for _ in 0..<plCount {
            guard pos + 36 <= section.count, section.readASCII(at: pos) == "mhyp" else { break }
            let pHeader = Int(section.readUInt32LE(at: pos + 4))
            let pTotal = Int(section.readUInt32LE(at: pos + 8))
            let mhodCount = Int(section.readUInt32LE(at: pos + 12))
            let isMaster = section[pos + 20] == 1
            let plid = section.readUInt64LE(at: pos + 28)
            guard pTotal >= pHeader, pos + pTotal <= section.count else { break }

            if plid == targetID {
                if isMaster { throw ipodError("Cannot manually reorder the Master Library playlist.") }
                var cPos = pos + pHeader
                for _ in 0..<mhodCount {
                    guard cPos + 16 <= pos + pTotal, section.readASCII(at: cPos) == "mhod" else { break }
                    let mType = Int(section.readUInt16LE(at: cPos + 12))
                    if mType == 50 || mType == 51 { throw ipodError("Cannot manually edit Smart Playlist items.") }
                    let len = Int(section.readUInt32LE(at: cPos + 8))
                    guard len >= 24, cPos + len <= pos + pTotal else { break }
                    cPos += len
                }
                var plOut = Data(section[pos..<cPos])
                plOut.append(newMhips)
                plOut.writeUInt32LE(UInt32(plOut.count), at: 8)
                plOut.writeUInt32LE(newCount, at: 16)
                out.append(plOut)
            } else {
                out.append(section[pos ..< (pos + pTotal)])
            }
            pos += pTotal
        }
        out.writeUInt32LE(UInt32(out.count), at: 8)
        return out
    }

    private static func spliceDatabase(parsed: ParsedDatabase, addedCount: Int, newMhits: Data, newMhips: Data) throws -> Data {
        var sawTracks = false
        var sawPlaylists = false
        var updatedSections = [Data]()

        for var section in parsed.sections {
            let secHeader = Int(section.readUInt32LE(at: 4))
            let secType = Int(section.readUInt32LE(at: 12))
            if secType == 1 {
                let oldSongs = section.readUInt32LE(at: secHeader + 8)
                section.writeUInt32LE(oldSongs + UInt32(addedCount), at: secHeader + 8)
                section.append(newMhits)
                section.writeUInt32LE(UInt32(section.count), at: 8)
                sawTracks = true
            } else if (secType == 2 || secType == 3), secHeader + 12 <= section.count, section.readASCII(at: secHeader) == "mhlp" {
                section = try appendToMasterPlaylist(in: section, secHeader: secHeader, addedCount: addedCount, newMhips: newMhips)
                if secType == 2 { sawPlaylists = true }
            }
            updatedSections.append(section)
        }

        guard sawTracks && sawPlaylists else {
            throw ipodError("iTunesDB is missing required track or playlist sections.")
        }
        return assembleDatabase(mhbdHeader: parsed.mhbdHeader, sections: updatedSections)
    }

    private static func appendToMasterPlaylist(in section: Data, secHeader: Int, addedCount: Int, newMhips: Data) throws -> Data {
        let mhlpHeader = Int(section.readUInt32LE(at: secHeader + 4))
        let plCount = Int(section.readUInt32LE(at: secHeader + 8))
        guard plCount >= 1 else { throw ipodError("iTunesDB has no Master Playlist.") }

        var pos = secHeader + mhlpHeader
        var targetOffset: Int?
        for idx in 0..<plCount {
            guard pos + 24 <= section.count, section.readASCII(at: pos) == "mhyp" else {
                throw ipodError("Corrupt mhyp playlist in iTunesDB.")
            }
            let pTotal = Int(section.readUInt32LE(at: pos + 8))
            let isMaster = section[pos + 20] == 1
            if isMaster || (idx == 0 && targetOffset == nil) {
                targetOffset = pos
                if isMaster { break }
            }
            pos += pTotal
        }

        guard let mhypPos = targetOffset else { throw ipodError("Master Playlist not found in iTunesDB.") }
        let oldMhypTotal = Int(section.readUInt32LE(at: mhypPos + 8))
        let oldCount = section.readUInt32LE(at: mhypPos + 16)
        let insertPoint = mhypPos + oldMhypTotal

        var out = Data()
        out.append(section[0..<insertPoint])
        out.writeUInt32LE(UInt32(oldMhypTotal + newMhips.count), at: mhypPos + 8)
        out.writeUInt32LE(oldCount + UInt32(addedCount), at: mhypPos + 16)
        out.append(newMhips)
        if insertPoint < section.count { out.append(section[insertPoint..<section.count]) }
        out.writeUInt32LE(UInt32(out.count), at: 8)
        return out
    }

    // MARK: - Binary Chunk Builders

    private static func makeEmptyDatabase(name: String) -> Data {
        var mhlt = Data()
        mhlt.appendASCII("mhlt")
        mhlt.appendUInt32LE(92)
        mhlt.appendUInt32LE(0)
        mhlt.appendZeros(80)
        let mhsdTracks = makeMhsd(type: 1, child: mhlt)

        var orderSeed: UInt32 = 1000
        let mhyp = makePlaylistMhyp(name: name.isEmpty ? "iPod" : name, playlistID: 0x67726F6F7665646B, isMaster: true, trackIDs: [], orderSeed: &orderSeed, macNow: currentMacTime())

        var mhlp = Data()
        mhlp.appendASCII("mhlp")
        mhlp.appendUInt32LE(92)
        mhlp.appendUInt32LE(1)
        mhlp.appendZeros(80)
        mhlp.append(mhyp)
        let mhsdPlaylists = makeMhsd(type: 2, child: mhlp)

        var mhbd = Data()
        mhbd.appendASCII("mhbd")
        mhbd.appendUInt32LE(320)
        mhbd.appendUInt32LE(UInt32(320 + mhsdTracks.count + mhsdPlaylists.count))
        mhbd.appendUInt32LE(1)
        mhbd.appendUInt32LE(0x19)
        mhbd.appendUInt32LE(2)
        mhbd.appendUInt64LE(0x0DF0ADFBE0ADECAD)
        mhbd.appendUInt16LE(2)
        mhbd.appendZeros(286)
        precondition(mhbd.count == 320)
        mhbd.append(mhsdTracks)
        mhbd.append(mhsdPlaylists)
        return mhbd
    }

    private static func makePlaylistMhyp(name: String, playlistID: UInt64, isMaster: Bool, trackIDs: [UInt32], orderSeed: inout UInt32, macNow: UInt32) -> Data {
        let titleMhod = makeStringMhod(type: 1, string: name)
        var mhips = Data()
        for (idx, tid) in trackIDs.enumerated() {
            orderSeed += 1
            mhips.append(makeMhip(orderID: orderSeed, trackID: tid, position: UInt32(idx + 1), macNow: macNow))
        }
        var mhyp = Data()
        mhyp.appendASCII("mhyp")
        mhyp.appendUInt32LE(108)
        mhyp.appendUInt32LE(UInt32(108 + titleMhod.count + mhips.count))
        mhyp.appendUInt32LE(1)
        mhyp.appendUInt32LE(UInt32(trackIDs.count))
        mhyp.appendUInt32LE(isMaster ? 1 : 0)
        mhyp.appendUInt32LE(macNow)
        mhyp.appendUInt64LE(playlistID)
        mhyp.appendUInt32LE(0)
        mhyp.appendUInt16LE(1)
        mhyp.appendUInt16LE(0)
        mhyp.appendUInt32LE(0)
        mhyp.appendZeros(60)
        precondition(mhyp.count == 108)
        mhyp.append(titleMhod)
        mhyp.append(mhips)
        return mhyp
    }

    private static func makeMhsd(type: UInt32, child: Data) -> Data {
        var d = Data()
        d.appendASCII("mhsd")
        d.appendUInt32LE(96)
        d.appendUInt32LE(UInt32(96 + child.count))
        d.appendUInt32LE(type)
        d.appendZeros(80)
        precondition(d.count == 96)
        d.append(child)
        return d
    }

    private static func makeStringMhod(type: UInt32, string: String) -> Data {
        var utf16 = Data()
        utf16.reserveCapacity(string.utf16.count * 2)
        for unit in string.utf16 { utf16.appendUInt16LE(unit) }

        var d = Data()
        d.appendASCII("mhod")
        d.appendUInt32LE(24)
        d.appendUInt32LE(UInt32(40 + utf16.count))
        d.appendUInt32LE(type)
        d.appendZeros(8)
        d.appendUInt32LE(1)
        d.appendUInt32LE(UInt32(utf16.count))
        d.appendUInt32LE(1)
        d.appendUInt32LE(0)
        d.append(utf16)
        return d
    }

    private static func makeMhip(orderID: UInt32, trackID: UInt32, position: UInt32, macNow: UInt32) -> Data {
        var mhod = Data()
        mhod.appendASCII("mhod")
        mhod.appendUInt32LE(24)
        mhod.appendUInt32LE(44)
        mhod.appendUInt32LE(100)
        mhod.appendZeros(8)
        mhod.appendUInt32LE(position)
        mhod.appendZeros(16)
        precondition(mhod.count == 44)

        var d = Data()
        d.appendASCII("mhip")
        d.appendUInt32LE(76)
        d.appendUInt32LE(UInt32(76 + mhod.count))
        d.appendUInt32LE(1)
        d.appendUInt32LE(0)
        d.appendUInt32LE(orderID)
        d.appendUInt32LE(trackID)
        d.appendUInt32LE(macNow)
        d.appendUInt32LE(0)
        d.appendZeros(40)
        precondition(d.count == 76)
        d.append(mhod)
        return d
    }

    private static func makeMhit(
        trackID: UInt32,
        dbid: UInt64,
        ipodPath: String,
        title: String,
        artist: String,
        album: String,
        info: MediaInfo,
        fileSize: UInt32,
        ext: String,
        macNow: UInt32
    ) -> Data {
        let fdesc: String
        let filetypeCode: UInt32
        let typeFlags: UInt16
        let unk9: UInt16
        let unk14: UInt32

        switch ext {
        case "mp3":
            fdesc = "MPEG audio file"
            filetypeCode = 0x4D503320
            typeFlags = 0x0100
            unk9 = 0xFFFF
            unk14 = 0x0000000C
        case "wav":
            fdesc = "WAV audio file"
            filetypeCode = 0x57415620
            typeFlags = 0x0000
            unk9 = 0x0000
            unk14 = 0x00000000
        default:
            fdesc = info.codec == "alac" ? "Apple Lossless audio file" : "AAC audio file"
            filetypeCode = 0x4D344120
            typeFlags = 0x0000
            unk9 = 0xFFFF
            unk14 = 0x00000033
        }

        var mhods = Data()
        var mhodCount: UInt32 = 0
        func addString(_ type: UInt32, _ value: String?) {
            guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return }
            mhods.append(makeStringMhod(type: type, string: v))
            mhodCount += 1
        }
        addString(1, title)
        addString(2, ipodPath)
        addString(3, album)
        addString(4, artist)
        addString(5, info.tags["genre"])
        addString(6, fdesc)
        addString(12, info.tags["composer"])
        addString(22, info.tags["album_artist"])

        let (trackNum, totalTracks) = parsePair(info.tags["track"])
        let (discNum, totalDiscs) = parsePair(info.tags["disc"])
        let year = UInt32((info.tags["date"] ?? "").prefix(4)) ?? 0
        let compilation: UInt8 = info.tags["compilation"] == "1" ? 1 : 0
        let durationMs = UInt32(clamping: Int(round(max(0, info.duration) * 1000)))
        let srate = UInt16(clamping: info.sampleRate > 0 ? info.sampleRate : 44100)
        let sampleCount = UInt64(max(0, round(info.duration * Double(srate))))

        var d = Data()
        d.appendASCII("mhit")
        d.appendUInt32LE(388)
        d.appendUInt32LE(UInt32(388 + mhods.count))
        d.appendUInt32LE(mhodCount)
        d.appendUInt32LE(trackID)
        d.appendUInt32LE(1)
        d.appendUInt32LE(filetypeCode)
        d.appendUInt16LE(typeFlags)
        d.append(compilation)
        d.append(0)
        d.appendUInt32LE(macNow)
        d.appendUInt32LE(fileSize)
        d.appendUInt32LE(durationMs)
        d.appendUInt32LE(trackNum)
        d.appendUInt32LE(totalTracks)
        d.appendUInt32LE(year)
        d.appendUInt32LE(UInt32(clamping: max(1, info.bitrateKbps)))
        d.appendUInt16LE(0)
        d.appendUInt16LE(srate)
        d.appendZeros(12)
        d.appendUInt32LE(info.soundCheck)
        d.appendZeros(12)
        d.appendUInt32LE(discNum)
        d.appendUInt32LE(totalDiscs)
        d.appendUInt32LE(0)
        d.appendUInt32LE(macNow)
        d.appendUInt32LE(0)
        d.appendUInt64LE(dbid)
        d.appendZeros(6)
        d.appendUInt16LE(unk9)
        d.appendZeros(16)
        d.appendUInt32LE(unk14)
        d.appendZeros(16)
        d.append(2)
        d.appendZeros(3)
        d.appendUInt64LE(dbid)
        d.append(info.hasLyrics ? 1 : 0)
        d.append(0)
        d.append(2)
        d.appendZeros(9)
        d.appendUInt64LE(sampleCount)
        d.appendZeros(12)
        d.appendUInt32LE(1)
        d.appendZeros(176)
        precondition(d.count == 388)
        d.append(mhods)
        return d
    }

    private static func patchTracksInSection(
        _ section: Data,
        secHeader: Int,
        ids: Set<UInt32>,
        patch: IPodTrackMetadataPatch,
        macNow: UInt32
    ) -> (data: Data, updatedCount: Int) {
        let mhltHeader = Int(section.readUInt32LE(at: secHeader + 4))
        let count = Int(section.readUInt32LE(at: secHeader + 8))
        var out = Data(section[0 ..< (secHeader + mhltHeader)])
        var pos = secHeader + mhltHeader
        var updated = 0
        let editableTypes: Set<Int> = [1, 3, 4, 5, 12, 22]

        for _ in 0..<count {
            guard pos + 36 <= section.count, section.readASCII(at: pos) == "mhit" else { break }
            let hLen = Int(section.readUInt32LE(at: pos + 4))
            let tLen = Int(section.readUInt32LE(at: pos + 8))
            let mCount = Int(section.readUInt32LE(at: pos + 12))
            let tid = section.readUInt32LE(at: pos + 16)
            guard hLen >= 36, tLen >= hLen, pos + tLen <= section.count else { break }

            if !ids.contains(tid) {
                out.append(section[pos ..< (pos + tLen)])
                pos += tLen
                continue
            }

            var header = Data(section[pos ..< (pos + hLen)])
            header.writeUInt32LE(macNow, at: 32)
            if let comp = patch.compilation { header[30] = comp ? 1 : 0 }
            if let rating = patch.rating { header[31] = min(100, rating) }
            if let tn = patch.trackNumber, hLen >= 48 { header.writeUInt32LE(tn, at: 44) }
            if let tt = patch.totalTracks, hLen >= 52 { header.writeUInt32LE(tt, at: 48) }
            if let yr = patch.year, hLen >= 56 { header.writeUInt32LE(yr, at: 52) }
            if let sc = patch.soundCheck, hLen >= 80 { header.writeUInt32LE(sc, at: 76) }
            if let dn = patch.discNumber, hLen >= 96 { header.writeUInt32LE(dn, at: 92) }
            if let td = patch.totalDiscs, hLen >= 100 { header.writeUInt32LE(td, at: 96) }
            if let skipShuf = patch.skipWhenShuffling, hLen >= 168 { header[165] = skipShuf ? 1 : 0 }
            if let remPos = patch.rememberPosition, hLen >= 168 { header[166] = remPos ? 1 : 0 }
            if (patch.album != nil || patch.artist != nil || patch.albumArtist != nil), hLen >= 292 {
                header.writeUInt32LE(0, at: 288)
            }

            let hasStringEdits = patch.title != nil || patch.artist != nil || patch.album != nil
                || patch.albumArtist != nil || patch.genre != nil || patch.composer != nil

            if !hasStringEdits {
                out.append(header)
                out.append(section[(pos + hLen) ..< (pos + tLen)])
                updated += 1
                pos += tLen
                continue
            }

            var editableStrings = [Int: String]()
            var pathMhod = Data()
            var otherPreservedMhods = Data()
            var preservedCount: UInt32 = 0

            var mPos = pos + hLen
            for _ in 0..<mCount {
                guard mPos + 16 <= pos + tLen, section.readASCII(at: mPos) == "mhod" else { break }
                let mHeader = Int(section.readUInt32LE(at: mPos + 4))
                let mTotal = Int(section.readUInt32LE(at: mPos + 8))
                let mType = Int(section.readUInt16LE(at: mPos + 12))
                guard mHeader >= 24, mTotal >= mHeader, mPos + mTotal <= pos + tLen else { break }

                if editableTypes.contains(mType), mTotal >= mHeader + 16 {
                    let sLen = Int(section.readUInt32LE(at: mPos + mHeader + 4))
                    let enc = section.readUInt32LE(at: mPos + mHeader + 8)
                    let sStart = mPos + mHeader + 16
                    if sLen > 0, sStart + sLen <= mPos + mTotal {
                        editableStrings[mType] = decodeMhodString(section[sStart ..< (sStart + sLen)], encoding: enc)
                    }
                } else if mType == 2, pathMhod.isEmpty {
                    pathMhod.append(section[mPos ..< (mPos + mTotal)])
                    preservedCount += 1
                } else {
                    otherPreservedMhods.append(section[mPos ..< (mPos + mTotal)])
                    preservedCount += 1
                }
                mPos += mTotal
            }
            if mPos < pos + tLen {
                otherPreservedMhods.append(section[mPos ..< (pos + tLen)])
            }

            func applyEdit(_ type: Int, _ newValue: String?) {
                guard let newValue else { return }
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    editableStrings.removeValue(forKey: type)
                } else {
                    editableStrings[type] = trimmed
                }
            }
            applyEdit(1, patch.title)
            applyEdit(3, patch.album)
            applyEdit(4, patch.artist)
            applyEdit(5, patch.genre)
            applyEdit(12, patch.composer)
            applyEdit(22, patch.albumArtist)

            var rebuiltMhods = Data()
            var newMhodCount: UInt32 = preservedCount
            func emit(_ type: Int) {
                if let val = editableStrings[type], !val.isEmpty {
                    rebuiltMhods.append(makeStringMhod(type: UInt32(type), string: val))
                    newMhodCount += 1
                }
            }
            emit(1)
            rebuiltMhods.append(pathMhod)
            emit(3)
            emit(4)
            emit(5)
            emit(12)
            emit(22)
            rebuiltMhods.append(otherPreservedMhods)

            header.writeUInt32LE(newMhodCount, at: 12)
            header.writeUInt32LE(UInt32(header.count + rebuiltMhods.count), at: 8)
            out.append(header)
            out.append(rebuiltMhods)
            updated += 1
            pos += tLen
        }

        out.writeUInt32LE(UInt32(out.count), at: 8)
        return (out, updated)
    }

    private static func patchExistingMhit(in section: inout Data, at pos: Int, info: MediaInfo, fileSize: UInt32, macNow: UInt32) {
        guard pos + 64 <= section.count, section.readASCII(at: pos) == "mhit" else { return }
        let headerLen = Int(section.readUInt32LE(at: pos + 4))
        let durationMs = UInt32(clamping: Int(round(max(0, info.duration) * 1000)))
        let srate = UInt16(clamping: info.sampleRate > 0 ? info.sampleRate : 44100)
        section.writeUInt32LE(macNow, at: pos + 32)
        section.writeUInt32LE(fileSize, at: pos + 36)
        section.writeUInt32LE(durationMs, at: pos + 40)
        section.writeUInt32LE(UInt32(clamping: max(1, info.bitrateKbps)), at: pos + 56)
        section.writeUInt16LE(srate, at: pos + 62)
        if info.soundCheck > 0, headerLen >= 80, pos + 80 <= section.count {
            section.writeUInt32LE(info.soundCheck, at: pos + 76)
        }
        if info.hasLyrics, headerLen >= 180, pos + 177 <= section.count {
            section[pos + 176] = 1
        }
        if headerLen >= 196, pos + 196 <= section.count {
            let sampleCount = UInt64(max(0, round(info.duration * Double(srate))))
            section.writeUInt64LE(sampleCount, at: pos + 188)
        }
    }

    // MARK: - Helpers

    private static func currentMacTime() -> UInt32 {
        UInt32(clamping: Int64(Date().timeIntervalSince1970) + Int64(macEpochOffset))
    }

    private static func findOTGFiles(in itunesDir: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: itunesDir, includingPropertiesForKeys: [.isRegularFileKey], options: [])) ?? []
        return items
            .filter { !$0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent.lowercased().hasPrefix("otgplaylistinfo") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func relativeIPodColonPath(for fileURL: URL, volumeURL: URL, controlName: String) -> String? {
        let volParts = volumeURL.standardizedFileURL.pathComponents
        let fileParts = fileURL.standardizedFileURL.pathComponents
        guard fileParts.count > volParts.count, Array(fileParts.prefix(volParts.count)) == volParts else { return nil }
        let rel = Array(fileParts.dropFirst(volParts.count))
        guard rel.first?.caseInsensitiveCompare(controlName) == .orderedSame else { return nil }
        return ":" + rel.joined(separator: ":")
    }

    private static func parsePair(_ raw: String?) -> (UInt32, UInt32) {
        guard let raw else { return (0, 0) }
        let parts = raw.split(separator: "/")
        let first = parts.first.flatMap { UInt32($0.trimmingCharacters(in: .whitespaces)) } ?? 0
        let second = parts.count > 1 ? (UInt32(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0) : 0
        return (first, second)
    }

    private static func nextDBID(seed: UInt32, timestamp: UInt32) -> UInt64 {
        let high = UInt64(timestamp) ^ UInt64.random(in: 1...0xFFFF_FFFF)
        let low = (UInt64(seed) &* 0x9E37_79B1) ^ UInt64.random(in: 1...0xFFFF_FFFF)
        let combined = (high << 32) | (low & 0xFFFF_FFFF)
        return combined == 0 ? 1 : combined
    }

    private static func uniqueTrackDestination(in folder: URL, seed: UInt32, ext: String) -> URL {
        var counter = seed
        while true {
            let name = String(format: "GD%05u.%@", counter, ext)
            let candidate = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            counter &+= 1
        }
    }

    private static func resolveCaseInsensitiveChild(in directory: URL, named target: String) -> URL? {
        guard let children = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: []) else { return nil }
        return children.first { $0.lastPathComponent.caseInsensitiveCompare(target) == .orderedSame }
    }

    private static func resolveIPodPathCached(
        _ ipodPath: String,
        volumeURL: URL,
        dirCache: inout [String: [String: URL]]
    ) -> (url: URL?, exists: Bool) {
        let components = ipodPath.split(separator: ":").map(String.init).filter { !$0.isEmpty }
        guard components.count >= 2 else { return (nil, false) }
        var current = volumeURL
        for (idx, part) in components.enumerated() {
            let dirKey = current.path
            let entries: [String: URL]
            if let cached = dirCache[dirKey] {
                entries = cached
            } else {
                var map = [String: URL]()
                // Never pass .skipsHiddenFiles on HFS+ iPod volumes (UF_HIDDEN is set on iPod_Control & F00..F49)
                if let list = try? FileManager.default.contentsOfDirectory(
                    at: current,
                    includingPropertiesForKeys: nil,
                    options: []
                ) {
                    for item in list {
                        let name = item.lastPathComponent
                        if !name.hasPrefix(".") {
                            map[name.lowercased()] = item
                        }
                    }
                }
                dirCache[dirKey] = map
                entries = map
            }

            if let match = entries[part.lowercased()] {
                current = match
                if idx == components.count - 1 {
                    return (current, true)
                }
            } else {
                for remainder in components[idx...] {
                    current = current.appendingPathComponent(remainder)
                }
                return (current, false)
            }
        }
        return (current, false)
    }

    private static func resolveIPodPath(_ ipodPath: String, volumeURL: URL) -> URL? {
        let components = ipodPath.split(separator: ":").map(String.init).filter { !$0.isEmpty }
        guard components.count >= 2 else { return nil }
        var current = volumeURL
        for (idx, part) in components.enumerated() {
            if idx < components.count - 1, let match = resolveCaseInsensitiveChild(in: current, named: part) {
                current = match
            } else {
                current = current.appendingPathComponent(part)
            }
        }
        return current
    }

    private static func decodeMhodString(_ bytes: Data.SubSequence, encoding: UInt32) -> String {
        if encoding == 2 {
            return String(decoding: bytes, as: UTF8.self)
        }
        var units = [UInt16]()
        units.reserveCapacity(bytes.count / 2)
        var i = bytes.startIndex
        while bytes.index(after: i) < bytes.endIndex {
            let lo = UInt16(bytes[i])
            let hi = UInt16(bytes[bytes.index(after: i)])
            units.append(lo | (hi << 8))
            i = bytes.index(i, offsetBy: 2)
        }
        return String(decoding: units, as: UTF16.self)
    }

    private static func syncFile(at url: URL) {
        if let handle = try? FileHandle(forUpdating: url) {
            try? handle.synchronize()
            try? handle.close()
        }
    }

    private static func ipodError(_ text: String) -> NSError {
        NSError(domain: "ClickWheel", code: 3, userInfo: [NSLocalizedDescriptionKey: text])
    }
}

private extension Data {
    func readASCII(at offset: Int, length: Int = 4) -> String? {
        guard offset >= 0, offset + length <= count else { return nil }
        return String(bytes: self[offset ..< offset + length], encoding: .ascii)
    }
    func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }
    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }
    func readUInt64LE(at offset: Int) -> UInt64 {
        UInt64(readUInt32LE(at: offset)) | (UInt64(readUInt32LE(at: offset + 4)) << 32)
    }
    mutating func writeUInt16LE(_ value: UInt16, at offset: Int) {
        self[offset] = UInt8(truncatingIfNeeded: value)
        self[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
    }
    mutating func writeUInt32LE(_ value: UInt32, at offset: Int) {
        self[offset] = UInt8(truncatingIfNeeded: value)
        self[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
        self[offset + 2] = UInt8(truncatingIfNeeded: value >> 16)
        self[offset + 3] = UInt8(truncatingIfNeeded: value >> 24)
    }
    mutating func writeUInt64LE(_ value: UInt64, at offset: Int) {
        writeUInt32LE(UInt32(truncatingIfNeeded: value), at: offset)
        writeUInt32LE(UInt32(truncatingIfNeeded: value >> 32), at: offset + 4)
    }
    mutating func appendASCII(_ string: String) {
        append(contentsOf: string.utf8)
    }
    mutating func appendUInt16LE(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }
    mutating func appendUInt32LE(_ value: UInt32) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 24))
    }
    mutating func appendUInt64LE(_ value: UInt64) {
        appendUInt32LE(UInt32(truncatingIfNeeded: value))
        appendUInt32LE(UInt32(truncatingIfNeeded: value >> 32))
    }
    mutating func appendZeros(_ count: Int) {
        append(Data(repeating: 0, count: count))
    }
}
