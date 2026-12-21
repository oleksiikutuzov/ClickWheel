import Foundation

struct GamdlProgress: Equatable, Sendable {
    var authenticated = false
    var progress: Double?
    var status = ""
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

    static func discover() -> URL? { Conversion.discover("gamdl") }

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
                throw NSError(domain: "GrooveDock", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid Apple Music URL: \(item)"])
            }
            if !urls.contains(url) { urls.append(url) }
        }
        return urls
    }

    static func label(for url: URL) -> String {
        let parts = url.pathComponents.filter { $0 != "/" }
        if parts.count >= 4 { return "\(parts[2]) (\(parts[1]))" }
        return url.absoluteString
    }

    static func arguments(url: URL, outputDir: URL, preset: Preset, overwrite: Bool = false) -> [String] {
        let codecs = preset == .aac ? "aac,aac-web" : "alac-lossless,alac,aac"
        return [
            "rip",
            "--output-dir", outputDir.path,
            "--song-codec-priority", codecs,
            "--artist-auto-select", "main-albums",
            overwrite ? "--overwrite" : "--no-overwrite", "--no-tracebacks",
            "--no-database", "--no-lyrics-file", "--no-save-cover", "--no-save-playlist",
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
        let scriptURL = directory.appendingPathComponent("groovedock-gamdl-auth.command")
        let body = "#!/bin/zsh\n\(quoted) auth\(flag)\nread -k 1 \"?Press any key to close...\"\n"
        try Data(body.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        return scriptURL
    }
}
