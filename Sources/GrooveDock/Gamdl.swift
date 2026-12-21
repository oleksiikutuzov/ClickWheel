import Foundation

enum Gamdl {
    private static let urlPattern = try! NSRegularExpression(
        pattern: #"^https://(?:classical\.)?music\.apple\.com/(?:[a-z]{2}/(?:artist|album|playlist|song|music-video|post|uploaded-video)(?:/[^\s/?#]+)?/(?:[0-9]+|pl\.[0-9a-z]{32}|pl\.u-[a-zA-Z0-9]+)|(?:[a-z]{2}/)?library/(?:playlist|albums|songs|music-videos)/[pli]\.[a-zA-Z0-9]+)/?(?:\?[^#]*)?$"#
    )
    private static let audioExtensions: Set<String> = ["m4a", "mp4", "aac", "flac", "mp3", "wav", "alac"]

    static func discover() -> URL? { Conversion.discover("gamdl") }

    static func environment() -> [String: String] {
        ["TERM": "xterm-256color", "COLUMNS": "4096", "NO_COLOR": "1", "PYTHONUNBUFFERED": "1"]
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

    static func arguments(url: URL, outputDir: URL, preset: Preset) -> [String] {
        let codecs = preset == .aac ? "aac,aac-web" : "alac-lossless,alac,aac"
        return [
            "rip",
            "--output-dir", outputDir.path,
            "--song-codec-priority", codecs,
            "--artist-auto-select", "main-albums",
            "--no-overwrite", "--no-progress", "--no-tracebacks",
            "--no-database", "--no-lyrics-file", "--no-save-cover", "--no-save-playlist",
            "--", url.absoluteString
        ]
    }

    static func downloadedFiles(in directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var files = [URL]()
        for case let file as URL in enumerator where audioExtensions.contains(file.pathExtension.lowercased()) {
            files.append(file)
        }
        return files.sorted { $0.path < $1.path }
    }

    static func errorMessage(stdout: String, stderr: String) -> String {
        let combined = stdout + "\n" + stderr
        if combined.localizedCaseInsensitiveContains("requires an interactive terminal") {
            return "Apple Account sign-in is required. Click 'Gamdl Sign In…' to authenticate in Terminal, then retry."
        }
        let lines = (stderr + "\n" + stdout)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.lowercased().hasPrefix("gamdl ") }
        return lines.suffix(3).joined(separator: "\n").isEmpty ? "Gamdl exited unsuccessfully." : lines.suffix(3).joined(separator: "\n")
    }

    static func authScript(executable: URL, directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let quoted = "'" + executable.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let scriptURL = directory.appendingPathComponent("groovedock-gamdl-auth.command")
        let body = "#!/bin/zsh\n\(quoted) auth\nread -k 1 \"?Press any key to close...\"\n"
        try Data(body.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        return scriptURL
    }
}
