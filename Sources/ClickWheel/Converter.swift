import Foundation

enum Preset: String, CaseIterable, Identifiable {
    case ipod = "iPod · ALAC 16-bit / 44.1 kHz", alac = "ALAC · Original resolution", aac = "AAC · 256 kbps"
    var id: String { rawValue }
    var arguments: [String] {
        switch self {
        case .ipod: return ["-c:a", "alac", "-sample_fmt", "s16p", "-ar", "44100", "-ac", "2"]
        case .alac: return ["-c:a", "alac"]
        case .aac: return ["-c:a", "aac", "-b:a", "256k"]
        }
    }
}

enum SoundCheck {
    static let targetLUFS: Double = -16.0

    static func fromGainDB(_ gainDB: Double) -> UInt32 {
        let clamped = min(24.0, max(-24.0, gainDB))
        let raw = round(1000.0 * pow(10.0, -clamped / 10.0))
        return UInt32(clamping: max(1, Int(raw)))
    }

    static func fromLUFS(_ integratedLUFS: Double, target: Double = targetLUFS) -> UInt32 {
        guard integratedLUFS.isFinite, integratedLUFS > -70.0 else { return 0 }
        return fromGainDB(target - integratedLUFS)
    }

    static func toGainDB(_ soundCheck: UInt32) -> Double? {
        guard soundCheck > 0 else { return nil }
        return -10.0 * log10(Double(soundCheck) / 1000.0)
    }

    static func formattedDB(_ soundCheck: UInt32) -> String? {
        guard let db = toGainDB(soundCheck) else { return nil }
        let normalized = abs(db) < 0.05 ? 0.0 : db
        return String(format: "%+.1f dB", normalized)
    }

    static func parseITunNORM(_ raw: String) -> UInt32? {
        let tokens = raw.split(whereSeparator: { $0.isWhitespace })
        guard let first = tokens.first, first.count == 8, let val = UInt32(first, radix: 16), val > 0 else {
            return nil
        }
        return val
    }

    static func parseReplayGain(_ raw: String) -> UInt32? {
        let cleaned = raw
            .replacingOccurrences(of: "dB", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let gain = Double(cleaned), gain.isFinite else { return nil }
        return fromGainDB(gain)
    }

    static func parseIntegratedLUFS(_ output: String) -> Double? {
        let summarySlice: Substring
        if let range = output.range(of: "Integrated loudness:", options: .backwards) {
            summarySlice = output[range.upperBound...]
        } else {
            summarySlice = output[...]
        }
        for rawLine in summarySlice.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("I:"), line.hasSuffix("LUFS") else { continue }
            let numStr = line
                .dropFirst(2)
                .dropLast(4)
                .trimmingCharacters(in: .whitespaces)
            if let lufs = Double(numStr), lufs.isFinite, lufs > -69.5 {
                return lufs
            }
        }
        return nil
    }
}

struct CommandResult { let status: Int32; let stdout: String; let stderr: String }

final class CommandRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    func cancel() {
        lock.lock(); cancelled = true; let p = process; lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }
    func run(_ executable: URL, _ arguments: [String], environment: [String: String]? = nil, progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> CommandResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process(), out = Pipe(), err = Pipe()
                p.executableURL = executable; p.arguments = arguments
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = Conversion.searchPaths().joined(separator: ":")
                if let environment { for (k, v) in environment { env[k] = v } }
                p.environment = env
                p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = err
                self.lock.lock()
                if self.cancelled { self.lock.unlock(); continuation.resume(throwing: CancellationError()); return }
                self.process = p
                do { try p.run(); self.lock.unlock() }
                catch { self.process = nil; self.lock.unlock(); continuation.resume(throwing: error); return }
                let group = DispatchGroup()
                let output = DataBox(), errors = DataBox()
                group.enter()
                DispatchQueue.global().async {
                    while true {
                        let data = out.fileHandleForReading.availableData
                        if data.isEmpty { break }
                        output.data.append(data); progress(String(decoding: data, as: UTF8.self))
                    }
                    group.leave()
                }
                group.enter()
                DispatchQueue.global().async {
                    while true {
                        let data = err.fileHandleForReading.availableData
                        if data.isEmpty { break }; errors.data.append(data)
                    }
                    group.leave()
                }
                p.waitUntilExit(); group.wait()
                self.lock.lock(); self.process = nil; self.lock.unlock()
                continuation.resume(returning: CommandResult(status: p.terminationStatus, stdout: String(decoding: output.data, as: UTF8.self), stderr: String(decoding: errors.data, as: UTF8.self)))
            }
        }
    }
}

private final class DataBox: @unchecked Sendable { var data = Data() }

struct MediaInfo: Equatable, Sendable {
    var duration: Double
    var tags: [String: String]
    var artwork: Bool
    var sampleRate = 44100
    var bitrateKbps = 256
    var bitsPerSample = 16
    var channels = 2
    var codec = "alac"
    var soundCheck: UInt32 = 0

    var hasLyrics: Bool {
        if let lyr = tags["lyrics"] ?? tags["©lyr"] ?? tags["unsyncedlyrics"] {
            return !lyr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return false
    }

    var isIPodCompatible: Bool {
        switch codec {
        case "alac": return sampleRate <= 44100 && bitsPerSample <= 16 && channels <= 2
        case "aac": return sampleRate <= 48000 && channels <= 2
        case "mp3", "pcm_s16le", "pcm_s16be": return sampleRate <= 48000 && channels <= 2
        default: return false
        }
    }

    static func parse(_ text: String) throws -> MediaInfo {
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
        let format = object["format"] as? [String: Any] ?? [:]
        let streams = object["streams"] as? [[String: Any]] ?? []
        guard let audio = streams.first(where: { $0["codec_type"] as? String == "audio" }) else {
            throw NSError(domain: "ClickWheel", code: 1, userInfo: [NSLocalizedDescriptionKey: "This file has no readable audio stream."])
        }
        var tags = [String: String]()
        for stream in streams where stream["codec_type"] as? String == "audio" {
            for (key, value) in stream["tags"] as? [String: String] ?? [:] { tags[key.lowercased()] = value }
        }
        for (key, value) in format["tags"] as? [String: String] ?? [:] { tags[key.lowercased()] = value }
        let srate = Int(audio["sample_rate"] as? String ?? "44100") ?? 44100
        let bps = Int(format["bit_rate"] as? String ?? audio["bit_rate"] as? String ?? "256000") ?? 256000
        let bits = Int(audio["bits_per_raw_sample"] as? String ?? "") ?? (audio["bits_per_sample"] as? Int) ?? 16
        let ch = audio["channels"] as? Int ?? 2
        let codec = (audio["codec_name"] as? String ?? "alac").lowercased()
        let detectedSC = tags["itunnorm"].flatMap(SoundCheck.parseITunNORM)
            ?? tags["replaygain_track_gain"].flatMap(SoundCheck.parseReplayGain)
            ?? 0
        return MediaInfo(
            duration: Double(format["duration"] as? String ?? "0") ?? 0,
            tags: tags,
            artwork: streams.contains { ($0["disposition"] as? [String: Int])?["attached_pic"] == 1 },
            sampleRate: srate,
            bitrateKbps: max(1, bps / 1000),
            bitsPerSample: bits,
            channels: ch,
            codec: codec,
            soundCheck: detectedSC
        )
    }
}

enum Conversion {
    static func searchPaths() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", home + "/Library/Application Support/pipx/venvs/gamdl/bin"] + (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":").filter { !$0.isEmpty }
    }
    static func discover(_ name: String) -> URL? {
        searchPaths().map { URL(fileURLWithPath: $0).appendingPathComponent(name) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
    static func component(_ string: String) -> String {
        let cleaned = string.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "Unknown" : String(cleaned.prefix(120))
    }
    static func destination(root: URL, source: URL, info: MediaInfo) -> URL {
        let artist = component(info.tags["album_artist"] ?? info.tags["artist"] ?? "Unknown Artist")
        let album = component(info.tags["album"] ?? "Unknown Album")
        let track = Int((info.tags["track"] ?? "").components(separatedBy: "/")[0])
        let disc = Int((info.tags["disc"] ?? "").components(separatedBy: "/")[0])
        let prefix = (disc.map { String(format: "%02d-", $0) } ?? "") + (track.map { String(format: "%02d ", $0) } ?? "")
        return root.appendingPathComponent(artist).appendingPathComponent(album).appendingPathComponent(prefix + component(info.tags["title"] ?? source.deletingPathExtension().lastPathComponent) + ".m4a")
    }
    static func arguments(source: URL, output: URL, preset: Preset, info: MediaInfo, overwrite: Bool = false) -> [String] {
        var args = ["-nostdin", "-hide_banner", "-loglevel", "error", overwrite ? "-y" : "-n", "-i", source.path, "-map", "0:a:0", "-map_metadata", "0"]
        args += preset.arguments
        if info.artwork { args += ["-map", "0:v?", "-c:v", "copy", "-disposition:v", "attached_pic"] }
        for key in ["title", "artist", "album", "album_artist", "track", "disc", "date", "genre", "composer", "lyrics"] {
            if let value = info.tags[key] { args += ["-metadata", "\(key)=\(value)"] }
        }
        return args + ["-progress", "pipe:1", "-nostats", output.path]
    }
    static func measureSoundCheck(ffmpeg: URL, file: URL, runner: CommandRunner = CommandRunner()) async -> UInt32? {
        guard let res = try? await runner.run(ffmpeg, ["-nostdin", "-hide_banner", "-nostats", "-i", file.path, "-af", "ebur128", "-f", "null", "-"]),
              res.status == 0,
              let lufs = SoundCheck.parseIntegratedLUFS(res.stderr) else {
            return nil
        }
        let sc = SoundCheck.fromLUFS(lufs)
        return sc > 0 ? sc : nil
    }
}
