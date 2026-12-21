import Foundation

struct Job: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var source: URL
    var customTitle: String?
    var targetPlaylist: String?
    var state = "Waiting"
    var progress: Double?
    var status = ""
    var detail = ""
    var output: URL?
    var convertedFiles = [URL]()
    var pushedToIPod = false

    var label: String { customTitle ?? (source.isFileURL ? source.lastPathComponent : Gamdl.label(for: source)) }
}

enum TransferQueueStore {
    static let inFlightStates: Set<String> = ["Downloading", "Inspecting", "Converting", "Syncing iPod"]

    static func defaultQueueFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("GrooveDock", isDirectory: true)
            .appendingPathComponent("transfer-queue.json")
    }

    static func save(_ jobs: [Job], to fileURL: URL = defaultQueueFileURL()) {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let cleaned = jobs.map { job -> Job in
                var copy = job
                if inFlightStates.contains(copy.state) {
                    copy.progress = nil
                }
                return copy
            }
            let data = try JSONEncoder().encode(cleaned)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Best-effort local queue persistence
        }
    }

    static func load(from fileURL: URL = defaultQueueFileURL()) -> [Job] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Job].self, from: data) else {
            return []
        }
        return decoded.map { job in
            var copy = job
            if inFlightStates.contains(copy.state) {
                copy.state = "Waiting"
                copy.progress = nil
                copy.status = "Interrupted — ready to resume"
            }
            return copy
        }
    }
}

enum GrooveDockDeepLink: Equatable, Sendable {
    case enqueue(urls: [URL], queries: [String], entity: CatalogEntity, playlistName: String?, autostart: Bool)
    case search(query: String, entity: CatalogEntity)
    case startQueue
}

enum AgentBridge {
    static let queueChangedNotification = Notification.Name("local.groovedock.queueDidChange")
    static let cliCommands: Set<String> = [
        "status", "library", "playlist", "search", "download", "queue", "enqueue", "sync-music", "mcp", "--mcp", "--cli", "--help", "-h", "help"
    ]

    static func shouldRunHeadless(arguments: [String]) -> Bool {
        guard let first = arguments.dropFirst().first else { return false }
        return cliCommands.contains(first.lowercased())
    }

    // MARK: - Deep Link URL Scheme (groovedock://)

    static func parseDeepLink(_ url: URL) -> GrooveDockDeepLink? {
        guard url.scheme?.lowercased() == "groovedock",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let action = (url.host ?? comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        let items = decodeFormQueryItems(comps)
        let rawType = items.first(where: { $0.name == "type" })?.value.lowercased()
        let entity: CatalogEntity = rawType == "song" ? .song : .album

        switch action {
        case "start":
            return .startQueue

        case "search":
            let q = (items.first(where: { $0.name == "q" || $0.name == "query" })?.value ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return nil }
            return .search(query: q, entity: entity)

        case "enqueue", "download", "add":
            var urls = [URL]()
            var queries = [String]()
            for item in items {
                let val = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !val.isEmpty else { continue }
                if item.name == "url" {
                    if let parsed = try? Gamdl.parseURLs(val) {
                        for u in parsed where !urls.contains(u) { urls.append(u) }
                    } else if FileManager.default.fileExists(atPath: val) {
                        let fURL = URL(fileURLWithPath: val)
                        if !urls.contains(fURL) { urls.append(fURL) }
                    }
                } else if item.name == "q" || item.name == "query" {
                    queries.append(val)
                }
            }
            guard !urls.isEmpty || !queries.isEmpty else { return nil }
            let playlist = items.first(where: { $0.name == "playlist" })?.value
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanPlaylist = (playlist?.isEmpty == false) ? playlist : nil
            let autoRaw = items.first(where: { $0.name == "autostart" || $0.name == "start" })?.value.lowercased()
            let autostart = autoRaw == "1" || autoRaw == "true" || autoRaw == "yes"
            return .enqueue(urls: urls, queries: queries, entity: entity, playlistName: cleanPlaylist, autostart: autostart)

        default:
            return nil
        }
    }

    private static func decodeFormQueryItems(_ comps: URLComponents) -> [(name: String, value: String)] {
        guard let rawQuery = comps.percentEncodedQuery, !rawQuery.isEmpty else { return [] }
        return rawQuery.split(separator: "&").map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let rawName = String(parts[0]).replacingOccurrences(of: "+", with: " ")
            let rawVal = parts.count > 1 ? String(parts[1]).replacingOccurrences(of: "+", with: " ") : ""
            return (
                name: rawName.removingPercentEncoding ?? rawName,
                value: rawVal.removingPercentEncoding ?? rawVal
            )
        }
    }

    static func makeEnqueueDeepLink(
        urls: [URL] = [],
        queries: [String] = [],
        entity: CatalogEntity = .album,
        playlistName: String? = nil,
        autostart: Bool = true
    ) -> URL? {
        guard !urls.isEmpty || !queries.isEmpty else { return nil }
        var comps = URLComponents()
        comps.scheme = "groovedock"
        comps.host = "enqueue"
        var qItems = [URLQueryItem]()
        for u in urls { qItems.append(URLQueryItem(name: "url", value: u.absoluteString)) }
        for q in queries { qItems.append(URLQueryItem(name: "q", value: q)) }
        qItems.append(URLQueryItem(name: "type", value: entity.apiEntity))
        if let playlistName, !playlistName.isEmpty {
            qItems.append(URLQueryItem(name: "playlist", value: playlistName))
        }
        qItems.append(URLQueryItem(name: "autostart", value: autostart ? "1" : "0"))
        comps.queryItems = qItems
        return comps.url
    }

    // MARK: - Structured Status, Library, Search & Download Payloads

    static func statusPayload(volumeURL: URL? = nil) -> [String: Any] {
        let tools: [String: Any] = [
            "ffmpeg": Conversion.discover("ffmpeg")?.path ?? NSNull(),
            "ffprobe": Conversion.discover("ffprobe")?.path ?? NSNull(),
            "gamdl": Gamdl.discover()?.path ?? NSNull(),
            "gamdlAuthenticated": Gamdl.isAuthenticated()
        ]
        let resolvedVol = volumeURL ?? IPod.connectedVolumes().first
        guard let vol = resolvedVol, IPod.isIPodVolume(vol) else {
            return [
                "connected": false,
                "tools": tools
            ]
        }

        _ = try? IPod.syncPlayCountsAndOTG(on: vol)
        let info = IPod.deviceInfo(for: vol)
        let lib = (try? IPod.loadLibrary(from: vol)) ?? IPodLibrary(tracks: [], playlists: [])
        let health = try? IPod.scanHealth(on: vol)
        let stats = IPod.listeningStats(from: lib.tracks, limit: 8)
        let notes = IPod.listNotes(on: vol)

        func mapRanked(_ list: [IPodRankedStat]) -> [[String: Any]] {
            list.map {
                [
                    "title": $0.title,
                    "subtitle": $0.subtitle,
                    "plays": $0.plays,
                    "trackCount": $0.trackCount,
                    "listeningSeconds": Int($0.listeningSeconds)
                ]
            }
        }

        return [
            "connected": true,
            "tools": tools,
            "device": [
                "name": info.name,
                "volumePath": info.volumeURL.path,
                "modelNumber": info.modelNumber,
                "firmwareVersion": info.firmwareVersion,
                "serialNumber": info.serialNumber,
                "fileSystem": info.fileSystem,
                "totalBytes": info.totalBytes,
                "freeBytes": info.freeBytes,
                "audioBytes": info.audioBytes
            ],
            "health": [
                "isHealthy": health?.isHealthy ?? true,
                "missingTrackCount": health?.missingTrackIDs.count ?? 0,
                "orphanedFileCount": health?.orphanedFiles.count ?? 0,
                "unlinkedAlbumTracks": health?.unlinkedAlbumTracks ?? 0
            ],
            "library": [
                "songCount": lib.tracks.count,
                "playlists": lib.playlists.filter { !$0.isMaster }.map { ["name": $0.name, "trackCount": $0.trackIDs.count] },
                "noteCount": notes.count
            ],
            "listeningStats": [
                "totalPlays": stats.totalPlays,
                "totalListeningSeconds": Int(stats.totalListeningSeconds),
                "playedTracksCount": stats.playedTracksCount,
                "ratedTracksCount": stats.ratedTracksCount,
                "soundCheckTracksCount": stats.soundCheckTracksCount,
                "topArtists": mapRanked(stats.topArtists),
                "topAlbums": mapRanked(stats.topAlbums),
                "topTracks": mapRanked(stats.topTracks),
                "topGenres": mapRanked(stats.topGenres)
            ]
        ]
    }

    static func libraryPayload(volumeURL: URL? = nil, query: String = "", limit: Int = 50) throws -> [String: Any] {
        guard let vol = volumeURL ?? IPod.connectedVolumes().first, IPod.isIPodVolume(vol) else {
            throw agentError("No stock iPod volume is currently mounted.")
        }
        let lib = try IPod.loadLibrary(from: vol)
        let tokens = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let matched = tokens.isEmpty ? lib.tracks : lib.tracks.filter { t in
            let hay = "\(t.title) \(t.artist) \(t.album) \(t.albumArtist) \(t.genre) \(t.year > 0 ? String(t.year) : "")".lowercased()
            return tokens.allSatisfy { hay.contains($0) }
        }
        let capped = matched.prefix(max(1, min(500, limit))).map { t -> [String: Any] in
            [
                "id": t.id,
                "title": t.title,
                "artist": t.artist,
                "album": t.album,
                "genre": t.genre,
                "year": t.year,
                "duration": t.durationFormatted,
                "playCount": t.playCount,
                "stars": t.stars,
                "soundCheckDB": SoundCheck.formattedDB(t.soundCheck) ?? NSNull()
            ]
        }
        return [
            "volumePath": vol.path,
            "totalTracks": lib.tracks.count,
            "matchedCount": matched.count,
            "tracks": Array(capped),
            "playlists": lib.playlists.filter { !$0.isMaster }.map { ["id": $0.id, "name": $0.name, "trackCount": $0.trackIDs.count] }
        ]
    }

    static func createOrUpdatePlaylistPayload(
        name: String,
        trackIDs: [UInt32] = [],
        queries: [String] = [],
        allMatchesPerQuery: Bool = false,
        mode: String = "replace",
        volumeURL: URL? = nil
    ) throws -> [String: Any] {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw agentError("Playlist name cannot be empty.")
        }
        guard let vol = volumeURL ?? IPod.connectedVolumes().first, IPod.isIPodVolume(vol) else {
            throw agentError("No stock iPod volume is currently mounted.")
        }

        let lib = try IPod.loadLibrary(from: vol)
        let normalizedMode = mode.lowercased()
        let existing = lib.playlists.first { !$0.isMaster && !$0.isSmart && $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }

        if normalizedMode == "delete" {
            guard let existing else {
                throw agentError("Playlist '\(trimmedName)' was not found on \(vol.lastPathComponent).")
            }
            try IPod.deletePlaylist(id: existing.id, on: vol)
            return [
                "deleted": true,
                "playlistId": existing.id,
                "name": existing.name,
                "volumePath": vol.path
            ]
        }

        let tracksByID = Dictionary(uniqueKeysWithValues: lib.tracks.map { ($0.id, $0) })
        var orderedIDs = [UInt32]()
        if normalizedMode == "append", let existing {
            orderedIDs.append(contentsOf: existing.trackIDs.filter { tracksByID[$0] != nil })
        }

        func appendUnique(_ id: UInt32) {
            if tracksByID[id] != nil && !orderedIDs.contains(id) {
                orderedIDs.append(id)
            }
        }

        for id in trackIDs {
            appendUnique(id)
        }

        var unmatchedQueries = [String]()
        for rawQuery in queries {
            let clean = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let tokens = clean
                .lowercased()
                .replacingOccurrences(of: " — ", with: " ")
                .replacingOccurrences(of: " - ", with: " ")
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
            guard !tokens.isEmpty else { continue }

            let scored: [(track: IPodTrack, score: Int)] = lib.tracks.compactMap { t in
                let hay = "\(t.title) \(t.artist) \(t.album) \(t.albumArtist) \(t.genre) \(t.year > 0 ? String(t.year) : "")".lowercased()
                guard tokens.allSatisfy({ hay.contains($0) }) else { return nil }
                var score = 10
                if t.title.caseInsensitiveCompare(clean) == .orderedSame { score += 100 }
                if "\(t.artist) \(t.title)".lowercased() == tokens.joined(separator: " ")
                    || "\(t.title) \(t.artist)".lowercased() == tokens.joined(separator: " ") {
                    score += 80
                }
                if t.title.lowercased().contains(tokens.joined(separator: " ")) { score += 40 }
                return (t, score)
            }

            if scored.isEmpty {
                unmatchedQueries.append(clean)
            } else if allMatchesPerQuery {
                let sortedAlbumOrder = scored.map(\.track).sorted {
                    if $0.album.caseInsensitiveCompare($1.album) != .orderedSame {
                        return $0.album.localizedCaseInsensitiveCompare($1.album) == .orderedAscending
                    }
                    if $0.discNumber != $1.discNumber { return $0.discNumber < $1.discNumber }
                    if $0.trackNumber != $1.trackNumber { return $0.trackNumber < $1.trackNumber }
                    return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                for m in sortedAlbumOrder { appendUnique(m.id) }
            } else if let best = scored.max(by: { $0.score < $1.score })?.track {
                appendUnique(best.id)
            }
        }

        let plID = try IPod.upsertPlaylist(name: trimmedName, trackIDs: orderedIDs, on: vol)
        let resolvedTracks = orderedIDs.compactMap { tracksByID[$0] }.map { t -> [String: Any] in
            [
                "id": t.id,
                "title": t.title,
                "artist": t.artist,
                "album": t.album,
                "duration": t.durationFormatted
            ]
        }

        return [
            "playlistId": plID,
            "name": trimmedName,
            "mode": normalizedMode == "append" ? "append" : "replace",
            "volumePath": vol.path,
            "trackCount": resolvedTracks.count,
            "tracks": resolvedTracks,
            "unmatchedQueries": unmatchedQueries
        ]
    }

    static func searchPayload(query: String, entity: CatalogEntity = .album, limit: Int = 10) async throws -> [String: Any] {
        let results = try await Gamdl.searchCatalog(term: query, entity: entity, limit: limit)
        return [
            "query": query,
            "type": entity.apiEntity,
            "count": results.count,
            "results": results.map { item -> [String: Any] in
                [
                    "id": item.id,
                    "type": item.kind.apiEntity,
                    "title": item.title,
                    "artist": item.artist,
                    "album": item.album,
                    "genre": item.genre,
                    "year": item.year,
                    "trackCount": item.trackCount,
                    "duration": item.durationFormatted,
                    "appleMusicURL": item.appleMusicURL.absoluteString,
                    "previewURL": item.previewURL?.absoluteString ?? NSNull()
                ]
            }
        ]
    }

    static func downloadAndSync(
        inputs: [String],
        entity: CatalogEntity = .album,
        preset: Preset = .ipod,
        outputRoot: URL? = nil,
        volumeURL: URL? = nil,
        pushToIPod: Bool = true,
        playlistName: String? = nil,
        soundCheck: Bool = true,
        overwrite: Bool = false,
        syncMusicApp: Bool = false,
        onProgress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> [String: Any] {
        guard !inputs.isEmpty else { throw agentError("Provide at least one Apple Music URL, search query, or local audio path.") }
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else {
            throw agentError("FFmpeg and ffprobe are required. Install FFmpeg with Homebrew.")
        }

        let targetRoot = outputRoot ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/GrooveDock")
        try FileManager.default.createDirectory(at: targetRoot, withIntermediateDirectories: true)

        let targetIPod: URL?
        if pushToIPod {
            targetIPod = volumeURL ?? IPod.connectedVolumes().first
        } else {
            targetIPod = nil
        }

        var remoteURLs = [URL]()
        var localFiles = [URL]()
        var resolvedCatalog = [[String: String]]()

        for raw in inputs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let expandedPath = (trimmed as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: expandedPath, isDirectory: &isDir) {
                let u = URL(fileURLWithPath: expandedPath)
                if isDir.boolValue {
                    for f in Gamdl.downloadedFiles(in: u) where !localFiles.contains(f) { localFiles.append(f) }
                } else if !localFiles.contains(u) {
                    localFiles.append(u)
                }
            } else if let parsed = try? Gamdl.parseURLs(trimmed), !parsed.isEmpty {
                for u in parsed where !remoteURLs.contains(u) { remoteURLs.append(u) }
            } else {
                onProgress("Searching Apple Music for '\(trimmed)'…")
                let matches = try await Gamdl.searchCatalog(term: trimmed, entity: entity, limit: 5)
                guard let best = matches.first else {
                    throw agentError("No Apple Music \(entity.apiEntity) found matching '\(trimmed)'.")
                }
                if !remoteURLs.contains(best.appleMusicURL) {
                    remoteURLs.append(best.appleMusicURL)
                }
                resolvedCatalog.append([
                    "query": trimmed,
                    "matchedTitle": best.title,
                    "matchedArtist": best.artist,
                    "appleMusicURL": best.appleMusicURL.absoluteString
                ])
            }
        }

        var stagingDirs = [URL]()
        defer { for dir in stagingDirs { try? FileManager.default.removeItem(at: dir) } }

        var allSources = localFiles
        var discoveredM3Us = [ParsedM3UPlaylist]()

        if !remoteURLs.isEmpty {
            guard let gamdl = Gamdl.discover() else {
                throw agentError("gamdl is not installed. Install with 'pipx install gamdl'.")
            }
            for remoteURL in remoteURLs {
                onProgress("Downloading \(remoteURL.absoluteString)…")
                let stage = targetRoot.appendingPathComponent(".groovedock-agent-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
                stagingDirs.append(stage)
                let tracker = GamdlProgressTracker()
                let res = try await CommandRunner().run(
                    gamdl,
                    Gamdl.arguments(url: remoteURL, outputDir: stage, preset: preset, overwrite: overwrite),
                    environment: Gamdl.environment()
                ) { chunk in
                    let st = tracker.ingest(chunk)
                    if !st.status.isEmpty { onProgress(st.status) }
                }
                if res.status != 0 {
                    throw agentError(Gamdl.errorMessage(stdout: res.stdout, stderr: res.stderr))
                }
                allSources.append(contentsOf: Gamdl.downloadedFiles(in: stage))
                discoveredM3Us.append(contentsOf: Gamdl.discoveredPlaylists(in: stage))
            }
        }

        guard !allSources.isEmpty else {
            throw agentError("No downloadable or readable audio files were produced.")
        }

        var convertedInfos = [(url: URL, info: MediaInfo)]()
        var sourceIndexByPath = [String: Int]()

        for (idx, file) in allSources.enumerated() {
            sourceIndexByPath[file.standardizedFileURL.path.lowercased()] = idx
            let inspected = try await CommandRunner().run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", file.path])
            guard inspected.status == 0 else { throw agentError(inspected.stderr) }
            let info = try MediaInfo.parse(inspected.stdout)
            let target = Conversion.destination(root: targetRoot, source: file, info: info)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

            if !FileManager.default.fileExists(atPath: target.path) || overwrite {
                onProgress("Converting (\(idx + 1)/\(allSources.count)) \(target.lastPathComponent)…")
                let staging = target.deletingLastPathComponent().appendingPathComponent(".gd-agent-\(UUID().uuidString).m4a")
                defer { try? FileManager.default.removeItem(at: staging) }
                let conv = try await CommandRunner().run(ffmpeg, Conversion.arguments(source: file, output: staging, preset: preset, info: info, overwrite: true))
                guard conv.status == 0 else { throw agentError(conv.stderr) }
                if FileManager.default.fileExists(atPath: target.path) {
                    _ = try FileManager.default.replaceItemAt(target, withItemAt: staging)
                } else {
                    try FileManager.default.moveItem(at: staging, to: target)
                }
            }

            let finalProbe = try await CommandRunner().run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", target.path])
            var finalInfo = (finalProbe.status == 0 ? try? MediaInfo.parse(finalProbe.stdout) : nil) ?? info
            if soundCheck && finalInfo.soundCheck == 0 && targetIPod != nil {
                finalInfo.soundCheck = await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: target) ?? 0
            }
            convertedInfos.append((target, finalInfo))
        }

        var ipodSummary: [String: Any] = ["pushed": false]
        var syncedPlaylists = [String]()
        let addedToMusicApp = syncMusicApp ? ((try? MusicAppBridge.importFilesIntoMusicApp(convertedInfos))?.count ?? 0) : 0

        if let vol = targetIPod, IPod.isIPodVolume(vol) {
            onProgress("Syncing \(convertedInfos.count) track(s) to \(vol.lastPathComponent)…")
            let synced = try IPod.pushWithTrackIDs(files: convertedInfos, to: vol, overwrite: overwrite)
            if let explicitPL = playlistName?.trimmingCharacters(in: .whitespacesAndNewlines), !explicitPL.isEmpty, !synced.trackIDs.isEmpty {
                let lib = try IPod.loadLibrary(from: vol)
                let existingPL = lib.playlists.first { !$0.isMaster && !$0.isSmart && $0.name.caseInsensitiveCompare(explicitPL) == .orderedSame }
                var combined = existingPL?.trackIDs ?? []
                for tid in synced.trackIDs where !combined.contains(tid) { combined.append(tid) }
                _ = try IPod.upsertPlaylist(name: explicitPL, trackIDs: combined, on: vol)
                syncedPlaylists.append(explicitPL)
            }
            for m3u in discoveredM3Us {
                let ordered = m3u.trackURLs.compactMap { u -> UInt32? in
                    guard let i = sourceIndexByPath[u.standardizedFileURL.path.lowercased()],
                          synced.trackIDs.indices.contains(i) else { return nil }
                    return synced.trackIDs[i]
                }
                if !ordered.isEmpty {
                    _ = try? IPod.upsertPlaylist(name: m3u.name, trackIDs: ordered, on: vol)
                    syncedPlaylists.append(m3u.name)
                }
            }
            if syncMusicApp {
                let devInfo = IPod.deviceInfo(for: vol)
                _ = try? MusicAppBridge.synchronizeWithMusicApp(on: vol, macArchiveRoot: targetRoot, serialNumber: devInfo.serialNumber)
            }
            ipodSummary = [
                "pushed": true,
                "volumePath": vol.path,
                "added": synced.result.added,
                "overwritten": synced.result.overwritten,
                "skipped": synced.result.skipped,
                "totalTracksOnIPod": synced.result.totalTracks,
                "syncedPlaylists": syncedPlaylists
            ]
        }

        return [
            "outputFolder": targetRoot.path,
            "trackCount": convertedInfos.count,
            "addedToMusicApp": addedToMusicApp,
            "files": convertedInfos.map(\.url.path),
            "resolvedCatalogMatches": resolvedCatalog,
            "ipod": ipodSummary
        ]
    }

    static func openDeepLinkInApp(_ deepLinkURL: URL) throws {
        let openBin = URL(fileURLWithPath: "/usr/bin/open")
        let proc = Process()
        proc.executableURL = openBin
        proc.arguments = [deepLinkURL.absoluteString]
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw agentError("Failed to open GrooveDock URL scheme (\(deepLinkURL.absoluteString)). Rebuild GrooveDock.app first.")
        }
    }

    static func queueStatusPayload(queueFileURL: URL = TransferQueueStore.defaultQueueFileURL()) -> [String: Any] {
        let jobs = TransferQueueStore.load(from: queueFileURL)
        return [
            "queueFile": queueFileURL.path,
            "totalCount": jobs.count,
            "waitingCount": jobs.filter { $0.state == "Waiting" }.count,
            "completedUnsyncedCount": jobs.filter { $0.state == "Completed" && !$0.pushedToIPod }.count,
            "items": jobs.map { j -> [String: Any] in
                [
                    "id": j.id.uuidString,
                    "label": j.label,
                    "source": j.source.absoluteString,
                    "state": j.state,
                    "playlist": j.targetPlaylist ?? NSNull(),
                    "pushedToIPod": j.pushedToIPod
                ]
            }
        ]
    }

    static func queueItemsToDisk(
        inputs: [String],
        entity: CatalogEntity = .album,
        playlistName: String? = nil,
        autostartInApp: Bool = false,
        queueFileURL: URL = TransferQueueStore.defaultQueueFileURL()
    ) async throws -> [String: Any] {
        if inputs.isEmpty {
            return queueStatusPayload(queueFileURL: queueFileURL)
        }

        let cleanPlaylist: String? = {
            let trimmed = playlistName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }()

        var jobs = TransferQueueStore.load(from: queueFileURL)
        var addedItems = [[String: Any]]()

        func appendIfNotWaiting(_ job: Job) {
            if !jobs.contains(where: { $0.source == job.source && $0.state == "Waiting" }) {
                jobs.append(job)
                addedItems.append([
                    "label": job.label,
                    "source": job.source.absoluteString,
                    "playlist": job.targetPlaylist ?? NSNull()
                ])
            }
        }

        for raw in inputs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let expanded = (trimmed as NSString).expandingTildeInPath
            var isDir: ObjCBool = false

            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir) {
                let u = URL(fileURLWithPath: expanded)
                if isDir.boolValue {
                    for f in Gamdl.downloadedFiles(in: u) {
                        appendIfNotWaiting(Job(source: f, targetPlaylist: cleanPlaylist))
                    }
                } else {
                    appendIfNotWaiting(Job(source: u, targetPlaylist: cleanPlaylist))
                }
            } else if let parsed = try? Gamdl.parseURLs(trimmed), !parsed.isEmpty {
                for u in parsed {
                    appendIfNotWaiting(Job(source: u, targetPlaylist: cleanPlaylist))
                }
            } else {
                let matches = try await Gamdl.searchCatalog(term: trimmed, entity: entity, limit: 4)
                guard let best = matches.first else {
                    throw agentError("No Apple Music \(entity.apiEntity) found matching '\(trimmed)'.")
                }
                let label = best.kind == .album ? "\(best.title) — \(best.artist) (Album)" : "\(best.title) — \(best.artist)"
                appendIfNotWaiting(Job(source: best.appleMusicURL, customTitle: label, targetPlaylist: cleanPlaylist))
            }
        }

        TransferQueueStore.save(jobs, to: queueFileURL)
        if queueFileURL == TransferQueueStore.defaultQueueFileURL() {
            DistributedNotificationCenter.default().postNotificationName(
                queueChangedNotification,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }

        if autostartInApp, let startLink = URL(string: "groovedock://start") {
            try openDeepLinkInApp(startLink)
        }

        return [
            "addedCount": addedItems.count,
            "added": addedItems,
            "waitingCount": jobs.filter { $0.state == "Waiting" }.count,
            "totalInQueue": jobs.count,
            "autostarted": autostartInApp,
            "queueFile": queueFileURL.path
        ]
    }

    static func syncMusicLibraryPayload(volumeURL: URL? = nil, outputRoot: URL? = nil) throws -> [String: Any] {
        guard let vol = volumeURL ?? IPod.connectedVolumes().first else {
            throw agentError("No iPod is currently connected.")
        }
        let cwSync = try IPod.syncPlayCountsAndOTGDetailed(on: vol)
        let devInfo = IPod.deviceInfo(for: vol)
        let archive = outputRoot
            ?? URL(fileURLWithPath: UserDefaults.standard.string(forKey: "output") ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/GrooveDock").path)
        let report = try MusicAppBridge.synchronizeWithMusicApp(
            on: vol,
            macArchiveRoot: archive,
            serialNumber: devInfo.serialNumber,
            freshClickWheelDeltas: cwSync.deltasByTrackID
        )
        return [
            "volumePath": vol.path,
            "importedToMusicApp": report.importedToMusicApp,
            "removedFromIPod": report.removedFromIPod,
            "musicPlaysAdded": report.musicPlaysAdded,
            "musicRatingsUpdated": report.musicRatingsUpdated,
            "ipodTracksUpdated": report.ipodTracksUpdated,
            "playlistsMirrored": report.playlistsMirrored,
            "summary": report.summaryBanner
        ]
    }

    // MARK: - Headless CLI Entrypoint

    static func runHeadlessIfRequested(arguments: [String]) async -> Bool {
        guard shouldRunHeadless(arguments: arguments) else { return false }
        var args = Array(arguments.dropFirst())
        if args.first == "--cli" { args.removeFirst() }
        let cmd = (args.first ?? "--help").lowercased()
        if !args.isEmpty { args.removeFirst() }

        if cmd == "mcp" || cmd == "--mcp" {
            await runMCPServer()
            return true
        }
        if cmd == "--help" || cmd == "-h" || cmd == "help" {
            printUsage()
            return true
        }

        do {
            switch cmd {
            case "status":
                let vol = flagValue("--volume", in: &args).map(URL.init(fileURLWithPath:))
                printJSON(statusPayload(volumeURL: vol))

            case "library":
                let vol = flagValue("--volume", in: &args).map(URL.init(fileURLWithPath:))
                let limit = flagValue("--limit", in: &args).flatMap(Int.init) ?? 50
                let query = flagValue("--query", in: &args) ?? positional(in: args).joined(separator: " ")
                printJSON(try libraryPayload(volumeURL: vol, query: query, limit: limit))

            case "playlist":
                let vol = flagValue("--volume", in: &args).map(URL.init(fileURLWithPath:))
                let idsRaw = flagValue("--ids", in: &args) ?? ""
                let trackIDs = idsRaw
                    .split(separator: ",")
                    .compactMap { UInt32($0.trimmingCharacters(in: .whitespaces)) }
                let allMatches = consumeFlag("--all-matches", in: &args)
                let isDelete = consumeFlag("--delete", in: &args)
                let isAppend = consumeFlag("--append", in: &args)
                _ = consumeFlag("--replace", in: &args)
                let pos = positional(in: args)
                guard let name = pos.first else {
                    throw agentError("Usage: groovedock playlist <name> [queries...] [--ids 101,102] [--all-matches] [--append|--replace|--delete] [--volume <path>]")
                }
                let mode = isDelete ? "delete" : (isAppend ? "append" : "replace")
                printJSON(try createOrUpdatePlaylistPayload(
                    name: name,
                    trackIDs: trackIDs,
                    queries: Array(pos.dropFirst()),
                    allMatchesPerQuery: allMatches,
                    mode: mode,
                    volumeURL: vol
                ))

            case "search":
                let typeStr = flagValue("--type", in: &args)?.lowercased()
                let entity: CatalogEntity = typeStr == "song" ? .song : .album
                let limit = flagValue("--limit", in: &args).flatMap(Int.init) ?? 10
                let query = positional(in: args).joined(separator: " ")
                guard !query.isEmpty else { throw agentError("Usage: groovedock search <query> [--type album|song] [--limit 10]") }
                printJSON(try await searchPayload(query: query, entity: entity, limit: limit))

            case "download":
                let typeStr = flagValue("--type", in: &args)?.lowercased()
                let entity: CatalogEntity = typeStr == "song" ? .song : .album
                let presetStr = flagValue("--preset", in: &args)?.lowercased()
                let preset: Preset = presetStr == "aac" ? .aac : (presetStr == "alac" ? .alac : .ipod)
                let playlist = flagValue("--playlist", in: &args)
                let outDir = flagValue("--output", in: &args).map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
                let vol = flagValue("--volume", in: &args).map(URL.init(fileURLWithPath:))
                let noPush = consumeFlag("--no-push", in: &args)
                let noSC = consumeFlag("--no-soundcheck", in: &args)
                let noMusicApp = consumeFlag("--no-music-app", in: &args)
                let overwrite = consumeFlag("--overwrite", in: &args)
                let quiet = consumeFlag("--json", in: &args)
                let inputs = positional(in: args)
                let result = try await downloadAndSync(
                    inputs: inputs,
                    entity: entity,
                    preset: preset,
                    outputRoot: outDir,
                    volumeURL: vol,
                    pushToIPod: !noPush,
                    playlistName: playlist,
                    soundCheck: !noSC,
                    overwrite: overwrite,
                    syncMusicApp: !noMusicApp
                ) { msg in
                    if !quiet { FileHandle.standardError.write(Data(("[GrooveDock] " + msg + "\n").utf8)) }
                }
                printJSON(result)

            case "queue", "enqueue":
                let typeStr = flagValue("--type", in: &args)?.lowercased()
                let entity: CatalogEntity = typeStr == "song" ? .song : .album
                let playlist = flagValue("--playlist", in: &args)
                let clearAll = consumeFlag("--clear", in: &args)
                let listOnly = consumeFlag("--list", in: &args)
                let autostart = consumeFlag("--autostart", in: &args) || consumeFlag("--start", in: &args)
                _ = consumeFlag("--no-autostart", in: &args)

                if clearAll {
                    TransferQueueStore.save([])
                    DistributedNotificationCenter.default().postNotificationName(queueChangedNotification, object: nil, userInfo: nil, deliverImmediately: true)
                    printJSON(["cleared": true, "totalCount": 0])
                } else if listOnly || positional(in: args).isEmpty {
                    printJSON(queueStatusPayload())
                } else {
                    let result = try await queueItemsToDisk(
                        inputs: positional(in: args),
                        entity: entity,
                        playlistName: playlist,
                        autostartInApp: autostart
                    )
                    printJSON(result)
                }

            case "sync-music":
                let vol = flagValue("--volume", in: &args).map(URL.init(fileURLWithPath:))
                printJSON(try syncMusicLibraryPayload(volumeURL: vol))

            default:
                throw agentError("Unknown command '\(cmd)'. Run with --help for usage.")
            }
        } catch {
            printJSON(["error": error.localizedDescription])
            exit(1)
        }
        return true
    }

    // MARK: - Model Context Protocol (MCP) JSON-RPC 2.0 Server (stdio)

    static func mcpToolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "ipod_status",
                "description": "Inspect connected stock iPod hardware, free space, database health, playlists, and Click Wheel listening stats (top artists, albums, songs, and genres) to tailor music recommendations.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "volume_path": ["type": "string", "description": "Optional mounted iPod volume path (auto-detected if omitted)."]
                    ]
                ]
            ],
            [
                "name": "ipod_library",
                "description": "Search or list tracks and playlists already stored on the connected iPod so recommendations avoid duplicates.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Optional search keywords matching title, artist, album, genre, or year."],
                        "limit": ["type": "integer", "description": "Maximum tracks to return (default 50)."],
                        "volume_path": ["type": "string", "description": "Optional mounted iPod volume path (auto-detected if omitted)."]
                    ]
                ]
            ],
            [
                "name": "create_ipod_playlist",
                "description": "Create, replace, append to, or delete a playlist on the connected stock iPod using iTunesDB track IDs and/or search queries matched against songs already on the iPod.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string", "description": "Playlist name on the iPod (e.g. 'Late Night Drive')."],
                        "track_ids": [
                            "type": "array",
                            "items": ["type": "integer"],
                            "description": "Optional iTunesDB track IDs (from ipod_library) in desired playlist order."
                        ],
                        "queries": [
                            "type": "array",
                            "items": ["type": "string"],
                            "description": "Optional song, artist, or album search queries matched against tracks already on the iPod."
                        ],
                        "all_matches": [
                            "type": "boolean",
                            "description": "If true, each query adds all matching tracks (e.g. a full album or artist) instead of only the best-matching song (default: false)."
                        ],
                        "mode": [
                            "type": "string",
                            "enum": ["replace", "append", "delete"],
                            "description": "Playlist update mode: 'replace' creates or sets exact tracks (default), 'append' adds tracks to an existing playlist, 'delete' removes the playlist."
                        ],
                        "volume_path": ["type": "string", "description": "Optional mounted iPod volume path (auto-detected if omitted)."]
                    ],
                    "required": ["name"]
                ]
            ],
            [
                "name": "search_apple_music",
                "description": "Search the Apple Music catalog for albums or songs and return metadata, 30s preview URLs, and direct Apple Music URLs.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Artist, album, or song search term."],
                        "type": ["type": "string", "enum": ["album", "song"], "description": "Catalog entity type (default: album)."],
                        "limit": ["type": "integer", "description": "Number of results (1-25, default 10)."]
                    ],
                    "required": ["query"]
                ]
            ],
            [
                "name": "download_music",
                "description": "Download recommended music from Apple Music URLs or search queries via gamdl, convert to 4th-gen iPod compatible 16-bit/44.1 kHz stereo ALAC with Sound Check volume leveling, push to the connected iPod, and optionally add to an iPod playlist.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "items": [
                            "type": "array",
                            "items": ["type": "string"],
                            "description": "List of Apple Music URLs, natural search queries (e.g. 'Boards of Canada - Music Has the Right to Children'), or local audio paths."
                        ],
                        "type": ["type": "string", "enum": ["album", "song"], "description": "When an item is a search query, match an album or single song (default: album)."],
                        "push_to_ipod": ["type": "boolean", "description": "Push converted tracks to the connected iPod if mounted (default: true)."],
                        "playlist_name": ["type": "string", "description": "Optional iPod playlist name to create or append the downloaded tracks into."],
                        "overwrite": ["type": "boolean", "description": "Overwrite existing files if already present (default: false)."]
                    ],
                    "required": ["items"]
                ]
            ],
            [
                "name": "enqueue_in_app",
                "description": "Add Apple Music URLs, natural search queries, or local files to GrooveDock's persistent Transfer Queue on disk (works even when GrooveDock.app is closed, and live-updates GrooveDock.app if open). Pass empty items to inspect the current queue.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "items": [
                            "type": "array",
                            "items": ["type": "string"],
                            "description": "Apple Music URLs, natural search queries (e.g. 'Air - Moon Safari'), or local file paths to save in the Transfer Queue. Omit or pass [] to list current queue."
                        ],
                        "type": ["type": "string", "enum": ["album", "song"], "description": "Catalog entity type when resolving search queries (default: album)."],
                        "playlist_name": ["type": "string", "description": "Optional iPod playlist name to assign when the queued items are pushed."],
                        "autostart": ["type": "boolean", "description": "Open GrooveDock.app and start processing the queue immediately (default: false — quietly saves to queue for later)."]
                    ]
                ]
            ],
            [
                "name": "sync_music_library",
                "description": "Lossless two-way bridge between the connected iPod and macOS Music.app: adds missing iPod tracks to Music.app, removes offline tracks deleted from Music.app, adds Click Wheel +N play/skip deltas, Last Played timestamps, star ratings & 5-star Favorites, and mirrors On-The-Go / iPod playlists.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "volume_path": ["type": "string", "description": "Optional explicit iPod mount path (auto-detected if omitted)."]
                    ]
                ]
            ]
        ]
    }

    static func handleMCPRequest(_ request: [String: Any]) async -> [String: Any]? {
        let method = request["method"] as? String ?? ""
        let hasID = request.keys.contains("id")
        let reqID: Any = request["id"] ?? NSNull()

        if !hasID {
            return nil
        }

        let params = request["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let clientVersion = params["protocolVersion"] as? String ?? "2024-11-05"
            return [
                "jsonrpc": "2.0",
                "id": reqID,
                "result": [
                    "protocolVersion": clientVersion,
                    "capabilities": ["tools": [String: Any]()],
                    "serverInfo": ["name": "groovedock", "version": "1.1.0"]
                ]
            ]

        case "ping":
            return ["jsonrpc": "2.0", "id": reqID, "result": [String: Any]()]

        case "tools/list":
            return [
                "jsonrpc": "2.0",
                "id": reqID,
                "result": ["tools": mcpToolDefinitions()]
            ]

        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            do {
                let payload: [String: Any]
                switch name {
                case "ipod_status":
                    let vol = (args["volume_path"] as? String).map(URL.init(fileURLWithPath:))
                    payload = statusPayload(volumeURL: vol)

                case "ipod_library":
                    let vol = (args["volume_path"] as? String).map(URL.init(fileURLWithPath:))
                    let query = args["query"] as? String ?? ""
                    let limit = (args["limit"] as? NSNumber)?.intValue ?? 50
                    payload = try libraryPayload(volumeURL: vol, query: query, limit: limit)

                case "create_ipod_playlist":
                    guard let plName = args["name"] as? String, !plName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw agentError("Missing required parameter 'name'.")
                    }
                    let rawIDs = args["track_ids"] as? [Any] ?? []
                    let trackIDs: [UInt32] = rawIDs.compactMap { item in
                        if let num = item as? NSNumber { return num.uint32Value }
                        if let str = item as? String { return UInt32(str) }
                        return nil
                    }
                    let queries = args["queries"] as? [String] ?? []
                    let allMatches = (args["all_matches"] as? Bool) ?? false
                    let mode = args["mode"] as? String ?? "replace"
                    let vol = (args["volume_path"] as? String).map(URL.init(fileURLWithPath:))
                    payload = try createOrUpdatePlaylistPayload(
                        name: plName,
                        trackIDs: trackIDs,
                        queries: queries,
                        allMatchesPerQuery: allMatches,
                        mode: mode,
                        volumeURL: vol
                    )

                case "search_apple_music":
                    guard let query = args["query"] as? String, !query.isEmpty else {
                        throw agentError("Missing required parameter 'query'.")
                    }
                    let entity: CatalogEntity = (args["type"] as? String)?.lowercased() == "song" ? .song : .album
                    let limit = (args["limit"] as? NSNumber)?.intValue ?? 10
                    payload = try await searchPayload(query: query, entity: entity, limit: limit)

                case "download_music":
                    let items = args["items"] as? [String] ?? []
                    let entity: CatalogEntity = (args["type"] as? String)?.lowercased() == "song" ? .song : .album
                    let push = (args["push_to_ipod"] as? Bool) ?? true
                    let playlist = args["playlist_name"] as? String
                    let overwrite = (args["overwrite"] as? Bool) ?? false
                    let syncMusic = (args["sync_music_app"] as? Bool) ?? true
                    payload = try await downloadAndSync(
                        inputs: items,
                        entity: entity,
                        pushToIPod: push,
                        playlistName: playlist,
                        overwrite: overwrite,
                        syncMusicApp: syncMusic
                    )

                case "enqueue_in_app", "add_to_queue":
                    let items = args["items"] as? [String] ?? []
                    let entity: CatalogEntity = (args["type"] as? String)?.lowercased() == "song" ? .song : .album
                    let playlist = args["playlist_name"] as? String
                    let autostart = (args["autostart"] as? Bool) ?? false
                    payload = try await queueItemsToDisk(
                        inputs: items,
                        entity: entity,
                        playlistName: playlist,
                        autostartInApp: autostart
                    )

                case "sync_music_library":
                    let vol = (args["volume_path"] as? String).map(URL.init(fileURLWithPath:))
                    payload = try syncMusicLibraryPayload(volumeURL: vol)

                default:
                    return [
                        "jsonrpc": "2.0",
                        "id": reqID,
                        "error": ["code": -32601, "message": "Unknown tool: \(name)"]
                    ]
                }

                let text = encodeJSON(payload, pretty: true)
                return [
                    "jsonrpc": "2.0",
                    "id": reqID,
                    "result": [
                        "content": [["type": "text", "text": text]],
                        "isError": false
                    ]
                ]
            } catch {
                return [
                    "jsonrpc": "2.0",
                    "id": reqID,
                    "result": [
                        "content": [["type": "text", "text": "Error: \(error.localizedDescription)"]],
                        "isError": true
                    ]
                ]
            }

        default:
            return [
                "jsonrpc": "2.0",
                "id": reqID,
                "error": ["code": -32601, "message": "Method not found: \(method)"]
            ]
        }
    }

    static func runMCPServer() async {
        let stdin = FileHandle.standardInput
        var buffer = Data()
        var useContentLength = false

        while true {
            let chunk = stdin.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)

            while true {
                if let headerRange = buffer.range(of: Data("Content-Length:".utf8)), headerRange.lowerBound == buffer.startIndex {
                    useContentLength = true
                    guard let sep = buffer.range(of: Data("\r\n\r\n".utf8)) else { break }
                    let headerStr = String(decoding: buffer[..<sep.lowerBound], as: UTF8.self)
                    let length = headerStr
                        .components(separatedBy: "\r\n")
                        .first { $0.lowercased().hasPrefix("content-length:") }
                        .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
                    let bodyEnd = sep.upperBound + length
                    guard buffer.count >= bodyEnd else { break }
                    let msgData = Data(buffer[sep.upperBound ..< bodyEnd])
                    buffer.removeSubrange(..<bodyEnd)
                    await dispatchMCPMessage(msgData, contentLengthFramed: useContentLength)
                } else if let nl = buffer.firstIndex(of: 0x0A) {
                    let lineData = Data(buffer[..<nl])
                    buffer.removeSubrange(...nl)
                    let trimmed = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty { continue }
                    await dispatchMCPMessage(Data(trimmed.utf8), contentLengthFramed: false)
                } else {
                    break
                }
            }
        }
    }

    private static func dispatchMCPMessage(_ data: Data, contentLengthFramed: Bool) async {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let reply = await handleMCPRequest(json) else { return }
        let encoded = encodeJSON(reply, pretty: false)
        let out: Data
        if contentLengthFramed {
            let body = Data(encoded.utf8)
            out = Data("Content-Length: \(body.count)\r\n\r\n".utf8) + body
        } else {
            out = Data((encoded + "\n").utf8)
        }
        FileHandle.standardOutput.write(out)
    }

    // MARK: - CLI Arg Helpers

    private static func consumeFlag(_ flag: String, in args: inout [String]) -> Bool {
        if let idx = args.firstIndex(of: flag) {
            args.remove(at: idx)
            return true
        }
        return false
    }

    private static func flagValue(_ flag: String, in args: inout [String]) -> String? {
        guard let idx = args.firstIndex(of: flag) else { return nil }
        args.remove(at: idx)
        guard idx < args.count else { return nil }
        return args.remove(at: idx)
    }

    private static func positional(in args: [String]) -> [String] {
        args.filter { !$0.hasPrefix("--") }
    }

    private static func encodeJSON(_ dict: [String: Any], pretty: Bool) -> String {
        let opts: JSONSerialization.WritingOptions = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: opts) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func printJSON(_ dict: [String: Any]) {
        FileHandle.standardOutput.write(Data((encodeJSON(dict, pretty: true) + "\n").utf8))
    }

    private static func printUsage() {
        let text = """
        GrooveDock Agent & CLI Connector

        Usage:
          groovedock status [--volume <path>]
          groovedock library [<query>] [--limit <n>] [--volume <path>]
          groovedock playlist <name> [queries...] [--ids 101,102] [--all-matches] [--append|--replace|--delete] [--volume <path>]
          groovedock search <query> [--type album|song] [--limit <n>]
          groovedock download <url-or-query>... [--type album|song] [--preset ipod|alac|aac] [--playlist <name>] [--no-push] [--no-soundcheck] [--overwrite]
          groovedock queue [<url-or-query>...] [--type album|song] [--playlist <name>] [--autostart] [--list] [--clear]
          groovedock sync-music [--volume <path>]
          groovedock mcp
        """
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }

    private static func agentError(_ text: String) -> NSError {
        NSError(domain: "GrooveDock", code: 4, userInfo: [NSLocalizedDescriptionKey: text])
    }
}
