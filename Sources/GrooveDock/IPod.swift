import Foundation

struct IPodSyncResult: Equatable, Sendable {
    var added: Int
    var overwritten: Int = 0
    var skipped: Int
    var totalTracks: Int
}

enum IPod {
    private static let macEpochOffset: UInt32 = 2_082_844_800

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

    static func push(
        files: [(url: URL, info: MediaInfo)],
        to volumeURL: URL,
        initializeIfNeeded: Bool = false,
        overwrite: Bool = false,
        progress: @Sendable (Int, Int, String) -> Void = { _, _, _ in }
    ) throws -> IPodSyncResult {
        let fm = FileManager.default
        let controlDir: URL
        if let existing = resolveCaseInsensitiveChild(in: volumeURL, named: "iPod_Control") {
            controlDir = existing
        } else if initializeIfNeeded {
            controlDir = volumeURL.appendingPathComponent("iPod_Control")
            try fm.createDirectory(at: controlDir, withIntermediateDirectories: true)
        } else {
            throw ipodError("Selected folder does not look like an iPod (missing iPod_Control).")
        }

        let musicDir = resolveCaseInsensitiveChild(in: controlDir, named: "Music") ?? controlDir.appendingPathComponent("Music")
        let itunesDir = resolveCaseInsensitiveChild(in: controlDir, named: "iTunes") ?? controlDir.appendingPathComponent("iTunes")
        try fm.createDirectory(at: musicDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: itunesDir, withIntermediateDirectories: true)

        var musicFolders = (try? fm.contentsOfDirectory(at: musicDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]))?
            .filter { $0.lastPathComponent.uppercased().hasPrefix("F") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
        if musicFolders.isEmpty {
            for i in 0..<20 {
                let folder = musicDir.appendingPathComponent(String(format: "F%02d", i))
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                musicFolders.append(folder)
            }
        }

        let dbURL = resolveCaseInsensitiveChild(in: itunesDir, named: "iTunesDB") ?? itunesDir.appendingPathComponent("iTunesDB")
        let hadExistingDB = fm.fileExists(atPath: dbURL.path)
        let originalData = hadExistingDB ? try Data(contentsOf: dbURL) : makeEmptyDatabase(name: volumeURL.lastPathComponent)

        var parsed = try parseDatabase(originalData)
        var added = 0
        var overwritten = 0
        var skipped = 0
        var newMhits = Data()
        var newMhips = Data()
        var copiedFiles = [URL]()
        let macNow = UInt32(clamping: Int64(Date().timeIntervalSince1970) + Int64(macEpochOffset))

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
                        continue
                    }
                    if let existingFile = resolveIPodPath(existing.ipodPath, volumeURL: volumeURL),
                       existing.sectionIndex < parsed.sections.count {
                        try fm.createDirectory(at: existingFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                        let staging = existingFile.deletingLastPathComponent().appendingPathComponent(".gd-\(UUID().uuidString).tmp")
                        try fm.copyItem(at: entry.url, to: staging)
                        syncFile(at: staging)
                        if fm.fileExists(atPath: existingFile.path) {
                            _ = try fm.replaceItemAt(existingFile, withItemAt: staging)
                        } else {
                            try fm.moveItem(at: staging, to: existingFile)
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
                if let secIdx = parsed.trackSectionIndex {
                    let offsetInSec = parsed.sections[secIdx].count + newMhits.count - Int(newMhits.readUInt32LE(at: 8))
                    _ = offsetInSec
                }
                parsed.tracks[dedupKey] = ExistingTrack(sectionIndex: -1, mhitOffset: 0, ipodPath: ipodPath)
                added += 1
            }

            if added > 0 || overwritten > 0 {
                let updatedData = try spliceDatabase(parsed: parsed, addedCount: added, newMhits: newMhits, newMhips: newMhips)
                if hadExistingDB {
                    let backupURL = itunesDir.appendingPathComponent("iTunesDB.groovedock.bak")
                    if !fm.fileExists(atPath: backupURL.path) {
                        try? originalData.write(to: backupURL, options: .atomic)
                    }
                }
                let tempDB = itunesDir.appendingPathComponent(".iTunesDB.groovedock.\(UUID().uuidString)")
                try updatedData.write(to: tempDB)
                syncFile(at: tempDB)
                if fm.fileExists(atPath: dbURL.path) {
                    _ = try fm.replaceItemAt(dbURL, withItemAt: tempDB)
                } else {
                    try fm.moveItem(at: tempDB, to: dbURL)
                }
            }
        } catch {
            for file in copiedFiles { try? fm.removeItem(at: file) }
            throw error
        }

        progress(files.count, files.count, "Done")
        return IPodSyncResult(added: added, overwritten: overwritten, skipped: skipped, totalTracks: parsed.songCount + added)
    }

    // MARK: - iTunesDB Parser & Splicer

    private struct ExistingTrack {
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
                        let strBytes = section[strStart ..< (strStart + sLen)]
                        let decoded = decodeMhodString(strBytes, encoding: enc)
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
                tracks["\(a)|\(b)|\(title.lowercased())"] = ExistingTrack(sectionIndex: sectionIndex, mhitOffset: pos, ipodPath: ipodPath)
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

        var result = parsed.mhbdHeader
        let totalSize = result.count + updatedSections.reduce(0) { $0 + $1.count }
        result.writeUInt32LE(UInt32(totalSize), at: 8)
        for sec in updatedSections { result.append(sec) }
        return result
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

    // MARK: - Chunk Builders

    private static func makeEmptyDatabase(name: String) -> Data {
        var mhlt = Data()
        mhlt.appendASCII("mhlt")
        mhlt.appendUInt32LE(92)
        mhlt.appendUInt32LE(0)
        mhlt.appendZeros(80)

        let mhsdTracks = makeMhsd(type: 1, child: mhlt)

        let titleMhod = makeStringMhod(type: 1, string: name.isEmpty ? "iPod" : name)
        var mhyp = Data()
        mhyp.appendASCII("mhyp")
        mhyp.appendUInt32LE(108)
        mhyp.appendUInt32LE(UInt32(108 + titleMhod.count))
        mhyp.appendUInt32LE(1)
        mhyp.appendUInt32LE(0)
        mhyp.appendUInt32LE(1)
        mhyp.appendUInt32LE(UInt32(clamping: Int64(Date().timeIntervalSince1970) + Int64(macEpochOffset)))
        mhyp.appendUInt64LE(0x67726F6F7665646B)
        mhyp.appendUInt32LE(0)
        mhyp.appendUInt16LE(1)
        mhyp.appendUInt16LE(0)
        mhyp.appendUInt32LE(0)
        mhyp.appendZeros(60)
        precondition(mhyp.count == 108)
        mhyp.append(titleMhod)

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
        d.appendZeros(28)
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
        d.append(0)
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

    // MARK: - Helpers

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
        if headerLen >= 196, pos + 196 <= section.count {
            let sampleCount = UInt64(max(0, round(info.duration * Double(srate))))
            section.writeUInt64LE(sampleCount, at: pos + 188)
        }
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
        NSError(domain: "GrooveDock", code: 3, userInfo: [NSLocalizedDescriptionKey: text])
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
