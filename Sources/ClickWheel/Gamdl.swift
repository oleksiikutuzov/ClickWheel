import Foundation

struct GamdlProgress: Equatable, Sendable {
    var authenticated = false
    var progress: Double?
    var status = ""
}

enum CatalogEntity: String, CaseIterable, Identifiable, Sendable {
    case album = "Albums"
    case song = "Songs"
    var id: String { rawValue }
    var apiEntity: String {
        switch self {
        case .album: return "album"
        case .song: return "song"
        }
    }
}

struct CatalogItem: Identifiable, Equatable, Sendable {
    var id: String
    var kind: CatalogEntity
    var title: String
    var artist: String
    var album: String
    var genre: String
    var year: String
    var trackCount: Int
    var durationMs: Int
    var appleMusicURL: URL
    var artworkURL: URL?
    var previewURL: URL?

    var durationFormatted: String {
        guard durationMs > 0 else { return "" }
        let sec = durationMs / 1000
        return String(format: "%d:%02d", sec / 60, sec % 60)
    }
}

struct ParsedM3UPlaylist: Equatable, Sendable {
    var name: String
    var trackURLs: [URL]
}

final class GamdlProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""
    private var discovered = 0
    private var activeTracks = [String: Double]()
    private var completedTracks = Set<String>()
    private(set) var state = GamdlProgress()

    func ingest(_ chunk: String) -> GamdlProgress {
        lock.lock()
        defer { lock.unlock() }
        buffer += Gamdl.stripANSI(chunk)
        while let brk = buffer.firstIndex(where: { $0 == "\n" || $0 == "\r" }) {
            let line = String(buffer[..<brk])
            buffer.removeSubrange(...brk)
            parse(line)
        }
        return state
    }

    private func parse(_ raw: String) {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }

        if line == "✓ Authenticated" {
            state.authenticated = true
            state.status = "Authenticated · Discovering tracks…"
            return
        }

        if line.hasPrefix("✓ ") || line.hasPrefix("↷ ") {
            let body = String(line.dropFirst(2))
            for marker in [": downloaded", ": overwritten", ": media saved", ": skipped"] {
                if let range = body.range(of: marker) {
                    let title = String(body[..<range.lowerBound])
                    completedTracks.insert(title)
                    activeTracks.removeValue(forKey: title)
                    updateProgress()
                    state.status = discovered > 1 ? "Downloaded \(completedTracks.count) of \(discovered) · \(title)" : "Downloaded \(title)"
                    return
                }
            }
        }

        while let first = line.unicodeScalars.first, (0x2800...0x28FF).contains(first.value) {
            line.unicodeScalars.removeFirst()
        }
        line = line.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }

        var percent: Int?
        if let pctMatch = line.range(of: #"([0-9]{1,3})%\s*$"#, options: .regularExpression) {
            let digits = line[pctMatch].trimmingCharacters(in: .whitespaces).dropLast()
            percent = Int(digits)
            line.removeSubrange(pctMatch)
        }
        line = line.replacingOccurrences(of: #"[━╺╸]+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }

        if line.lowercased().hasPrefix("authenticating") {
            state.status = "Authenticating…"
            return
        }
        if line == "Discovering tracks" {
            state.status = "Discovering tracks…"
            return
        }
        if line.hasPrefix("Discovered ") {
            let parts = line.split(separator: " ")
            if parts.count >= 2, let count = Int(parts[1]) { discovered = max(discovered, count) }
            state.status = line
            return
        }
        if let sep = line.range(of: " · ") {
            let title = String(line[..<sep.lowerBound])
            let stage = String(line[sep.upperBound...])
            if let percent, !completedTracks.contains(title) {
                activeTracks[title] = Double(min(100, max(0, percent))) / 100.0
                updateProgress()
            }
            let prefix = discovered > 1 ? "\(completedTracks.count)/\(discovered) · " : ""
            let suffix = percent.map { " (\($0)%)" } ?? ""
            state.status = "\(prefix)\(title) · \(stage)\(suffix)"
        }
    }

    private func updateProgress() {
        guard !completedTracks.isEmpty || !activeTracks.isEmpty else { return }
        let total = Double(max(discovered, completedTracks.count + activeTracks.count, 1))
        let done = Double(completedTracks.count) + activeTracks.values.reduce(0, +)
        state.progress = min(0.99, max(0.01, done / total))
    }
}

enum Gamdl {
    private static let urlPattern = try! NSRegularExpression(
        pattern: #"^https://(?:classical\.)?music\.apple\.com/(?:[a-z]{2}/(?:artist|album|playlist|song|music-video|post|uploaded-video)(?:/[^\s/?#]+)?/(?:[0-9]+|pl\.[0-9a-z]{32}|pl\.u-[a-zA-Z0-9]+)|(?:[a-z]{2}/)?library/(?:playlist|albums|songs|music-videos)/[pli]\.[a-zA-Z0-9]+)/?(?:\?[^#]*)?$"#
    )
    private static let ansiPattern = try! NSRegularExpression(
        pattern: #"(?:\x1B\[[0-9;?]*[A-Za-z]|\x1B\][^\x07\x1B]*(?:\x07|\x1B\\))"#
    )
    private static let audioExtensions: Set<String> = ["m4a", "mp4", "aac", "flac", "mp3", "wav", "alac"]
    private static let playlistExtensions: Set<String> = ["m3u", "m3u8"]

    static let virtualEnvironmentKey = "gamdlVirtualEnvironment"

    static func executable(in virtualEnvironment: URL) -> URL? {
        let candidate = virtualEnvironment.appendingPathComponent("bin/gamdl", isDirectory: false)
        var isDirectory = ObjCBool(false)
        let fm = FileManager.default
        guard fm.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
              !isDirectory.boolValue, fm.isExecutableFile(atPath: candidate.path) else { return nil }
        return candidate
    }

    static func discover() -> URL? {
        let configuredPath = ProcessInfo.processInfo.environment["CLICKWHEEL_GAMDL_VENV"]
            ?? UserDefaults(suiteName: "local.clickwheel.app")?.string(forKey: virtualEnvironmentKey)
        if let configuredPath, !configuredPath.isEmpty {
            let path = (configuredPath as NSString).expandingTildeInPath
            if let candidate = executable(in: URL(fileURLWithPath: path, isDirectory: true)) {
                return candidate
            }
        }
        return Conversion.discover("gamdl")
    }

    static func environment() -> [String: String] {
        ["TERM": "xterm-256color", "COLUMNS": "240", "FORCE_COLOR": "1", "PYTHONUNBUFFERED": "1"]
    }

    static func stripANSI(_ text: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return ansiPattern.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    static func parseURLs(_ text: String) throws -> [URL] {
        var urls = [URL]()
        for raw in text.components(separatedBy: .whitespacesAndNewlines) {
            var item = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.isEmpty { continue }
            if item.lowercased().hasPrefix("http://music.apple.com") || item.lowercased().hasPrefix("http://classical.music.apple.com") {
                item = "https://" + item.dropFirst("http://".count)
            }
            if let hash = item.firstIndex(of: "#") { item = String(item[..<hash]) }
            let range = NSRange(item.startIndex..<item.endIndex, in: item)
            guard urlPattern.firstMatch(in: item, range: range) != nil, let url = URL(string: item) else {
                throw NSError(domain: "ClickWheel", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid Apple Music URL: \(item)"])
            }
            if !urls.contains(url) { urls.append(url) }
        }
        return urls
    }

    static func isPlaylistURL(_ url: URL) -> Bool {
        let parts = url.pathComponents.map { $0.lowercased() }
        return parts.contains("playlist")
    }

    static func canonicalCatalogKey(for url: URL) -> String? {
        guard let host = url.host?.lowercased(), host.hasSuffix("music.apple.com") else { return nil }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let trackParam = comps.queryItems?.first(where: { $0.name == "i" })?.value,
           !trackParam.isEmpty,
           trackParam.allSatisfy(\.isNumber) {
            return "song-\(trackParam)"
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        let lowered = parts.map { $0.lowercased() }
        guard let trailingID = parts.last, !trailingID.isEmpty, trailingID.allSatisfy(\.isNumber) else {
            return nil
        }
        if lowered.contains("song") {
            return "song-\(trailingID)"
        }
        if lowered.contains("album") {
            return "album-\(trailingID)"
        }
        return nil
    }

    static func label(for url: URL) -> String {
        let parts = url.pathComponents.filter { $0 != "/" }
        if parts.count >= 4 { return "\(parts[2]) (\(parts[1]))" }
        if parts.count == 3 { return "\(parts[2]) (\(parts[1]))" }
        return url.absoluteString
    }

    static func arguments(url: URL, outputDir: URL, preset: Preset, overwrite: Bool = false, savePlaylist: Bool? = nil) -> [String] {
        let codecs = preset == .aac ? "aac,aac-web" : "alac-lossless,alac,aac"
        let wantPlaylist = savePlaylist ?? isPlaylistURL(url)
        return [
            "rip",
            "--output-dir", outputDir.path,
            "--song-codec-priority", codecs,
            "--artist-auto-select", "main-albums",
            overwrite ? "--overwrite" : "--no-overwrite", "--no-tracebacks",
            "--no-database", "--no-lyrics-file", "--no-save-cover",
            wantPlaylist ? "--save-playlist" : "--no-save-playlist",
            "--", url.absoluteString
        ]
    }

    static func downloadedFiles(in directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: []) else { return [] }
        var files = [URL]()
        for case let file as URL in enumerator {
            let name = file.lastPathComponent
            if name.hasPrefix(".") {
                enumerator.skipDescendants()
                continue
            }
            if audioExtensions.contains(file.pathExtension.lowercased()) {
                files.append(file)
            }
        }
        return files.sorted { $0.path < $1.path }
    }

    // MARK: - M3U / M3U8 Playlist Parsing

    static func parseM3UFile(at m3uURL: URL) -> ParsedM3UPlaylist? {
        guard let content = (try? String(contentsOf: m3uURL, encoding: .utf8))
                ?? (try? String(contentsOf: m3uURL, encoding: .isoLatin1)) else { return nil }
        let baseDir = m3uURL.deletingLastPathComponent()
        var playlistTitle = m3uURL.deletingPathExtension().lastPathComponent
        var resolved = [URL]()

        for raw in content.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.uppercased().hasPrefix("#PLAYLIST:") {
                let candidate = line.dropFirst("#PLAYLIST:".count).trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty { playlistTitle = candidate }
                continue
            }
            if line.hasPrefix("#") { continue }

            let candidateURL: URL
            if line.lowercased().hasPrefix("file://"), let fURL = URL(string: line) {
                candidateURL = fURL.standardizedFileURL
            } else if line.hasPrefix("/") {
                candidateURL = URL(fileURLWithPath: line).standardizedFileURL
            } else {
                let decoded = line.removingPercentEncoding ?? line
                let direct = URL(fileURLWithPath: line, relativeTo: baseDir).standardizedFileURL
                if FileManager.default.fileExists(atPath: direct.path) {
                    candidateURL = direct
                } else {
                    candidateURL = URL(fileURLWithPath: decoded, relativeTo: baseDir).standardizedFileURL
                }
            }
            if audioExtensions.contains(candidateURL.pathExtension.lowercased()) {
                resolved.append(candidateURL)
            }
        }
        guard !resolved.isEmpty else { return nil }
        return ParsedM3UPlaylist(name: playlistTitle, trackURLs: resolved)
    }

    static func discoveredPlaylists(in directory: URL) -> [ParsedM3UPlaylist] {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: []) else { return [] }
        var m3uFiles = [URL]()
        for case let file as URL in enumerator {
            if file.lastPathComponent.hasPrefix(".") {
                enumerator.skipDescendants()
                continue
            }
            if playlistExtensions.contains(file.pathExtension.lowercased()) {
                m3uFiles.append(file)
            }
        }
        return m3uFiles
            .sorted { $0.path < $1.path }
            .compactMap { parseM3UFile(at: $0) }
    }

    // MARK: - Apple Music / iTunes Catalog Search

    static func storefront(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let configURL = homeDirectory.appendingPathComponent(".gamdl/config.yml")
        if let text = try? String(contentsOf: configURL, encoding: .utf8) {
            for raw in text.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("storefront:") {
                    let val = String(line.dropFirst("storefront:".count))
                        .trimmingCharacters(in: .whitespaces)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                        .lowercased()
                    if val.count == 2, val.allSatisfy({ $0.isLetter }) { return val }
                }
            }
        }
        let localeRegion: String?
        if #available(macOS 13, *) {
            localeRegion = Locale.current.region?.identifier
        } else {
            localeRegion = Locale.current.regionCode
        }
        if let region = localeRegion?.lowercased(),
           region.count == 2, region.allSatisfy({ $0.isLetter }) {
            return region
        }
        return "us"
    }

    static func parseCatalogJSON(_ data: Data, fallbackCountry: String = "us") throws -> [CatalogItem] {
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let results = root["results"] as? [[String: Any]] ?? []
        let cc = fallbackCountry.lowercased()
        var items = [CatalogItem]()

        for entry in results {
            let wrapper = (entry["wrapperType"] as? String ?? "").lowercased()
            let artist = (entry["artistName"] as? String ?? "Unknown Artist").trimmingCharacters(in: .whitespacesAndNewlines)
            let genre = entry["primaryGenreName"] as? String ?? ""
            let year = String((entry["releaseDate"] as? String ?? "").prefix(4))
            let artRaw = (entry["artworkUrl100"] as? String ?? entry["artworkUrl60"] as? String)?
                .replacingOccurrences(of: "100x100bb", with: "300x300bb")
                .replacingOccurrences(of: "60x60bb", with: "300x300bb")
            let artURL = artRaw.flatMap(URL.init(string:))
            let previewURL = (entry["previewUrl"] as? String).flatMap(URL.init(string:))

            if wrapper == "track", let trackID = (entry["trackId"] as? NSNumber)?.int64Value {
                let title = (entry["trackName"] as? String ?? "Track \(trackID)").trimmingCharacters(in: .whitespacesAndNewlines)
                let album = (entry["collectionName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let dur = (entry["trackTimeMillis"] as? NSNumber)?.intValue ?? 0
                let count = (entry["trackCount"] as? NSNumber)?.intValue ?? 1
                let storeCC = extractStorefront(from: entry["trackViewUrl"] as? String) ?? cc
                guard let url = URL(string: "https://music.apple.com/\(storeCC)/song/\(trackID)") else { continue }
                items.append(CatalogItem(
                    id: "song-\(trackID)",
                    kind: .song,
                    title: title,
                    artist: artist,
                    album: album,
                    genre: genre,
                    year: year,
                    trackCount: count,
                    durationMs: dur,
                    appleMusicURL: url,
                    artworkURL: artURL,
                    previewURL: previewURL
                ))
            } else if wrapper == "collection", let collectionID = (entry["collectionId"] as? NSNumber)?.int64Value {
                let title = (entry["collectionName"] as? String ?? "Album \(collectionID)").trimmingCharacters(in: .whitespacesAndNewlines)
                let count = (entry["trackCount"] as? NSNumber)?.intValue ?? 0
                let storeCC = extractStorefront(from: entry["collectionViewUrl"] as? String) ?? cc
                let cleanURL: URL?
                if let rawView = entry["collectionViewUrl"] as? String,
                   var comps = URLComponents(string: rawView) {
                    comps.query = nil
                    comps.fragment = nil
                    comps.scheme = "https"
                    if let candidate = comps.url, (try? parseURLs(candidate.absoluteString).first) != nil {
                        cleanURL = candidate
                    } else {
                        cleanURL = URL(string: "https://music.apple.com/\(storeCC)/album/\(collectionID)")
                    }
                } else {
                    cleanURL = URL(string: "https://music.apple.com/\(storeCC)/album/\(collectionID)")
                }
                guard let url = cleanURL else { continue }
                items.append(CatalogItem(
                    id: "album-\(collectionID)",
                    kind: .album,
                    title: title,
                    artist: artist,
                    album: title,
                    genre: genre,
                    year: year,
                    trackCount: count,
                    durationMs: 0,
                    appleMusicURL: url,
                    artworkURL: artURL,
                    previewURL: nil
                ))
            }
        }
        return items
    }

    private static func extractStorefront(from urlString: String?) -> String? {
        guard let urlString, let url = URL(string: urlString) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        if let first = parts.first?.lowercased(), first.count == 2, first.allSatisfy({ $0.isLetter }) {
            return first
        }
        return nil
    }

    private static let catalogSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    static func searchCatalog(term: String, entity: CatalogEntity, country: String? = nil, limit: Int = 24) async throws -> [CatalogItem] {
        let q = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let cc = (country ?? storefront()).lowercased()
        if let items = try? await fetchCatalog(query: q, entity: entity, country: cc, limit: limit) {
            if !items.isEmpty || cc == "us" {
                return items
            }
        }
        return try await fetchCatalog(query: q, entity: entity, country: "us", limit: limit)
    }

    private static func fetchCatalog(query: String, entity: CatalogEntity, country: String, limit: Int) async throws -> [CatalogItem] {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: entity.apiEntity),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: "\(max(1, min(50, limit)))")
        ]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        let (data, resp) = try await catalogSession.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "ClickWheel", code: 2, userInfo: [NSLocalizedDescriptionKey: "Apple Music catalog search returned HTTP \(http.statusCode)."])
        }
        return try parseCatalogJSON(data, fallbackCountry: country)
    }

    // MARK: - Authentication

    static func isAuthenticated(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        var authFile = homeDirectory.appendingPathComponent(".gamdl/apple-auth.json")
        let configURL = homeDirectory.appendingPathComponent(".gamdl/config.yml")
        if let configText = try? String(contentsOf: configURL, encoding: .utf8) {
            for rawLine in configText.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("apple_auth_path:") {
                    let val = String(line.dropFirst("apple_auth_path:".count))
                        .trimmingCharacters(in: .whitespaces)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    if !val.isEmpty && val != "null" && val != "~" {
                        let expanded = (val as NSString).expandingTildeInPath
                        authFile = URL(fileURLWithPath: expanded)
                    }
                }
            }
        }
        if let data = try? Data(contentsOf: authFile), !data.isEmpty {
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let files = json["files"] as? [String: Any] {
                return ["account-session.plist", "store-account-session.plist"].contains {
                    (files[$0] as? String)?.isEmpty == false
                }
            }
            return true
        }
        let legacyDir = authFile.deletingPathExtension()
        return ["account-session.plist", "store-account-session.plist"].contains {
            FileManager.default.fileExists(atPath: legacyDir.appendingPathComponent($0).path)
        }
    }

    static func errorMessage(stdout: String, stderr: String) -> String {
        let clean = stripANSI(stderr + "\n" + stdout)
        if clean.localizedCaseInsensitiveContains("requires an interactive terminal") {
            return "Apple Account sign-in is required. Click 'Gamdl Sign In…' to authenticate in Terminal, then retry."
        }
        let lines = clean
            .components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                guard !line.isEmpty, !line.lowercased().hasPrefix("gamdl "), !line.contains("━━━") else { return false }
                if let first = line.unicodeScalars.first, (0x2800...0x28FF).contains(first.value) { return false }
                return true
            }
        return lines.suffix(3).joined(separator: "\n").isEmpty ? "Gamdl exited unsuccessfully." : lines.suffix(3).joined(separator: "\n")
    }

    static func authScript(executable: URL, signInAgain: Bool = false, directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let quoted = "'" + executable.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let flag = signInAgain ? " --sign-in-again" : ""
        let scriptURL = directory.appendingPathComponent("clickwheel-gamdl-auth.command")
        let body = "#!/bin/zsh\n\(quoted) auth\(flag)\nread -k 1 \"?Press any key to close...\"\n"
        try Data(body.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        return scriptURL
    }
}
