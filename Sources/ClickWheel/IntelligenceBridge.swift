import Foundation
import AppIntents
#if canImport(FoundationModels)
import FoundationModels
#endif

enum OnDeviceIntelligenceState: Equatable, Sendable {
    case available
    case appleIntelligenceDisabled
    case modelNotReady
    case deviceNotEligible
    case unsupportedOS

    var isReady: Bool { self == .available }

    var statusText: String {
        switch self {
        case .available:
            return "Apple Intelligence Ready (On-Device)"
        case .appleIntelligenceDisabled:
            return "Enable Apple Intelligence in macOS System Settings → Apple Intelligence & Siri."
        case .modelNotReady:
            return "macOS is still preparing the on-device Apple Intelligence model."
        case .deviceNotEligible:
            return "On-device Apple Intelligence model is unavailable on this Mac or region."
        case .unsupportedOS:
            return "On-device Apple Intelligence requires macOS 26 or later."
        }
    }
}

struct ParsedRecommendationCandidate: Equatable, Sendable {
    var artist: String
    var title: String
    var reason: String
}

struct AIDiscoveryPick: Identifiable, Equatable, Sendable {
    var id: String { catalogItem.id }
    var catalogItem: CatalogItem
    var reason: String
}

enum IntelligenceBridge {
    static func availability() -> OnDeviceIntelligenceState {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(let reason):
                switch reason {
                case .appleIntelligenceNotEnabled:
                    return .appleIntelligenceDisabled
                case .modelNotReady:
                    return .modelNotReady
                case .deviceNotEligible:
                    return .deviceNotEligible
                @unknown default:
                    return .deviceNotEligible
                }
            @unknown default:
                return .deviceNotEligible
            }
        }
        #endif
        return .unsupportedOS
    }

    // MARK: - Deterministic Parsers (Unit-Tested Pure Helpers)

    static func parseRecommendationLines(_ rawOutput: String) -> [ParsedRecommendationCandidate] {
        var picks = [ParsedRecommendationCandidate]()
        for rawLine in rawOutput.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // Strip leading markdown bullets or numbering ("1. ", "- ", "* ")
            line = line.replacingOccurrences(of: #"^(?:[0-9]+[\.\)]\s*|[-*•]\s*)"#, with: "", options: .regularExpression)

            let pipeParts = line.split(separator: "|").map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "*\""))
            }
            if pipeParts.count >= 4, ["pick", "album", "song"].contains(pipeParts[0].lowercased()) {
                let artist = pipeParts[1]
                let title = pipeParts[2]
                let reason = pipeParts[3...].joined(separator: " — ")
                if !artist.isEmpty && !title.isEmpty {
                    picks.append(ParsedRecommendationCandidate(artist: artist, title: title, reason: reason))
                }
                continue
            }
            if pipeParts.count >= 3 {
                let artist = pipeParts[0]
                let title = pipeParts[1]
                let reason = pipeParts[2...].joined(separator: " — ")
                if !artist.isEmpty && !title.isEmpty && artist.lowercased() != "artist" {
                    picks.append(ParsedRecommendationCandidate(artist: artist, title: title, reason: reason))
                }
                continue
            }

            // Fallback: "Artist - Title: Reason" or "Artist — Title — Reason"
            for sep in [" — ", " - "] {
                if let firstSep = line.range(of: sep) {
                    let artist = String(line[..<firstSep.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: "*\" "))
                    let rest = String(line[firstSep.upperBound...])
                    if let reasonSep = rest.range(of: ": ") ?? rest.range(of: sep) {
                        let title = String(rest[..<reasonSep.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: "*\" "))
                        let reason = String(rest[reasonSep.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !artist.isEmpty && !title.isEmpty {
                            picks.append(ParsedRecommendationCandidate(artist: artist, title: title, reason: reason))
                            break
                        }
                    }
                }
            }
        }
        return picks
    }

    static func parseCuratedPlaylistOutput(_ rawOutput: String, fallbackName: String) -> (name: String, trackIDs: [UInt32]) {
        var name = fallbackName
        var ids = [UInt32]()

        for rawLine in rawOutput.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.uppercased().hasPrefix("PLAYLIST_NAME:") {
                let candidate = line.dropFirst("PLAYLIST_NAME:".count)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"*"))
                if !candidate.isEmpty { name = String(candidate.prefix(48)) }
            } else if line.uppercased().hasPrefix("TRACK_IDS:") {
                let tail = String(line.dropFirst("TRACK_IDS:".count))
                let matches = extractNumbers(from: tail)
                for m in matches where !ids.contains(m) { ids.append(m) }
            }
        }

        if ids.isEmpty {
            for rawLine in rawOutput.components(separatedBy: .newlines) where rawLine.contains("[") {
                if let open = rawLine.firstIndex(of: "["),
                   let close = rawLine[open...].firstIndex(of: "]") {
                    let inner = rawLine[rawLine.index(after: open)..<close]
                    if let val = UInt32(inner.trimmingCharacters(in: .whitespaces)), !ids.contains(val) {
                        ids.append(val)
                    }
                }
            }
        }
        return (name, ids)
    }

    private static func extractNumbers(from text: String) -> [UInt32] {
        text.components(separatedBy: CharacterSet.decimalDigits.inverted)
            .compactMap { $0.isEmpty ? nil : UInt32($0) }
    }

    // MARK: - On-Device Music Discovery + Live Apple Music Grounding

    static func suggestNewMusic(
        prompt: String,
        entity: CatalogEntity = .album,
        existingTracks: [IPodTrack],
        stats: IPodListeningStats,
        maxResults: Int = 5
    ) async throws -> [AIDiscoveryPick] {
        let state = availability()
        guard state == .available else {
            throw intelligenceError(state.statusText)
        }

        let topArtists = stats.topArtists.prefix(8).map(\.title).joined(separator: ", ")
        let topGenres = stats.topGenres.prefix(5).map(\.title).joined(separator: ", ")
        let favSongs = stats.topTracks.prefix(5).map { "\($0.title) by \($0.subtitle)" }.joined(separator: ", ")
        let ownedAlbums = Array(Set(existingTracks.map { "\($0.effectiveAlbumArtist) - \($0.album)" })).prefix(25).joined(separator: "; ")

        let kindWord = entity == .album ? "albums" : "songs"
        let instructions = """
        You are ClickWheel's knowledgeable music curator for a classic Click Wheel iPod listener.
        Recommend real, well-recorded \(kindWord) available on Apple Music that match the user's request and taste profile without repeating music they already own.
        Output ONLY 6 lines in this exact pipe-delimited format and nothing else:
        PICK | Artist Name | \(entity == .album ? "Album Title" : "Song Title") | Short vivid reason why it fits (max 16 words)
        """

        var contextLines = ["User request: \(prompt)"]
        if !topArtists.isEmpty { contextLines.append("Listener's top iPod artists: \(topArtists)") }
        if !topGenres.isEmpty { contextLines.append("Listener's top genres: \(topGenres)") }
        if !favSongs.isEmpty { contextLines.append("Most played / rated tracks: \(favSongs)") }
        if !ownedAlbums.isEmpty { contextLines.append("Already on iPod (DO NOT repeat these): \(ownedAlbums)") }
        contextLines.append("Suggest 6 fresh \(kindWord) in PICK | Artist | Title | Reason format:")

        let rawResponse = try await generateText(instructions: instructions, prompt: contextLines.joined(separator: "\n"))
        let candidates = parseRecommendationLines(rawResponse)
        guard !candidates.isEmpty else {
            throw intelligenceError("The on-device model did not return structured picks. Try rephrasing your vibe slightly.")
        }

        let ownedAlbumKeys = Set(existingTracks.map(\.albumKey))
        let ownedSongKeys = Set(existingTracks.map { "\($0.artist.lowercased())|\($0.title.lowercased())" })

        var verified = [AIDiscoveryPick]()
        var seenIDs = Set<String>()

        for candidate in candidates {
            if verified.count >= maxResults { break }
            let searchQuery = "\(candidate.artist) \(candidate.title)"
            guard let catalogMatches = try? await Gamdl.searchCatalog(term: searchQuery, entity: entity, limit: 4),
                  !catalogMatches.isEmpty else { continue }

            let chosen = catalogMatches.first { item in
                guard !seenIDs.contains(item.id) else { return false }
                if entity == .album {
                    let key = "\(item.artist.lowercased())|\(item.title.lowercased())"
                    return !ownedAlbumKeys.contains(key)
                } else {
                    let key = "\(item.artist.lowercased())|\(item.title.lowercased())"
                    return !ownedSongKeys.contains(key)
                }
            }

            if let chosen {
                seenIDs.insert(chosen.id)
                verified.append(AIDiscoveryPick(catalogItem: chosen, reason: candidate.reason))
            }
        }

        guard !verified.isEmpty else {
            throw intelligenceError("Could not verify matching new Apple Music \(kindWord) not already on your iPod.")
        }
        return verified
    }

    // MARK: - On-Device iPod Crate Digger (Build Playlist from iPod Library)

    static func curatePlaylistFromIPod(
        prompt: String,
        tracks: [IPodTrack]
    ) async throws -> (playlistName: String, trackIDs: [UInt32]) {
        let state = availability()
        guard state == .available else {
            throw intelligenceError(state.statusText)
        }
        guard !tracks.isEmpty else {
            throw intelligenceError("Your iPod library is empty.")
        }

        // Fit comfortably inside the on-device 4K token window (up to 140 diverse tracks)
        let sampled = Array(tracks.prefix(140))
        let catalogText = sampled.map { t in
            let meta = [
                t.genre.isEmpty ? nil : t.genre,
                t.year > 0 ? "\(t.year)" : nil,
                t.durationFormatted,
                t.playCount > 0 ? "\(t.playCount)p" : nil,
                t.stars > 0 ? "\(t.stars)★" : nil
            ].compactMap { $0 }.joined(separator: ",")
            return "[\(t.id)] \(t.artist) - \(t.title) (\(meta))"
        }.joined(separator: "\n")

        let instructions = """
        You build playlists exclusively from the user's iPod track list below.
        Choose 6 to 15 track IDs in great listening order that best fit the prompt.
        Respond in EXACTLY two lines and nothing else:
        PLAYLIST_NAME: <Short creative playlist title>
        TRACK_IDS: <comma-separated numeric IDs from the brackets>
        """

        let fullPrompt = "Request: \(prompt)\n\nAvailable iPod Tracks:\n\(catalogText)"
        let raw = try await generateText(instructions: instructions, prompt: fullPrompt)
        let parsed = parseCuratedPlaylistOutput(raw, fallbackName: "AI Mix")
        let validSet = Set(tracks.map(\.id))
        let validIDs = parsed.trackIDs.filter { validSet.contains($0) }
        guard !validIDs.isEmpty else {
            throw intelligenceError("No matching tracks on your iPod were selected for that prompt.")
        }
        return (parsed.name, validIDs)
    }

    // MARK: - On-Device 4G Monochrome Liner Notes Generator (/Notes)

    static func generateAlbumLinerNote(
        subject: String,
        matchingTracks: [IPodTrack]
    ) async throws -> (noteTitle: String, content: String) {
        let state = availability()
        guard state == .available else {
            throw intelligenceError(state.statusText)
        }

        let instructions = """
        Write concise, engaging plain-text album/artist liner notes formatted for a classic 4th-generation monochrome iPod screen.
        Keep total length under 2,200 characters. Use plain paragraphs and short bullet points—no Markdown asterisks or hashes.
        """
        let trackNames = matchingTracks.prefix(15).map(\.title).joined(separator: ", ")
        let userPrompt = trackNames.isEmpty
            ? "Write iPod liner notes and listening highlights for: \(subject)"
            : "Write iPod liner notes for \(subject). Tracks on the iPod include: \(trackNames)."

        let body = try await generateText(instructions: instructions, prompt: userPrompt)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "## ", with: "")
            .replacingOccurrences(of: "# ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var header = "<title>\(String(subject.prefix(44)))</title>\n"
        if let firstTrack = matchingTracks.first {
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            let qSong = firstTrack.title.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            header += "<a href=\"ipod:music?song=\(qSong)\">▶ Play: \(firstTrack.title)</a>\n\n"
        } else {
            header += "\n"
        }

        let fullText = String((header + body).prefix(3850))
        return ("Liner Notes/\(Conversion.component(subject))", fullText)
    }

    private static func generateText(instructions: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            return response.content
        }
        #endif
        throw intelligenceError("On-device Apple Intelligence requires macOS 26 or later.")
    }

    private static func intelligenceError(_ text: String) -> NSError {
        NSError(domain: "ClickWheel", code: 6, userInfo: [NSLocalizedDescriptionKey: text])
    }
}

// MARK: - AppIntents (Shortcuts / Spotlight / Siri Actions)

@available(macOS 13, *)
struct DiscoverAndSyncIPodIntent: AppIntent {
    static let title: LocalizedStringResource = "Suggest & Sync Music to iPod"
    static let description = IntentDescription("Uses on-device Apple Intelligence and your Click Wheel listening stats to suggest new music on Apple Music, download lossless ALAC via gamdl, and sync it to your iPod.")

    @Parameter(title: "Vibe or Request", default: "Something fun, groovy, and not too boring")
    var prompt: String

    @Parameter(title: "Playlist Name", default: "AI Picks")
    var playlistName: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let vol = IPod.connectedVolumes().first
        let lib = vol.flatMap { try? IPod.loadLibrary(from: $0) } ?? IPodLibrary(tracks: [], playlists: [])
        let stats = IPod.listeningStats(from: lib.tracks)
        let picks = try await IntelligenceBridge.suggestNewMusic(
            prompt: prompt,
            entity: .album,
            existingTracks: lib.tracks,
            stats: stats,
            maxResults: 3
        )
        let urls = picks.map(\.catalogItem.appleMusicURL.absoluteString)
        let summary = try await AgentBridge.downloadAndSync(
            inputs: urls,
            entity: .album,
            preset: .ipod,
            volumeURL: vol,
            pushToIPod: vol != nil,
            playlistName: playlistName.isEmpty ? nil : playlistName
        )
        let count = summary["trackCount"] as? Int ?? 0
        let names = picks.map { "\($0.catalogItem.title) by \($0.catalogItem.artist)" }.joined(separator: ", ")
        return .result(value: "Downloaded \(count) tracks (\(names)).")
    }
}

@available(macOS 13, *)
struct BuildIPodPlaylistIntent: AppIntent {
    static let title: LocalizedStringResource = "Build Smart iPod Playlist"
    static let description = IntentDescription("Curates a playlist on your connected iPod from existing tracks using on-device Apple Intelligence.")

    @Parameter(title: "Playlist Vibe")
    var prompt: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let vol = IPod.connectedVolumes().first else {
            throw NSError(domain: "ClickWheel", code: 3, userInfo: [NSLocalizedDescriptionKey: "Connect your iPod first."])
        }
        let lib = try IPod.loadLibrary(from: vol)
        let curated = try await IntelligenceBridge.curatePlaylistFromIPod(prompt: prompt, tracks: lib.tracks)
        _ = try IPod.upsertPlaylist(name: curated.playlistName, trackIDs: curated.trackIDs, on: vol)
        return .result(value: "Created playlist '\(curated.playlistName)' with \(curated.trackIDs.count) songs on \(vol.lastPathComponent).")
    }
}

@available(macOS 13, *)
struct ClickWheelShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: DiscoverAndSyncIPodIntent(),
            phrases: [
                "Suggest music for my iPod in \(.applicationName)",
                "Find new albums for my iPod with \(.applicationName)"
            ],
            shortTitle: "Suggest & Sync to iPod",
            systemImageName: "ipod"
        )
        AppShortcut(
            intent: BuildIPodPlaylistIntent(),
            phrases: [
                "Build an iPod playlist in \(.applicationName)"
            ],
            shortTitle: "Build iPod Playlist",
            systemImageName: "music.note.list"
        )
    }
}
