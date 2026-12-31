import CryptoKit
import Foundation
func XCTAssertEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "") { precondition(a == b, "Expected equal: \(a) vs \(b) \(message)") }
func XCTAssertNotEqual<T: Equatable>(_ a: T, _ b: T, file: StaticString = #file, line: UInt = #line) {
    precondition(a != b, "Expected distinct values, both were \(a)", file: file, line: line)
}
func XCTAssertTrue(_ a: Bool) { precondition(a) }
func XCTAssertFalse(_ a: Bool) { precondition(!a) }
func XCTUnwrap<T>(_ value: T?) throws -> T { guard let value else { throw NSError(domain: "Test", code: 1) }; return value }

@main struct ConverterTests {
    static func main() async throws {
        let tests = ConverterTests()
        try await tests.testRealIPodConversionAndNoOverwrite()
        try await tests.testCancellationAndSeparateStreams()
        tests.testSafePaths()
        try await tests.testGamdlWrapper()
        try await tests.testCatalogM3UAndSoundCheck()
        try await tests.testIPodSyncAndDatabase()
        try await tests.testDatabaseEdgeCasesAndUnicode()
        try await tests.testAgentConnectorAndMCP()
        tests.testMusicAppDiffPowerAndIntelligenceParsers()
        try tests.testSnapshotManagementAndPruning()
        try tests.testTelemetryPayloadAndPrivacy()
        tests.testPlaylistMirrorAppleScriptAndReporting()
        print("PASS: conversion, iPod parameters, metadata, overwrite protection, cancellation, separate streams, safe paths, gamdl wrapper, catalog search, M3U playlists, Sound Check, tag editor, Pocket Lyrics, mhla/Unicode edge cases, Agent CLI & MCP, Music.app sync diff, IOKit power, on-device AI parsers, snapshot management, telemetry, playlist mirroring")
    }
    func testRealIPodConversionAndNoOverwrite() async throws {
        let ffmpeg = try XCTUnwrap(Conversion.discover("ffmpeg"))
        let ffprobe = try XCTUnwrap(Conversion.discover("ffprobe"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.flac")
        let generated = try await CommandRunner().run(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=1", "-ar", "48000", "-metadata", "artist=Test Artist", "-metadata", "album=Test Album", "-metadata", "title=Test Song", "-metadata", "track=3/12", "-metadata", "disc=2/2", input.path])
        XCTAssertEqual(generated.status, 0)
        let sourceProbe = try await CommandRunner().run(ffprobe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", input.path])
        let info = try MediaInfo.parse(sourceProbe.stdout)
        let output = Conversion.destination(root: folder, source: input, info: info)
        XCTAssertEqual(output.lastPathComponent, "02-03 Test Song.m4a")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let arguments = Conversion.arguments(source: input, output: output, preset: .ipod, info: info)
        let converted = try await CommandRunner().run(ffmpeg, arguments)
        XCTAssertEqual(converted.status, 0, converted.stderr)
        let checked = try await CommandRunner().run(ffprobe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", output.path])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(checked.stdout.utf8)) as? [String: Any])
        let streams = try XCTUnwrap(object["streams"] as? [[String: Any]])
        let audio = try XCTUnwrap(streams.first)
        XCTAssertEqual(audio["codec_name"] as? String, "alac")
        XCTAssertEqual(audio["sample_rate"] as? String, "44100")
        XCTAssertEqual(audio["channels"] as? Int, 2)
        XCTAssertEqual(audio["bits_per_raw_sample"] as? String, "16")
        let tags = try MediaInfo.parse(checked.stdout).tags
        XCTAssertEqual(tags["track"], "3/12"); XCTAssertEqual(tags["disc"], "2/2")
        XCTAssertEqual(tags["artist"], "Test Artist")
        // Some FFmpeg versions exit successfully when -n skips an existing file.
        let existingContents = Data("Preserve the existing destination".utf8)
        try existingContents.write(to: output)
        XCTAssertTrue(arguments.contains("-n"))
        _ = try await CommandRunner().run(ffmpeg, arguments)
        XCTAssertEqual(try Data(contentsOf: output), existingContents)
    }
    func testCancellationAndSeparateStreams() async throws {
        let runner = CommandRunner()
        let ffmpeg = try XCTUnwrap(Conversion.discover("ffmpeg"))
        let task = Task { try await runner.run(ffmpeg, ["-nostdin", "-re", "-f", "lavfi", "-i", "sine=duration=30", "-progress", "pipe:1", "-f", "null", "-"]) }
        try await Task.sleep(nanoseconds: 300_000_000)
        runner.cancel()
        let result = try await task.value
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.stderr.contains("Input"))
        XCTAssertFalse(result.stdout.contains("Input"))
    }
    func testSafePaths() {
        XCTAssertEqual(Conversion.component("../Artist/Album"), ".._Artist_Album")
        XCTAssertEqual(Conversion.component(".."), "Unknown")
    }
    func testGamdlWrapper() async throws {
        let parsed = try Gamdl.parseURLs("http://music.apple.com/us/album/discovery/697194953\nhttps://classical.music.apple.com/us/album/1700000000")
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].absoluteString, "https://music.apple.com/us/album/discovery/697194953")
        XCTAssertEqual(Gamdl.label(for: parsed[0]), "discovery (album)")
        XCTAssertTrue((try? Gamdl.parseURLs("https://example.com/track")) == nil)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ipodArgs = Gamdl.arguments(url: parsed[0], outputDir: dir, preset: .ipod)
        XCTAssertTrue(ipodArgs.contains("alac-lossless,alac,aac"))
        XCTAssertTrue(ipodArgs.contains("--no-overwrite"))
        XCTAssertTrue(Gamdl.arguments(url: parsed[0], outputDir: dir, preset: .ipod, overwrite: true).contains("--overwrite"))
        let aacArgs = Gamdl.arguments(url: parsed[0], outputDir: dir, preset: .aac)
        XCTAssertTrue(aacArgs.contains("aac,aac-web"))

        XCTAssertTrue(Gamdl.errorMessage(stdout: "", stderr: "\u{1B}[31mError: Apple Account email requires an interactive terminal\u{1B}[0m").contains("Gamdl Sign In"))
        let script = try Gamdl.authScript(executable: URL(fileURLWithPath: "/usr/local/bin/gamdl"), signInAgain: true, directory: dir)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: script.path))
        XCTAssertTrue((try String(contentsOf: script, encoding: .utf8)).contains("--sign-in-again"))

        XCTAssertFalse(Gamdl.isAuthenticated(homeDirectory: dir))
        let gamdlDir = dir.appendingPathComponent(".gamdl")
        try FileManager.default.createDirectory(at: gamdlDir, withIntermediateDirectories: true)
        try Data(#"{"files":{"account-session.plist":""}}"#.utf8).write(to: gamdlDir.appendingPathComponent("apple-auth.json"))
        XCTAssertFalse(Gamdl.isAuthenticated(homeDirectory: dir))
        try Data(#"{"files":{"account-session.plist":"session-token"}}"#.utf8).write(to: gamdlDir.appendingPathComponent("apple-auth.json"))
        XCTAssertTrue(Gamdl.isAuthenticated(homeDirectory: dir))

        let tracker = GamdlProgressTracker()
        let s1 = tracker.ingest("\u{1B}[32m✓\u{1B}[0m Authenticated\n⠋ Discovered 2 tracks ━━━━\r")
        XCTAssertTrue(s1.authenticated)
        XCTAssertEqual(s1.progress, nil)
        let s2 = tracker.ingest("⠙ \u{1B}[36mTrack One\u{1B}[0m · downloading (audio) ━━━━╺━━━━  50%\r")
        XCTAssertEqual(s2.progress, 0.25)
        XCTAssertEqual(s2.status, "0/2 · Track One · downloading (audio) (50%)")
        let s3 = tracker.ingest("✓ Track One: downloaded → /tmp/01 Track One.m4a\n")
        XCTAssertEqual(s3.progress, 0.5)
        XCTAssertEqual(s3.status, "Downloaded 1 of 2 · Track One")

        let ffmpeg = try XCTUnwrap(Conversion.discover("ffmpeg"))
        let mockGamdl = dir.appendingPathComponent("mock-gamdl")
        let mockBody = "#!/bin/zsh\n\"\(ffmpeg.path)\" -v error -f lavfi -i sine=frequency=440:duration=1 -metadata title=Downloaded \"\(dir.path)/01 Downloaded.m4a\"\n"
        try Data(mockBody.utf8).write(to: mockGamdl)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockGamdl.path)
        let run = try await CommandRunner().run(mockGamdl, Gamdl.arguments(url: parsed[0], outputDir: dir, preset: .ipod), environment: Gamdl.environment())
        XCTAssertEqual(run.status, 0)
        XCTAssertEqual(Gamdl.downloadedFiles(in: dir).map(\.lastPathComponent), ["01 Downloaded.m4a"])
    }

    func testCatalogM3UAndSoundCheck() async throws {
        // Sound Check math & tag parsers
        XCTAssertEqual(SoundCheck.fromGainDB(0.0), 1000)
        XCTAssertEqual(SoundCheck.parseITunNORM(" 000003E8 000003E8 000009C4"), 1000)
        XCTAssertEqual(SoundCheck.parseReplayGain("-6.0 dB"), 3981)
        XCTAssertEqual(SoundCheck.formattedDB(1000), "+0.0 dB")
        let sampleEbu = """
        [Parsed_ebur128_0 @ 0x1] Summary:
          Integrated loudness:
            I:         -19.0 LUFS
        """
        let lufs = try XCTUnwrap(SoundCheck.parseIntegratedLUFS(sampleEbu))
        XCTAssertEqual(lufs, -19.0)
        XCTAssertEqual(SoundCheck.fromLUFS(lufs), 501)

        let ffmpeg = try XCTUnwrap(Conversion.discover("ffmpeg"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let toneURL = dir.appendingPathComponent("tone.m4a")
        _ = try await CommandRunner().run(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=1", "-c:a", "alac", toneURL.path])
        let measuredSC = try XCTUnwrap(await Conversion.measureSoundCheck(ffmpeg: ffmpeg, file: toneURL))
        XCTAssertTrue(measuredSC > 0)

        // Playlist URL auto-enables --save-playlist & M3U parser preserves order
        let plURL = try XCTUnwrap(try Gamdl.parseURLs("https://music.apple.com/us/playlist/classics/pl.0123456789abcdef0123456789abcdef").first)
        XCTAssertTrue(Gamdl.isPlaylistURL(plURL))
        XCTAssertTrue(Gamdl.arguments(url: plURL, outputDir: dir, preset: .ipod).contains("--save-playlist"))

        let subDir = dir.appendingPathComponent("Albums")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        let fA = subDir.appendingPathComponent("01 First.m4a")
        let fB = subDir.appendingPathComponent("02 Second.m4a")
        try Data().write(to: fA)
        try Data().write(to: fB)
        let m3uURL = dir.appendingPathComponent("Roadtrip.m3u8")
        try Data("#EXTM3U\n#PLAYLIST:French Touch Mix\n#EXTINF:200,First\nAlbums/02 Second.m4a\nAlbums/01 First.m4a\n".utf8).write(to: m3uURL)
        let m3us = Gamdl.discoveredPlaylists(in: dir)
        XCTAssertEqual(m3us.count, 1)
        XCTAssertEqual(m3us[0].name, "French Touch Mix")
        XCTAssertEqual(m3us[0].trackURLs.map(\.lastPathComponent), ["02 Second.m4a", "01 First.m4a"])

        // Apple Music / iTunes Catalog JSON parser
        let catalogJSON = Data("""
        {
          "resultCount": 2,
          "results": [
            {
              "wrapperType": "collection",
              "collectionId": 697194953,
              "artistName": "Daft Punk",
              "collectionName": "Discovery",
              "collectionViewUrl": "https://music.apple.com/fr/album/discovery/697194953?uo=4",
              "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/Music/100x100bb.jpg",
              "trackCount": 14,
              "releaseDate": "2001-03-07T08:00:00Z",
              "primaryGenreName": "Electronic"
            },
            {
              "wrapperType": "track",
              "trackId": 697195787,
              "collectionId": 697194953,
              "artistName": "Daft Punk",
              "collectionName": "Discovery",
              "trackName": "One More Time",
              "trackViewUrl": "https://music.apple.com/fr/album/one-more-time/697194953?i=697195787&uo=4",
              "previewUrl": "https://audio-ssl.itunes.apple.com/itunes-assets/preview.m4a",
              "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/Music/100x100bb.jpg",
              "trackTimeMillis": 320000,
              "releaseDate": "2000-11-30T08:00:00Z",
              "primaryGenreName": "Dance"
            }
          ]
        }
        """.utf8)
        let catalog = try Gamdl.parseCatalogJSON(catalogJSON)
        XCTAssertEqual(catalog.count, 2)
        XCTAssertEqual(catalog[0].kind, .album)
        XCTAssertEqual(catalog[0].appleMusicURL.absoluteString, "https://music.apple.com/fr/album/discovery/697194953")
        XCTAssertTrue(catalog[0].artworkURL?.absoluteString.contains("300x300bb") == true)
        XCTAssertEqual(catalog[1].kind, .song)
        XCTAssertEqual(catalog[1].appleMusicURL.absoluteString, "https://music.apple.com/fr/song/697195787")
        XCTAssertEqual(catalog[1].durationFormatted, "5:20")
        XCTAssertNotEqual(catalog[1].previewURL, nil)
        XCTAssertEqual(try Gamdl.parseURLs("\(catalog[0].appleMusicURL)\n\(catalog[1].appleMusicURL)").count, 2)
    }
    func testIPodSyncAndDatabase() async throws {
        let ffmpeg = try XCTUnwrap(Conversion.discover("ffmpeg"))
        let ffprobe = try XCTUnwrap(Conversion.discover("ffprobe"))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fakeIPod = root.appendingPathComponent("Classic4G")
        try FileManager.default.createDirectory(at: fakeIPod, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let track1 = root.appendingPathComponent("one.m4a")
        let track2 = root.appendingPathComponent("two.m4a")
        _ = try await CommandRunner().run(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=2", "-c:a", "alac", "-ar", "44100", "-ac", "2", "-sample_fmt", "s16p", "-metadata", "artist=Daft Punk", "-metadata", "album=Discovery", "-metadata", "title=One More Time", "-metadata", "track=1/14", "-metadata", "disc=1/1", "-metadata", "date=2001", track1.path])
        _ = try await CommandRunner().run(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "sine=frequency=660:duration=3", "-c:a", "alac", "-ar", "44100", "-ac", "2", "-sample_fmt", "s16p", "-metadata", "artist=Daft Punk", "-metadata", "album=Discovery", "-metadata", "title=Aerodynamic", "-metadata", "track=2/14", track2.path])

        let info1 = try MediaInfo.parse(try await CommandRunner().run(ffprobe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", track1.path]).stdout)
        let info2 = try MediaInfo.parse(try await CommandRunner().run(ffprobe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", track2.path]).stdout)
        XCTAssertTrue(info1.isIPodCompatible)
        XCTAssertFalse(MediaInfo(duration: 1, tags: [:], artwork: false, sampleRate: 96000, bitsPerSample: 24, channels: 2, codec: "alac").isIPodCompatible)
        XCTAssertTrue(Conversion.arguments(source: track1, output: track2, preset: .ipod, info: info1, overwrite: true).contains("-y"))

        XCTAssertFalse(IPod.isIPodVolume(fakeIPod))
        let firstSync = try IPod.push(files: [(track1, info1)], to: fakeIPod, initializeIfNeeded: true)
        XCTAssertTrue(IPod.isIPodVolume(fakeIPod))
        XCTAssertEqual(firstSync, IPodSyncResult(added: 1, overwritten: 0, skipped: 0, totalTracks: 1))

        let secondSync = try IPod.push(files: [(track1, info1), (track2, info2)], to: fakeIPod)
        XCTAssertEqual(secondSync, IPodSyncResult(added: 1, overwritten: 0, skipped: 1, totalTracks: 2))

        let overwriteSync = try IPod.push(files: [(track1, info1)], to: fakeIPod, overwrite: true)
        XCTAssertEqual(overwriteSync, IPodSyncResult(added: 0, overwritten: 1, skipped: 0, totalTracks: 2))

        let dbURL = fakeIPod.appendingPathComponent("iPod_Control/iTunes/iTunesDB")
        let bakURL = fakeIPod.appendingPathComponent("iPod_Control/iTunes/iTunesDB.clickwheel.bak")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dbURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: bakURL.path))
        let dbBytes = try Data(contentsOf: dbURL)
        XCTAssertEqual(String(bytes: dbBytes[0..<4], encoding: .ascii), "mhbd")
        let musicFiles = Gamdl.downloadedFiles(in: fakeIPod.appendingPathComponent("iPod_Control/Music"))
        XCTAssertEqual(musicFiles.count, 2)

        // Verify library reader & SysInfo
        let devDir = fakeIPod.appendingPathComponent("iPod_Control/Device")
        try FileManager.default.createDirectory(at: devDir, withIntermediateDirectories: true)
        try Data("ModelNumStr: M9282\nvisibleBuildID: 0x03118000 (3.1.1)\npszSerialNumber: JQ440000ABC\nBoardHwName: iPod P98\n".utf8)
            .write(to: devDir.appendingPathComponent("SysInfo"))
        // Verify UF_HIDDEN flag on iPod_Control/Music does not hide audioBytes or orphans
        var musicControlURL = fakeIPod.appendingPathComponent("iPod_Control/Music")
        var hiddenVals = URLResourceValues()
        hiddenVals.isHidden = true
        try musicControlURL.setResourceValues(hiddenVals)
        let devInfo = IPod.deviceInfo(for: fakeIPod)
        XCTAssertEqual(devInfo.modelNumber, "M9282")
        XCTAssertEqual(devInfo.firmwareVersion, "3.1.1")
        XCTAssertEqual(devInfo.serialNumber, "JQ440000ABC")
        XCTAssertTrue(devInfo.audioBytes > 0)

        let lib1 = try IPod.loadLibrary(from: fakeIPod)
        XCTAssertEqual(lib1.tracks.count, 2)
        XCTAssertEqual(lib1.tracks[0].title, "One More Time")
        XCTAssertEqual(lib1.tracks[0].artist, "Daft Punk")
        XCTAssertEqual(lib1.tracks[0].year, 2001)
        XCTAssertEqual(lib1.playlists.count, 1)
        XCTAssertTrue(lib1.playlists[0].isMaster)

        // Verify playlists create / update / delete
        let plID = try IPod.createPlaylist(name: "Favorites", trackIDs: [lib1.tracks[0].id], on: fakeIPod)
        try IPod.updatePlaylistTracks(playlistID: plID, trackIDs: [lib1.tracks[1].id, lib1.tracks[0].id], on: fakeIPod)
        let libWithPL = try IPod.loadLibrary(from: fakeIPod)
        let fav = try XCTUnwrap(libWithPL.playlists.first { $0.id == plID })
        XCTAssertEqual(fav.name, "Favorites")
        XCTAssertEqual(fav.trackIDs, [lib1.tracks[1].id, lib1.tracks[0].id])
        try IPod.deletePlaylist(id: plID, on: fakeIPod)
        XCTAssertEqual((try IPod.loadLibrary(from: fakeIPod)).playlists.count, 1)

        // Verify Play Counts & Click Wheel On-The-Go sync
        let itunesDir = fakeIPod.appendingPathComponent("iPod_Control/iTunes")
        var plc = Data("mhdp".utf8)
        func put32(_ d: inout Data, _ v: UInt32) {
            d.append(contentsOf: [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)])
        }
        put32(&plc, 16); put32(&plc, 16); put32(&plc, 2)
        put32(&plc, 5); put32(&plc, 3_000_000_000); put32(&plc, 0); put32(&plc, 80)
        put32(&plc, 0); put32(&plc, 0); put32(&plc, 0); put32(&plc, 0)
        try plc.write(to: itunesDir.appendingPathComponent("Play Counts"))

        var otg = Data("mhpo".utf8)
        put32(&otg, 20); put32(&otg, 4); put32(&otg, 2); put32(&otg, 0)
        put32(&otg, 1); put32(&otg, 0)
        try otg.write(to: itunesDir.appendingPathComponent("OTGPlaylistInfo"))

        let synced = try IPod.syncPlayCountsAndOTG(on: fakeIPod)
        XCTAssertEqual(synced.updatedTracks, 1)
        XCTAssertEqual(synced.savedOTGPlaylists, 1)
        let libAfterOTG = try IPod.loadLibrary(from: fakeIPod)
        XCTAssertEqual(libAfterOTG.tracks[0].playCount, 5)
        XCTAssertEqual(libAfterOTG.tracks[0].stars, 4)
        let otgPL = try XCTUnwrap(libAfterOTG.playlists.first { $0.name == "On-The-Go 1" })
        XCTAssertEqual(otgPL.trackIDs, [lib1.tracks[1].id, lib1.tracks[0].id])

        // Verify Extract to Mac
        let extractDir = root.appendingPathComponent("MacBackup")
        let extracted = try IPod.extractTracks(libAfterOTG.tracks, to: extractDir)
        XCTAssertEqual(extracted.copied, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: extractDir.appendingPathComponent("Daft Punk/Discovery/01 One More Time.m4a").path))

        // Verify Health scan, Orphan recovery, Dead pruning & Snapshot restore
        let snap = try IPod.createSnapshot(on: fakeIPod, label: "test")
        let f00 = fakeIPod.appendingPathComponent("iPod_Control/Music/F00")
        try FileManager.default.createDirectory(at: f00, withIntermediateDirectories: true)
        let orphanFile = f00.appendingPathComponent("ORPHAN1.m4a")
        _ = try await CommandRunner().run(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "sine=frequency=550:duration=1", "-c:a", "alac", "-ar", "44100", "-ac", "2", "-sample_fmt", "s16p", "-metadata", "artist=Daft Punk", "-metadata", "album=Discovery", "-metadata", "title=Harder Better", orphanFile.path])
        if let deadURL = libAfterOTG.tracks[1].fileURL { try FileManager.default.removeItem(at: deadURL) }

        let unhealthy = try IPod.scanHealth(on: fakeIPod)
        XCTAssertFalse(unhealthy.isHealthy)
        XCTAssertEqual(unhealthy.missingTrackIDs, [libAfterOTG.tracks[1].id])
        XCTAssertEqual(unhealthy.orphanedFiles.map(\.lastPathComponent), ["ORPHAN1.m4a"])

        let orphanInfo = try MediaInfo.parse(try await CommandRunner().run(ffprobe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", orphanFile.path]).stdout)
        let repaired = try IPod.repairDatabase(on: fakeIPod, orphanInfos: [(orphanFile, orphanInfo)])
        XCTAssertEqual(repaired.prunedDead, 1)
        XCTAssertEqual(repaired.recoveredOrphans, 1)
        XCTAssertTrue(try IPod.scanHealth(on: fakeIPod).isHealthy)

        // Delete track & restore snapshot
        _ = try IPod.deleteTracks(ids: [libAfterOTG.tracks[0].id], from: fakeIPod)
        XCTAssertEqual((try IPod.loadLibrary(from: fakeIPod)).tracks.count, 1)
        try IPod.restoreSnapshot(snap, on: fakeIPod)
        XCTAssertEqual((try IPod.loadLibrary(from: fakeIPod)).tracks.count, 2)

        // Verify 4th-gen Notes manager & Pocket Lyrics pagination (< 4096 bytes)
        let note = try IPod.saveNote(title: "Setlist", content: "1. One More Time\n2. Aerodynamic", on: fakeIPod)
        XCTAssertEqual(IPod.listNotes(on: fakeIPod).map(\.name), ["Setlist"])
        try IPod.deleteNote(note)
        XCTAssertTrue(IPod.listNotes(on: fakeIPod).isEmpty)

        // Verify pushWithTrackIDs, upsertPlaylist, Tag Editor, Sound Check & Listening Stats
        let reSyncWithIDs = try IPod.pushWithTrackIDs(files: [(track1, info1)], to: fakeIPod, overwrite: false)
        XCTAssertEqual(reSyncWithIDs.trackIDs.count, 1)
        let upsertedID = try IPod.upsertPlaylist(name: "Road Mix", trackIDs: reSyncWithIDs.trackIDs, on: fakeIPod)
        let upsertedAgain = try IPod.upsertPlaylist(name: "road mix", trackIDs: reSyncWithIDs.trackIDs, on: fakeIPod)
        XCTAssertEqual(upsertedID, upsertedAgain)

        let targetTrackID = reSyncWithIDs.trackIDs[0]
        _ = try IPod.applySoundCheck([targetTrackID: 2500], on: fakeIPod)
        let editedCount = try IPod.updateTracksMetadata(
            ids: [targetTrackID],
            patch: IPodTrackMetadataPatch(
                title: "One More Time (Club Mix)",
                artist: "Daft Punk",
                album: "Homework / Discovery",
                genre: "French House",
                year: 2001,
                rating: 100,
                compilation: true,
                skipWhenShuffling: true,
                rememberPosition: true
            ),
            on: fakeIPod
        )
        XCTAssertEqual(editedCount, 1)

        let libEdited = try IPod.loadLibrary(from: fakeIPod)
        let editedTrack = try XCTUnwrap(libEdited.tracks.first { $0.id == targetTrackID })
        XCTAssertEqual(editedTrack.title, "One More Time (Club Mix)")
        XCTAssertEqual(editedTrack.album, "Homework / Discovery")
        XCTAssertEqual(editedTrack.genre, "French House")
        XCTAssertEqual(editedTrack.stars, 5)
        XCTAssertEqual(editedTrack.soundCheck, 2500)
        XCTAssertTrue(editedTrack.compilation)
        XCTAssertTrue(editedTrack.isAudiobookMode)

        // Batch edit with nil compilation/audiobook flags preserves mixed existing flags
        let allIDs = Set(libEdited.tracks.map(\.id))
        if allIDs.count >= 2 {
            let uneditedOther = libEdited.tracks.first { $0.id != targetTrackID }!
            let origOtherComp = uneditedOther.compilation
            let origOtherAB = uneditedOther.isAudiobookMode
            _ = try IPod.updateTracksMetadata(
                ids: allIDs,
                patch: IPodTrackMetadataPatch(genre: "Batch Genre"),
                on: fakeIPod
            )
            let libBatch = try IPod.loadLibrary(from: fakeIPod)
            let reEdited = try XCTUnwrap(libBatch.tracks.first { $0.id == targetTrackID })
            let reOther = try XCTUnwrap(libBatch.tracks.first { $0.id == uneditedOther.id })
            XCTAssertEqual(reEdited.genre, "Batch Genre")
            XCTAssertEqual(reOther.genre, "Batch Genre")
            XCTAssertTrue(reEdited.compilation)
            XCTAssertTrue(reEdited.isAudiobookMode)
            XCTAssertEqual(reOther.compilation, origOtherComp)
            XCTAssertEqual(reOther.isAudiobookMode, origOtherAB)
        }

        let stats = IPod.listeningStats(from: libEdited.tracks)
        XCTAssertEqual(stats.totalTracks, libEdited.tracks.count)
        XCTAssertEqual(stats.ratedTracksCount, 1)
        XCTAssertEqual(stats.soundCheckTracksCount, 1)
        XCTAssertEqual(stats.audiobookTracksCount, 1)
        XCTAssertEqual(stats.topArtists.first?.title, "Daft Punk")

        let longLyrics = Array(repeating: "One more time, we're gonna celebrate — oh yeah, all right, don't stop the dancing!", count: 75).joined(separator: "\n")
        let exportedLyrics = try IPod.exportPocketLyrics([(editedTrack, longLyrics)], on: fakeIPod)
        XCTAssertTrue(exportedLyrics.count >= 2)
        for page in exportedLyrics {
            XCTAssertTrue(page.content.utf8.count <= 4096)
            XCTAssertTrue(page.name.hasPrefix("Lyrics/"))
        }
        XCTAssertTrue(exportedLyrics[0].content.contains("ipod:music?song="))
        XCTAssertTrue(exportedLyrics[0].content.contains("Next Page"))
        XCTAssertEqual(IPod.listNotes(on: fakeIPod).count, exportedLyrics.count)
    }

    func testDatabaseEdgeCasesAndUnicode() async throws {
        // Sound Check clamping & silence edge cases
        XCTAssertEqual(SoundCheck.fromLUFS(-75.0), 0)
        XCTAssertEqual(SoundCheck.fromGainDB(40.0), SoundCheck.fromGainDB(24.0))
        XCTAssertEqual(SoundCheck.fromGainDB(-40.0), SoundCheck.fromGainDB(-24.0))

        let ffmpeg = try XCTUnwrap(Conversion.discover("ffmpeg"))
        let ffprobe = try XCTUnwrap(Conversion.discover("ffprobe"))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fakeIPod = root.appendingPathComponent("EdgePod")
        try FileManager.default.createDirectory(at: fakeIPod, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // Odd-length Unicode / CJK / Emoji strings to verify unaligned 2-byte UTF-16LE mhod boundaries
        let unicodeTrack = root.appendingPathComponent("unicode.m4a")
        _ = try await CommandRunner().run(ffmpeg, [
            "-v", "error", "-f", "lavfi", "-i", "sine=frequency=523:duration=1",
            "-c:a", "alac", "-ar", "44100", "-ac", "2", "-sample_fmt", "s16p",
            "-metadata", "artist=坂本龍一 & Björk",
            "-metadata", "album=音楽 — No. 9 🎧",
            "-metadata", "title=Merry Christmas",
            unicodeTrack.path
        ])
        let uInfo = try MediaInfo.parse(try await CommandRunner().run(ffprobe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", unicodeTrack.path]).stdout)
        _ = try IPod.push(files: [(unicodeTrack, uInfo)], to: fakeIPod, initializeIfNeeded: true)

        // Append mhsd type=4 (mhla Album List) + unknown mhsd type=5 section to simulate macOS AMPDevicesAgent DB
        let dbURL = fakeIPod.appendingPathComponent("iPod_Control/iTunes/iTunesDB")
        var dbData = try Data(contentsOf: dbURL)
        func put32(_ d: inout Data, _ v: UInt32) {
            d.append(contentsOf: [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)])
        }
        func write32(_ d: inout Data, _ v: UInt32, at o: Int) {
            d[o] = UInt8(v & 0xff); d[o + 1] = UInt8((v >> 8) & 0xff); d[o + 2] = UInt8((v >> 16) & 0xff); d[o + 3] = UInt8((v >> 24) & 0xff)
        }
        var mhla = Data("mhla".utf8)
        put32(&mhla, 92); put32(&mhla, 0); mhla.append(Data(repeating: 0, count: 80))
        var mhsd4 = Data("mhsd".utf8)
        put32(&mhsd4, 96); put32(&mhsd4, UInt32(96 + mhla.count)); put32(&mhsd4, 4)
        mhsd4.append(Data(repeating: 0, count: 80)); mhsd4.append(mhla)

        let customPayload = Data("CUSTOM_SMART_PAYLOAD_1234".utf8)
        var mhsd5 = Data("mhsd".utf8)
        put32(&mhsd5, 96); put32(&mhsd5, UInt32(96 + customPayload.count)); put32(&mhsd5, 5)
        mhsd5.append(Data(repeating: 0, count: 80)); mhsd5.append(customPayload)

        let oldSections = UInt32(dbData[20]) | (UInt32(dbData[21]) << 8) | (UInt32(dbData[22]) << 16) | (UInt32(dbData[23]) << 24)
        dbData.append(mhsd4)
        dbData.append(mhsd5)
        write32(&dbData, oldSections + 2, at: 20)
        write32(&dbData, UInt32(dbData.count), at: 8)
        try dbData.write(to: dbURL)

        // Initially track has album_id == 0 while mhla exists -> unlinkedAlbumTracks == 1
        let preRepairHealth = try IPod.scanHealth(on: fakeIPod)
        XCTAssertEqual(preRepairHealth.unlinkedAlbumTracks, 1)

        // Editing metadata relinks mhla automatically AND preserves unknown mhsd type=5 bytes!
        let initialLib = try IPod.loadLibrary(from: fakeIPod)
        XCTAssertEqual(initialLib.tracks[0].artist, "坂本龍一 & Björk")
        _ = try IPod.updateTracksMetadata(
            ids: [initialLib.tracks[0].id],
            patch: IPodTrackMetadataPatch(album: "Async (Remastered 🎹)"),
            on: fakeIPod
        )
        let postEditHealth = try IPod.scanHealth(on: fakeIPod)
        XCTAssertEqual(postEditHealth.unlinkedAlbumTracks, 0)
        let postEditLib = try IPod.loadLibrary(from: fakeIPod)
        XCTAssertEqual(postEditLib.tracks[0].album, "Async (Remastered 🎹)")
        let rewrittenBytes = try Data(contentsOf: dbURL)
        XCTAssertTrue(rewrittenBytes.range(of: customPayload) != nil)

        // Corrupt / truncated Play Counts and out-of-bounds OTG indices must be ignored safely
        let itunesDir = fakeIPod.appendingPathComponent("iPod_Control/iTunes")
        try Data("mhdp_truncated".utf8).write(to: itunesDir.appendingPathComponent("Play Counts"))
        var badOTG = Data("mhpo".utf8)
        put32(&badOTG, 20); put32(&badOTG, 4); put32(&badOTG, 1); put32(&badOTG, 0); put32(&badOTG, 9999)
        try badOTG.write(to: itunesDir.appendingPathComponent("OTGPlaylistInfo"))
        let safeSync = try IPod.syncPlayCountsAndOTG(on: fakeIPod)
        XCTAssertEqual(safeSync.updatedTracks, 0)
        XCTAssertEqual(safeSync.savedOTGPlaylists, 0)
    }

    func testAgentConnectorAndMCP() async throws {
        // GUI LaunchServices flags must NOT trigger headless mode
        XCTAssertFalse(AgentBridge.shouldRunHeadless(arguments: ["/Applications/ClickWheel.app/Contents/MacOS/ClickWheel"]))
        XCTAssertFalse(AgentBridge.shouldRunHeadless(arguments: ["ClickWheel", "-NSDocumentRevisionsDebugMode", "YES"]))
        XCTAssertTrue(AgentBridge.shouldRunHeadless(arguments: ["ClickWheel", "status"]))
        XCTAssertTrue(AgentBridge.shouldRunHeadless(arguments: ["ClickWheel", "--mcp"]))
        XCTAssertTrue(AgentBridge.shouldRunHeadless(arguments: ["ClickWheel", "download", "Daft Punk"]))

        // Deep link builder & parser round-trips
        let sampleURL = try XCTUnwrap(URL(string: "https://music.apple.com/us/album/discovery/697194953"))
        let built = try XCTUnwrap(AgentBridge.makeEnqueueDeepLink(
            urls: [sampleURL],
            queries: ["Boards of Canada - Music Has the Right to Children"],
            entity: .album,
            playlistName: "Agent Picks",
            autostart: true
        ))
        XCTAssertEqual(
            AgentBridge.parseDeepLink(built),
            .enqueue(
                urls: [sampleURL],
                queries: ["Boards of Canada - Music Has the Right to Children"],
                entity: .album,
                playlistName: "Agent Picks",
                autostart: true
            )
        )
        let searchLink = try XCTUnwrap(URL(string: "clickwheel://search?q=Aphex+Twin&type=song"))
        XCTAssertEqual(AgentBridge.parseDeepLink(searchLink), .search(query: "Aphex Twin", entity: .song))
        XCTAssertEqual(AgentBridge.parseDeepLink(try XCTUnwrap(URL(string: "https://example.com"))), nil)

        // End-to-end AgentBridge.downloadAndSync (local hi-res FLAC -> 16-bit/44.1kHz ALAC + Sound Check -> iPod + playlist)
        let ffmpeg = try XCTUnwrap(Conversion.discover("ffmpeg"))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fakeIPod = root.appendingPathComponent("AgentPod")
        let outDir = root.appendingPathComponent("MacOut")
        try FileManager.default.createDirectory(at: fakeIPod, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try IPod.push(files: [], to: fakeIPod, initializeIfNeeded: true)

        let hiResFlac = root.appendingPathComponent("recommended.flac")
        _ = try await CommandRunner().run(ffmpeg, [
            "-v", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=1",
            "-ar", "96000",
            "-metadata", "artist=Boards of Canada",
            "-metadata", "album=Geogaddi",
            "-metadata", "title=Music Is Math",
            hiResFlac.path
        ])

        let syncPayload = try await AgentBridge.downloadAndSync(
            inputs: [hiResFlac.path],
            preset: .ipod,
            outputRoot: outDir,
            volumeURL: fakeIPod,
            pushToIPod: true,
            playlistName: "Recommended",
            soundCheck: true,
            overwrite: false
        )
        XCTAssertEqual(syncPayload["trackCount"] as? Int, 1)
        let ipodDict = try XCTUnwrap(syncPayload["ipod"] as? [String: Any])
        XCTAssertEqual(ipodDict["pushed"] as? Bool, true)
        XCTAssertEqual(ipodDict["added"] as? Int, 1)
        XCTAssertEqual(ipodDict["syncedPlaylists"] as? [String], ["Recommended"])

        let libPayload = try AgentBridge.libraryPayload(volumeURL: fakeIPod, query: "Boards")
        XCTAssertEqual(libPayload["matchedCount"] as? Int, 1)

        // Verify atomic IPod.applyTrackTelemetry binary round-trip & mhla health
        let preTelemetryLib = try IPod.loadLibrary(from: fakeIPod)
        let bocTrackID = try XCTUnwrap(preTelemetryLib.tracks.first?.id)
        let targetMacTime = IPod.macTimestamp(from: Date(timeIntervalSince1970: 1_750_000_000))
        let patchedCount = try IPod.applyTrackTelemetry(
            [bocTrackID: IPodTrackTelemetryPatch(playCount: 9, skipCount: 2, lastPlayedMac: targetMacTime, rating: 100)],
            on: fakeIPod
        )
        XCTAssertEqual(patchedCount, 1)
        let postTelemetryLib = try IPod.loadLibrary(from: fakeIPod)
        let updatedBoc = try XCTUnwrap(postTelemetryLib.tracks.first)
        XCTAssertEqual(updatedBoc.playCount, 9)
        XCTAssertEqual(updatedBoc.skipCount, 2)
        XCTAssertEqual(updatedBoc.lastPlayedMac, targetMacTime)
        XCTAssertEqual(updatedBoc.rating, 100)
        XCTAssertTrue(try IPod.scanHealth(on: fakeIPod).isHealthy)

        // MCP JSON-RPC 2.0 protocol verification
        let initReply = try XCTUnwrap(await AgentBridge.handleMCPRequest([
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": ["protocolVersion": "2024-11-05"]
        ]))
        let initResult = try XCTUnwrap(initReply["result"] as? [String: Any])
        XCTAssertEqual(initResult["protocolVersion"] as? String, "2024-11-05")

        // Notifications without 'id' must produce no response
        let notifReply = await AgentBridge.handleMCPRequest([
            "jsonrpc": "2.0",
            "method": "notifications/initialized"
        ])
        XCTAssertTrue(notifReply == nil)

        let listReply = try XCTUnwrap(await AgentBridge.handleMCPRequest([
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/list"
        ]))
        let toolsList = try XCTUnwrap((listReply["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(toolsList.count, 7)
        XCTAssertTrue(toolsList.contains { $0["name"] as? String == "create_ipod_playlist" })
        XCTAssertTrue(toolsList.contains { $0["name"] as? String == "sync_music_library" })

        let callReply = try XCTUnwrap(await AgentBridge.handleMCPRequest([
            "jsonrpc": "2.0",
            "id": 3,
            "method": "tools/call",
            "params": [
                "name": "ipod_status",
                "arguments": ["volume_path": fakeIPod.path]
            ]
        ]))
        let callResult = try XCTUnwrap(callReply["result"] as? [String: Any])
        XCTAssertEqual(callResult["isError"] as? Bool, false)
        let contentArr = try XCTUnwrap(callResult["content"] as? [[String: Any]])
        let jsonText = try XCTUnwrap(contentArr.first?["text"] as? String)
        XCTAssertTrue(jsonText.contains("\"connected\" : true"))
        XCTAssertTrue(jsonText.contains("Boards of Canada"))

        // Verify create_ipod_playlist MCP tool (query match + unmatched reporting + delete)
        let createPLReply = try XCTUnwrap(await AgentBridge.handleMCPRequest([
            "jsonrpc": "2.0",
            "id": 5,
            "method": "tools/call",
            "params": [
                "name": "create_ipod_playlist",
                "arguments": [
                    "name": "Night Drive",
                    "queries": ["Boards of Canada Music Is Math", "Nonexistent Track XYZ"],
                    "mode": "replace",
                    "volume_path": fakeIPod.path
                ]
            ]
        ]))
        let createPLResult = try XCTUnwrap(createPLReply["result"] as? [String: Any])
        XCTAssertEqual(createPLResult["isError"] as? Bool, false)
        let plText = try XCTUnwrap((createPLResult["content"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertTrue(plText.contains("\"trackCount\" : 1"))
        XCTAssertTrue(plText.contains("Nonexistent Track XYZ"))
        let ipodPlaylists = try IPod.loadLibrary(from: fakeIPod).playlists
        XCTAssertTrue(ipodPlaylists.contains { $0.name == "Night Drive" && $0.trackIDs.count == 1 })

        let deletePLReply = try XCTUnwrap(await AgentBridge.handleMCPRequest([
            "jsonrpc": "2.0",
            "id": 6,
            "method": "tools/call",
            "params": [
                "name": "create_ipod_playlist",
                "arguments": [
                    "name": "Night Drive",
                    "mode": "delete",
                    "volume_path": fakeIPod.path
                ]
            ]
        ]))
        let deletePLResult = try XCTUnwrap(deletePLReply["result"] as? [String: Any])
        XCTAssertEqual(deletePLResult["isError"] as? Bool, false)
        XCTAssertFalse((try IPod.loadLibrary(from: fakeIPod)).playlists.contains { $0.name == "Night Drive" })

        let unknownReply = try XCTUnwrap(await AgentBridge.handleMCPRequest([
            "jsonrpc": "2.0",
            "id": 4,
            "method": "nonexistent/method"
        ]))
        XCTAssertNotEqual(unknownReply["error"] as? [String: Any] == nil, true)

        // Headless persistent queue CLI / MCP helper verification
        XCTAssertEqual(AgentBridge.parseDeepLink(try XCTUnwrap(URL(string: "clickwheel://start"))), .startQueue)
        // Legacy groovedock:// deep links stay supported
        XCTAssertEqual(AgentBridge.parseDeepLink(try XCTUnwrap(URL(string: "groovedock://start"))), .startQueue)
        XCTAssertEqual(
            AgentBridge.parseDeepLink(try XCTUnwrap(URL(string: "groovedock://search?q=Air&type=album"))),
            .search(query: "Air", entity: .album)
        )
        let queueFile = root.appendingPathComponent("cli-queue.json")
        let queued = try await AgentBridge.queueItemsToDisk(
            inputs: ["https://music.apple.com/us/album/discovery/697194953", hiResFlac.path],
            playlistName: "Saved For Later",
            autostartInApp: false,
            queueFileURL: queueFile
        )
        XCTAssertEqual(queued["addedCount"] as? Int, 2)
        XCTAssertEqual(queued["waitingCount"] as? Int, 2)
        let statusAfterQueue = AgentBridge.queueStatusPayload(queueFileURL: queueFile)
        XCTAssertEqual(statusAfterQueue["totalCount"] as? Int, 2)
    }

    func testMusicAppDiffPowerAndIntelligenceParsers() {
        // IOKit USB charging & battery labels
        let usbCharging = IPodPowerStatus(batteryPercent: nil, isCharging: true, usbCurrentMa: 500)
        XCTAssertEqual(usbCharging.summaryLabel, "USB Charging · 500 mA")
        let lowHub = IPodPowerStatus(batteryPercent: nil, isCharging: false, usbCurrentMa: 100)
        XCTAssertEqual(lowHub.summaryLabel, "USB Low Power · 100 mA")
        let hidBatt = IPodPowerStatus(batteryPercent: 82, isCharging: true, usbCurrentMa: nil)
        XCTAssertEqual(hidBatt.summaryLabel, "82% · Charging")

        // Incremental Music.app -> iPod playlist sync planning
        let existingIPodTrack = IPodTrack(
            id: 101, title: "Veridis Quo", artist: "Daft Punk", album: "Discovery", albumArtist: "",
            genre: "Electronic", composer: "", filetypeDesc: "", ipodPath: "", fileURL: nil, fileExists: true,
            fileSize: 1000, durationMs: 344000, trackNumber: 11, totalTracks: 14, discNumber: 1, totalDiscs: 1,
            year: 2001, bitrateKbps: 800, sampleRate: 44100, playCount: 3, rating: 80, lastPlayedMac: 0, dateAddedMac: 0
        )
        let m1 = MusicAppTrack(id: "1", title: "Veridis Quo", artist: "Daft Punk", album: "Discovery", albumArtist: "", genre: "Electronic", year: 2001, trackNumber: 11, rating: 100, playCount: 1, localFileURL: nil)
        let m2 = MusicAppTrack(id: "2", title: "Genesis", artist: "Justice", album: "Cross", albumArtist: "", genre: "Electronic", year: 2007, trackNumber: 1, rating: 80, playCount: 0, localFileURL: nil)

        let plan1 = MusicAppBridge.planPlaylistSync(musicTracks: [m1, m2], existingIPodTracks: [existingIPodTrack], existingPlaylist: nil)
        XCTAssertEqual(plan1.existingTrackIDByOffset, [0: 101])
        XCTAssertEqual(plan1.missingOffsets, [1])
        XCTAssertTrue(plan1.needsOrderUpdate)

        let matchingPL = IPodPlaylist(id: 99, name: "Electro", isMaster: false, isSmart: false, trackIDs: [101])
        let planUpToDate = MusicAppBridge.planPlaylistSync(musicTracks: [m1], existingIPodTracks: [existingIPodTrack], existingPlaylist: matchingPL)
        XCTAssertTrue(planUpToDate.missingOffsets.isEmpty)
        XCTAssertFalse(planUpToDate.needsOrderUpdate)

        // On-device FoundationModels output parsers (pipe format + markdown/numbered fallback)
        let rawRecs = """
        PICK | Air | Moon Safari | Lush French electronic grooves that stay warm and playful
        2. Justice - Cross: Punchy French electro-house energy that is never boring
        """
        let parsedRecs = IntelligenceBridge.parseRecommendationLines(rawRecs)
        XCTAssertEqual(parsedRecs.count, 2)
        XCTAssertEqual(parsedRecs[0].artist, "Air")
        XCTAssertEqual(parsedRecs[0].title, "Moon Safari")
        XCTAssertEqual(parsedRecs[1].artist, "Justice")
        XCTAssertEqual(parsedRecs[1].title, "Cross")

        let rawPlaylist = """
        PLAYLIST_NAME: Midnight French Touch
        TRACK_IDS: 101, 108, 112
        """
        let curated = IntelligenceBridge.parseCuratedPlaylistOutput(rawPlaylist, fallbackName: "Mix")
        XCTAssertEqual(curated.name, "Midnight French Touch")
        XCTAssertEqual(curated.trackIDs, [101, 108, 112])

        // Persistent Transfer Queue round-trip & interrupted-job recovery
        let tempQueueFile = FileManager.default.temporaryDirectory.appendingPathComponent("gd-queue-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempQueueFile) }
        let u1 = URL(string: "https://music.apple.com/us/album/discovery/697194953")!
        let u2 = URL(string: "https://music.apple.com/us/album/moon-safari/697195000")!
        let j1 = Job(source: u1, customTitle: "Discovery", targetPlaylist: "AI Picks", state: "Downloading", progress: 0.45)
        let j2 = Job(source: u2, customTitle: "Moon Safari", targetPlaylist: "AI Picks", state: "Completed", progress: 1.0, convertedFiles: [URL(fileURLWithPath: "/tmp/01.m4a")], pushedToIPod: false)
        TransferQueueStore.save([j1, j2], to: tempQueueFile)
        let restored = TransferQueueStore.load(from: tempQueueFile)
        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(restored[0].state, "Waiting")
        XCTAssertEqual(restored[0].progress, nil)
        XCTAssertEqual(restored[0].targetPlaylist, "AI Picks")
        XCTAssertEqual(restored[1].state, "Completed")
        XCTAssertFalse(restored[1].pushedToIPod)

        // Canonical Apple Music catalog key matching across storefronts & URL formats
        XCTAssertEqual(Gamdl.canonicalCatalogKey(for: URL(string: "https://music.apple.com/de/album/discovery/697194953")!), "album-697194953")
        XCTAssertEqual(Gamdl.canonicalCatalogKey(for: URL(string: "https://music.apple.com/us/album/697194953")!), "album-697194953")
        XCTAssertEqual(Gamdl.canonicalCatalogKey(for: URL(string: "https://music.apple.com/us/album/discovery/697194953?i=697195787")!), "song-697195787")
        XCTAssertEqual(Gamdl.canonicalCatalogKey(for: URL(string: "https://music.apple.com/gb/song/one-more-time/697195787")!), "song-697195787")

        // Lossless two-way iPod <-> Music.app full library sync planner & ledger
        let nowDate = Date(timeIntervalSince1970: 1_750_000_000)
        let olderDate = Date(timeIntervalSince1970: 1_740_000_000)
        let nowMac = IPod.macTimestamp(from: nowDate)
        XCTAssertEqual(Int(IPod.date(fromMacTimestamp: nowMac)?.timeIntervalSince1970 ?? 0), 1_750_000_000)

        // Track 101: Previously synced at 2 plays / 4★; user played +3 on Click Wheel (2->5) AND +4 on iPhone (10->14), rated 5★ on Click Wheel
        let tSynced = IPodTrack(
            id: 101, title: "Veridis Quo", artist: "Daft Punk", album: "Discovery", albumArtist: "",
            genre: "Electronic", composer: "", filetypeDesc: "", ipodPath: "", fileURL: URL(fileURLWithPath: "/tmp/101.m4a"), fileExists: true,
            fileSize: 1000, durationMs: 344000, trackNumber: 11, totalTracks: 14, discNumber: 1, totalDiscs: 1,
            year: 2001, bitrateKbps: 800, sampleRate: 44100, playCount: 5, rating: 100, lastPlayedMac: nowMac, dateAddedMac: 0,
            skipCount: 2
        )
        // Track 102: Brand-new track on iPod (never in ledger, missing from Music.app) -> must be imported into Music.app
        let tMissingFromMusic = IPodTrack(
            id: 102, title: "Windswept Adan", artist: "Ichiko Aoba", album: "Windswept Adan", albumArtist: "",
            genre: "Folk", composer: "", filetypeDesc: "", ipodPath: "", fileURL: URL(fileURLWithPath: "/tmp/102.m4a"), fileExists: true,
            fileSize: 1000, durationMs: 240000, trackNumber: 1, totalTracks: 14, discNumber: 1, totalDiscs: 1,
            year: 2020, bitrateKbps: 800, sampleRate: 44100, playCount: 4, rating: 100, lastPlayedMac: nowMac, dateAddedMac: 0,
            skipCount: 1
        )
        // Track 103: Previously synced in ledger (had musicPersistentID "DEAD999"), now deleted from Music.app -> must be removed from iPod!
        let tDeletedInMusic = IPodTrack(
            id: 103, title: "Old Song", artist: "Old Artist", album: "Old Album", albumArtist: "",
            genre: "Pop", composer: "", filetypeDesc: "", ipodPath: "", fileURL: URL(fileURLWithPath: "/tmp/103.m4a"), fileExists: true,
            fileSize: 1000, durationMs: 180000, trackNumber: 1, totalTracks: 10, discNumber: 1, totalDiscs: 1,
            year: 2010, bitrateKbps: 800, sampleRate: 44100, playCount: 1, rating: 0, lastPlayedMac: 0, dateAddedMac: 0
        )

        var devLedger = MusicDeviceLedger()
        devLedger.tracksByKey[MusicDeviceLedger.key(for: 101)] = SyncedTrackBaseline(
            ipodTrackID: 101,
            dedupKey: MusicAppTrack.makeDedupKey(artist: "Daft Punk", album: "Discovery", title: "Veridis Quo"),
            musicPersistentID: "ABCD0001",
            ipodPlayCount: 2,
            ipodSkipCount: 1,
            ipodLastPlayedMac: IPod.macTimestamp(from: olderDate),
            ipodRating: 80
        )
        devLedger.tracksByKey[MusicDeviceLedger.key(for: 103)] = SyncedTrackBaseline(
            ipodTrackID: 103,
            dedupKey: MusicAppTrack.makeDedupKey(artist: "Old Artist", album: "Old Album", title: "Old Song"),
            musicPersistentID: "DEAD9999",
            ipodPlayCount: 1,
            ipodSkipCount: 0,
            ipodLastPlayedMac: 0,
            ipodRating: 0
        )

        let musicVeridis = MusicAppTrack(
            id: "ABCD0001", title: "Veridis Quo", artist: "Daft Punk", album: "Discovery", albumArtist: "",
            genre: "Electronic", year: 2001, trackNumber: 11, rating: 80, playCount: 14, localFileURL: nil,
            skipCount: 3, lastPlayedDate: olderDate
        )
        let otgPlaylist = IPodPlaylist(id: 501, name: "On-The-Go 1", isMaster: false, isSmart: false, trackIDs: [101, 102])

        let fullPlan = MusicAppBridge.planFullLibrarySync(
            ipodTracks: [tSynced, tMissingFromMusic, tDeletedInMusic],
            ipodPlaylists: [otgPlaylist],
            musicTracks: [musicVeridis],
            musicPlaylists: [],
            deviceLedger: devLedger
        )

        // 1) Deleted in Music.app -> removed from iPod
        XCTAssertEqual(fullPlan.tracksToDeleteFromIPod.map(\.id), [103])
        // 2) Missing from Music.app -> imported with initial plays, skips, 5★ favorited
        XCTAssertEqual(fullPlan.tracksToImportIntoMusicApp.count, 1)
        XCTAssertEqual(fullPlan.tracksToImportIntoMusicApp[0].track.id, 102)
        XCTAssertEqual(fullPlan.tracksToImportIntoMusicApp[0].initialPlayCount, 4)
        XCTAssertEqual(fullPlan.tracksToImportIntoMusicApp[0].initialSkipCount, 1)
        XCTAssertTrue(fullPlan.tracksToImportIntoMusicApp[0].markFavorited)
        // 3) Additive Click Wheel +3 plays (14 + 3 = 17) & +1 skip (3 + 1 = 4) & 5★ rating + Favorited
        XCTAssertEqual(fullPlan.musicAppMutations.count, 1)
        XCTAssertEqual(fullPlan.musicAppMutations[0].newPlayCount, 17)
        XCTAssertEqual(fullPlan.musicAppMutations[0].newSkipCount, 4)
        XCTAssertEqual(fullPlan.musicAppMutations[0].newRating, 100)
        XCTAssertTrue(fullPlan.musicAppMutations[0].markFavorited)
        // 4) Converged plays (17) & skips (4) also patch back onto iPod
        XCTAssertEqual(fullPlan.ipodTelemetryPatches[101]?.playCount, 17)
        XCTAssertEqual(fullPlan.ipodTelemetryPatches[101]?.skipCount, 4)
        // 5) On-The-Go playlist mirrored to Music.app (excluding deleted track 103)
        XCTAssertEqual(fullPlan.playlistsToMirrorToMusicApp.count, 1)
        XCTAssertEqual(fullPlan.playlistsToMirrorToMusicApp[0].name, "On-The-Go 1")
        XCTAssertEqual(fullPlan.playlistsToMirrorToMusicApp[0].orderedIPodTrackIDs, [101, 102])

        // Guard: empty Music.app library must NEVER delete offline tracks from iPod
        let emptyGuardPlan = MusicAppBridge.planFullLibrarySync(
            ipodTracks: [tDeletedInMusic],
            ipodPlaylists: [],
            musicTracks: [],
            musicPlaylists: [],
            deviceLedger: devLedger
        )
        XCTAssertTrue(emptyGuardPlan.tracksToDeleteFromIPod.isEmpty)

        // Idempotency: re-running immediately after convergence produces zero mutations
        var convergedDevLedger = MusicDeviceLedger()
        convergedDevLedger.tracksByKey[MusicDeviceLedger.key(for: 101)] = fullPlan.convergedBaselinesByTrackID[101]
        var convergedIPodTrack = tSynced
        convergedIPodTrack.playCount = 17
        convergedIPodTrack.skipCount = 4
        var convergedMusicTrack = musicVeridis
        convergedMusicTrack.playCount = 17
        convergedMusicTrack.skipCount = 4
        convergedMusicTrack.rating = 100
        convergedMusicTrack.lastPlayedDate = nowDate
        let idempotentPlan = MusicAppBridge.planFullLibrarySync(
            ipodTracks: [convergedIPodTrack],
            ipodPlaylists: [],
            musicTracks: [convergedMusicTrack],
            musicPlaylists: [],
            deviceLedger: convergedDevLedger
        )
        XCTAssertTrue(idempotentPlan.musicAppMutations.isEmpty)
        XCTAssertTrue(idempotentPlan.ipodTelemetryPatches.isEmpty)
        XCTAssertTrue(idempotentPlan.tracksToDeleteFromIPod.isEmpty)
        XCTAssertTrue(idempotentPlan.tracksToImportIntoMusicApp.isEmpty)

        // Ledger round-trip & purge on iPod-only offline removal
        let tempLedgerFile = FileManager.default.temporaryDirectory.appendingPathComponent("gd-ledger-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempLedgerFile) }
        let fakeVol = URL(fileURLWithPath: "/Volumes/TestIPod")
        var ledger = MusicSyncLedger()
        ledger.devices[MusicAppBridge.deviceKey(serialNumber: "SN123", volumeURL: fakeVol)] = devLedger
        ledger.save(to: tempLedgerFile)
        MusicAppBridge.purgeDeletedIPodTracksFromLedger(ids: [103], serialNumber: "SN123", volumeURL: fakeVol, ledgerURL: tempLedgerFile)
        let reloadedLedger = MusicSyncLedger.load(from: tempLedgerFile)
        let reloadedDev = reloadedLedger.devices["sn:SN123"]
        XCTAssertTrue(reloadedDev?.tracksByKey[MusicDeviceLedger.key(for: 101)] != nil)
        XCTAssertTrue(reloadedDev?.tracksByKey[MusicDeviceLedger.key(for: 103)] == nil)

        // Progress clamping edge cases
        XCTAssertEqual(MusicBridgeProgress.clampedFraction(completed: 0, total: 10), 0.0)
        XCTAssertEqual(MusicBridgeProgress.clampedFraction(completed: 5, total: 10), 0.5)
        XCTAssertEqual(MusicBridgeProgress.clampedFraction(completed: 12, total: 10), 1.0)
        XCTAssertEqual(MusicBridgeProgress.clampedFraction(completed: -1, total: 10), 0.0)
        XCTAssertEqual(MusicBridgeProgress.clampedFraction(completed: 0, total: 0), 1.0)

        // Track number prefix stripping & local archive index (NFC/NFD + DRM skipping)
        XCTAssertEqual(MusicAppBridge.stripTrackNumberPrefix("01-02 Song"), "Song")
        XCTAssertEqual(MusicAppBridge.stripTrackNumberPrefix("01 Зі смертю під вінець"), "Зі смертю під вінець")
        XCTAssertEqual(MusicAppBridge.stripTrackNumberPrefix("1984"), "1984")
        XCTAssertEqual(MusicAppBridge.stripTrackNumberPrefix("21 Guns"), "Guns")

        let archiveRoot = FileManager.default.temporaryDirectory.appendingPathComponent("gd-archive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: archiveRoot) }
        let fm = FileManager.default

        let sashaDir = archiveRoot
            .appendingPathComponent("Sasha Boole", isDirectory: true)
            .appendingPathComponent("Зі смертю під вінець - Single".decomposedStringWithCanonicalMapping, isDirectory: true)
        let potoyDir = archiveRoot
            .appendingPathComponent("Artist X", isDirectory: true)
            .appendingPathComponent("Album X", isDirectory: true)
        let greenDir = archiveRoot
            .appendingPathComponent("Green Day", isDirectory: true)
            .appendingPathComponent("21st Century Breakdown", isDirectory: true)
        do {
            try fm.createDirectory(at: sashaDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: potoyDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: greenDir, withIntermediateDirectories: true)

            let sashaFile = sashaDir.appendingPathComponent("01 Зі смертю під вінець.m4a".decomposedStringWithCanonicalMapping)
            let potoyFile = potoyDir.appendingPathComponent("01-01 Потойбічний.m4a".decomposedStringWithCanonicalMapping)
            let greenRawFile = greenDir.appendingPathComponent("21 Guns.m4a")
            let greenPrefixedFile = greenDir.appendingPathComponent("01 21 Guns.m4a")
            let drmFile = potoyDir.appendingPathComponent("02 Protected.m4p")
            try Data("audio".utf8).write(to: sashaFile)
            try Data("audio".utf8).write(to: potoyFile)
            try Data("audio".utf8).write(to: greenRawFile)
            try Data("drm".utf8).write(to: drmFile)

            let archiveIdx = MusicAppBridge.indexLocalArchive(at: archiveRoot)
            let nfcSashaMatch = archiveIdx.match(
                artist: "Sasha Boole",
                albumArtist: "",
                album: "Зі смертю під вінець - Single".precomposedStringWithCanonicalMapping,
                title: "Зі смертю під вінець".precomposedStringWithCanonicalMapping
            )
            XCTAssertTrue(nfcSashaMatch != nil)
            XCTAssertEqual(nfcSashaMatch?.lastPathComponent.precomposedStringWithCanonicalMapping, "01 Зі смертю під вінець.m4a".precomposedStringWithCanonicalMapping)

            let nfcPotoyMatch = archiveIdx.match(
                artist: "Artist X",
                albumArtist: "",
                album: "Album X",
                title: "Потойбічний".precomposedStringWithCanonicalMapping
            )
            XCTAssertTrue(nfcPotoyMatch != nil)
            XCTAssertEqual(nfcPotoyMatch?.lastPathComponent.precomposedStringWithCanonicalMapping, "01-01 Потойбічний.m4a".precomposedStringWithCanonicalMapping)

            // Raw stem preserves numeric-leading titles like "21 Guns"
            XCTAssertTrue(archiveIdx.match(artist: "Green Day", albumArtist: "", album: "21st Century Breakdown", title: "21 Guns") != nil)
            // And prefixed "01 21 Guns.m4a" also matches
            try? fm.removeItem(at: greenRawFile)
            try Data("audio".utf8).write(to: greenPrefixedFile)
            let archiveIdx2 = MusicAppBridge.indexLocalArchive(at: archiveRoot)
            XCTAssertTrue(archiveIdx2.match(artist: "Green Day", albumArtist: "", album: "21st Century Breakdown", title: "21 Guns") != nil)

            // DRM-protected .m4p files are skipped
            XCTAssertTrue(archiveIdx.match(artist: "Artist X", albumArtist: "", album: "Album X", title: "Protected") == nil)

            // ensurePermanentMacAudioFile reuses existing %02d-%02d, %d-%02d, %02d, and NFD Cyrillic files (no duplicates)
            let srcDir = archiveRoot.appendingPathComponent("_src", isDirectory: true)
            try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
            let fakeSrc = srcDir.appendingPathComponent("src.m4a")
            try Data("new-audio".utf8).write(to: fakeSrc)

            let glueDir = archiveRoot.appendingPathComponent("Bicep/Isles", isDirectory: true)
            try fm.createDirectory(at: glueDir, withIntermediateDirectories: true)
            let glueFile = glueDir.appendingPathComponent("01-02 Glue.m4a")
            try Data("existing-glue".utf8).write(to: glueFile)

            let glueTrack = IPodTrack(
                id: 201, title: "Glue", artist: "Bicep", album: "Isles", albumArtist: "Bicep",
                genre: "Electronic", composer: "", filetypeDesc: "", ipodPath: "", fileURL: fakeSrc, fileExists: true,
                fileSize: 9, durationMs: 240000, trackNumber: 2, totalTracks: 10, discNumber: 1, totalDiscs: 1,
                year: 2021, bitrateKbps: 800, sampleRate: 44100, playCount: 0, rating: 0, lastPlayedMac: 0, dateAddedMac: 0
            )
            let reusedGlue = try MusicAppBridge.ensurePermanentMacAudioFile(for: glueTrack, archiveRoot: archiveRoot)
            XCTAssertEqual(reusedGlue?.lastPathComponent, "01-02 Glue.m4a")
            let glueContents = try fm.contentsOfDirectory(atPath: glueDir.path)
            XCTAssertEqual(glueContents.count, 1)

            // Single-digit disc prefix "1-02 Title.m4a"
            let rawDiscDir = archiveRoot.appendingPathComponent("Artist D/Album D", isDirectory: true)
            try fm.createDirectory(at: rawDiscDir, withIntermediateDirectories: true)
            let rawDiscFile = rawDiscDir.appendingPathComponent("1-02 Track D.m4a")
            try Data("existing-d".utf8).write(to: rawDiscFile)
            let rawDiscTrack = IPodTrack(
                id: 202, title: "Track D", artist: "Artist D", album: "Album D", albumArtist: "Artist D",
                genre: "", composer: "", filetypeDesc: "", ipodPath: "", fileURL: fakeSrc, fileExists: true,
                fileSize: 9, durationMs: 180000, trackNumber: 2, totalTracks: 10, discNumber: 1, totalDiscs: 2,
                year: 2020, bitrateKbps: 800, sampleRate: 44100, playCount: 0, rating: 0, lastPlayedMac: 0, dateAddedMac: 0
            )
            let reusedRawDisc = try MusicAppBridge.ensurePermanentMacAudioFile(for: rawDiscTrack, archiveRoot: archiveRoot)
            XCTAssertEqual(reusedRawDisc?.lastPathComponent, "1-02 Track D.m4a")
            XCTAssertEqual((try fm.contentsOfDirectory(atPath: rawDiscDir.path)).count, 1)

            // Track-only "02 Track T.m4a"
            let trackOnlyDir = archiveRoot.appendingPathComponent("Artist T/Album T", isDirectory: true)
            try fm.createDirectory(at: trackOnlyDir, withIntermediateDirectories: true)
            let trackOnlyFile = trackOnlyDir.appendingPathComponent("02 Track T.m4a")
            try Data("existing-t".utf8).write(to: trackOnlyFile)
            let trackOnly = IPodTrack(
                id: 203, title: "Track T", artist: "Artist T", album: "Album T", albumArtist: "Artist T",
                genre: "", composer: "", filetypeDesc: "", ipodPath: "", fileURL: fakeSrc, fileExists: true,
                fileSize: 9, durationMs: 180000, trackNumber: 2, totalTracks: 10, discNumber: 1, totalDiscs: 1,
                year: 2020, bitrateKbps: 800, sampleRate: 44100, playCount: 0, rating: 0, lastPlayedMac: 0, dateAddedMac: 0
            )
            let reusedTrackOnly = try MusicAppBridge.ensurePermanentMacAudioFile(for: trackOnly, archiveRoot: archiveRoot)
            XCTAssertEqual(reusedTrackOnly?.lastPathComponent, "02 Track T.m4a")
            XCTAssertEqual((try fm.contentsOfDirectory(atPath: trackOnlyDir.path)).count, 1)

            // NFD Cyrillic reuse
            let sashaTrack = IPodTrack(
                id: 204, title: "Зі смертю під вінець".precomposedStringWithCanonicalMapping,
                artist: "Sasha Boole", album: "Зі смертю під вінець - Single".precomposedStringWithCanonicalMapping,
                albumArtist: "Sasha Boole", genre: "", composer: "", filetypeDesc: "", ipodPath: "",
                fileURL: fakeSrc, fileExists: true, fileSize: 9, durationMs: 180000,
                trackNumber: 1, totalTracks: 1, discNumber: 1, totalDiscs: 1,
                year: 2022, bitrateKbps: 800, sampleRate: 44100, playCount: 0, rating: 0, lastPlayedMac: 0, dateAddedMac: 0
            )
            let reusedSasha = try MusicAppBridge.ensurePermanentMacAudioFile(for: sashaTrack, archiveRoot: archiveRoot)
            XCTAssertEqual(reusedSasha?.lastPathComponent.precomposedStringWithCanonicalMapping, "01 Зі смертю під вінець.m4a".precomposedStringWithCanonicalMapping)
            XCTAssertEqual((try fm.contentsOfDirectory(atPath: sashaDir.path)).count, 1)

            // Fresh copy writes zero-padded "01-03 Fresh Song.m4a" and second call reuses it with zero duplicates
            let freshTrack = IPodTrack(
                id: 205, title: "Fresh Song", artist: "New Artist", album: "New Album", albumArtist: "New Artist",
                genre: "", composer: "", filetypeDesc: "", ipodPath: "", fileURL: fakeSrc, fileExists: true,
                fileSize: 9, durationMs: 180000, trackNumber: 3, totalTracks: 10, discNumber: 1, totalDiscs: 1,
                year: 2025, bitrateKbps: 800, sampleRate: 44100, playCount: 0, rating: 0, lastPlayedMac: 0, dateAddedMac: 0
            )
            let copiedFresh = try MusicAppBridge.ensurePermanentMacAudioFile(for: freshTrack, archiveRoot: archiveRoot)
            XCTAssertEqual(copiedFresh?.lastPathComponent, "01-03 Fresh Song.m4a")
            let copiedFreshAgain = try MusicAppBridge.ensurePermanentMacAudioFile(for: freshTrack, archiveRoot: archiveRoot)
            XCTAssertEqual(copiedFreshAgain?.lastPathComponent, "01-03 Fresh Song.m4a")
            XCTAssertEqual((try fm.contentsOfDirectory(atPath: archiveRoot.appendingPathComponent("New Artist/New Album").path)).count, 1)

            // planPlaylistSync: partial, order-only, and already-synced states
            let mTrack1 = MusicAppTrack(
                id: "M1", title: "Glue", artist: "Bicep", album: "Isles", albumArtist: "Bicep",
                genre: "", year: 2021, trackNumber: 2, rating: 0, playCount: 0, localFileURL: glueFile
            )
            let mTrack2 = MusicAppTrack(
                id: "M2", title: "Fresh Song", artist: "New Artist", album: "New Album", albumArtist: "New Artist",
                genre: "", year: 2025, trackNumber: 3, rating: 0, playCount: 0, localFileURL: copiedFresh
            )
            let mTrack3 = MusicAppTrack(
                id: "M3", title: "Cloud Only", artist: "Other", album: "Other Album", albumArtist: "",
                genre: "", year: 2024, trackNumber: 1, rating: 0, playCount: 0, localFileURL: nil
            )

            let partialPlan = MusicAppBridge.planPlaylistSync(
                musicTracks: [mTrack1, mTrack2, mTrack3],
                existingIPodTracks: [glueTrack],
                existingPlaylist: nil
            )
            XCTAssertEqual(partialPlan.existingTrackIDByOffset[0], 201)
            XCTAssertEqual(partialPlan.missingOffsets, [1, 2])
            XCTAssertTrue(partialPlan.needsOrderUpdate)

            let wrongOrderPL = IPodPlaylist(id: 901, name: "Sync Test", isMaster: false, isSmart: false, trackIDs: [205, 201])
            let orderOnlyPlan = MusicAppBridge.planPlaylistSync(
                musicTracks: [mTrack1, mTrack2],
                existingIPodTracks: [glueTrack, freshTrack],
                existingPlaylist: wrongOrderPL
            )
            XCTAssertTrue(orderOnlyPlan.missingOffsets.isEmpty)
            XCTAssertTrue(orderOnlyPlan.needsOrderUpdate)

            let syncedPL = IPodPlaylist(id: 901, name: "Sync Test", isMaster: false, isSmart: false, trackIDs: [201, 205])
            let syncedPlan = MusicAppBridge.planPlaylistSync(
                musicTracks: [mTrack1, mTrack2],
                existingIPodTracks: [glueTrack, freshTrack],
                existingPlaylist: syncedPL
            )
            XCTAssertTrue(syncedPlan.missingOffsets.isEmpty)
            XCTAssertTrue(!syncedPlan.needsOrderUpdate)

            // ClickWheelStorage legacy migration & archive root preservation
            let mockAppSupport = archiveRoot.appendingPathComponent("_appSupport", isDirectory: true)
            let legacyDir = mockAppSupport.appendingPathComponent("GrooveDock", isDirectory: true)
            try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
            let legacyLedger = legacyDir.appendingPathComponent("music-sync-ledger.json")
            try Data("{\"devices\":{}}".utf8).write(to: legacyLedger)

            let migratedURL = ClickWheelStorage.migrateLegacyFileIfNeeded(named: "music-sync-ledger.json", baseAppSupport: mockAppSupport)
            XCTAssertEqual(migratedURL.deletingLastPathComponent().lastPathComponent, "ClickWheel")
            XCTAssertTrue(fm.fileExists(atPath: migratedURL.path))
            XCTAssertEqual(try Data(contentsOf: migratedURL), Data("{\"devices\":{}}".utf8))
            // Second call must NOT overwrite existing ClickWheel file
            try Data("{\"devices\":{\"sn:NEW\":{\"tracksByKey\":{}}}}".utf8).write(to: migratedURL)
            let migratedAgain = ClickWheelStorage.migrateLegacyFileIfNeeded(named: "music-sync-ledger.json", baseAppSupport: mockAppSupport)
            XCTAssertEqual(try String(contentsOf: migratedAgain, encoding: .utf8), "{\"devices\":{\"sn:NEW\":{\"tracksByKey\":{}}}}")

            // defaultMusicArchiveRoot preserves ~/Music/GrooveDock if present, uses ~/Music/ClickWheel otherwise
            let cleanHome = archiveRoot.appendingPathComponent("_cleanHome", isDirectory: true)
            let legacyHome = archiveRoot.appendingPathComponent("_legacyHome", isDirectory: true)
            try fm.createDirectory(at: legacyHome.appendingPathComponent("Music/GrooveDock"), withIntermediateDirectories: true)
            XCTAssertEqual(
                ClickWheelStorage.defaultMusicArchiveRoot(home: cleanHome, savedOutputPath: nil).lastPathComponent,
                "ClickWheel"
            )
            XCTAssertEqual(
                ClickWheelStorage.defaultMusicArchiveRoot(home: legacyHome, savedOutputPath: nil).lastPathComponent,
                "GrooveDock"
            )

            // IPod.listSnapshots recognizes legacy iTunesDB.groovedock.bak
            let legacyIPod = archiveRoot.appendingPathComponent("_legacyIPod", isDirectory: true)
            let legacyITunes = legacyIPod.appendingPathComponent("iPod_Control/iTunes", isDirectory: true)
            try fm.createDirectory(at: legacyITunes, withIntermediateDirectories: true)
            try Data("mhbd".utf8).write(to: legacyITunes.appendingPathComponent("iTunesDB.groovedock.bak"))
            let legacySnaps = IPod.listSnapshots(on: legacyIPod)
            XCTAssertEqual(legacySnaps.count, 1)
            XCTAssertEqual(legacySnaps[0].url.lastPathComponent, "iTunesDB.groovedock.bak")

            // Updater: version comparison, URL allowlist, self-replace checks, manifest round-trip & Ed25519 verification
            XCTAssertTrue(Updater.isNewer(remoteVersion: "1.3.0", remoteBuild: 4, currentVersion: "1.2.0", currentBuild: 3))
            XCTAssertTrue(Updater.isNewer(remoteVersion: "1.10.0", remoteBuild: 1, currentVersion: "1.9.0", currentBuild: 99))
            XCTAssertTrue(Updater.isNewer(remoteVersion: "v1.2.0", remoteBuild: 4, currentVersion: "1.2.0", currentBuild: 3))
            XCTAssertTrue(!Updater.isNewer(remoteVersion: "1.2.0", remoteBuild: 3, currentVersion: "1.2.0", currentBuild: 3))
            XCTAssertTrue(!Updater.isNewer(remoteVersion: "1.1.9", remoteBuild: 99, currentVersion: "1.2.0", currentBuild: 3))

            XCTAssertTrue(Updater.isAllowedDownloadURL(try XCTUnwrap(URL(string: "https://github.com/oleksiikutuzov/ClickWheel/releases/download/v1.3.0/ClickWheel-macOS-arm64.zip"))))
            XCTAssertTrue(Updater.isAllowedDownloadURL(try XCTUnwrap(URL(string: "https://objects.githubusercontent.com/github-production-release-asset-2e65be/example"))))
            XCTAssertTrue(Updater.isAllowedDownloadURL(try XCTUnwrap(URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/example"))))
            XCTAssertTrue(Updater.isAllowedDownloadURL(try XCTUnwrap(URL(string: "https://github-releases.githubusercontent.com/example/asset"))))
            XCTAssertTrue(!Updater.isAllowedDownloadURL(try XCTUnwrap(URL(string: "http://github.com/oleksiikutuzov/ClickWheel/releases/download/v1.3.0/ClickWheel.zip"))))
            XCTAssertTrue(!Updater.isAllowedDownloadURL(try XCTUnwrap(URL(string: "https://github.com/attacker/ClickWheel/releases/download/v1.3.0/ClickWheel.zip"))))
            XCTAssertTrue(!Updater.isAllowedDownloadURL(try XCTUnwrap(URL(string: "https://evil.example/ClickWheel.zip"))))

            XCTAssertTrue(!Updater.canSelfReplace(bundleURL: URL(fileURLWithPath: "/private/var/folders/xx/T/AppTranslocation/123/d/ClickWheel.app")))
            XCTAssertTrue(!Updater.canSelfReplace(bundleURL: archiveRoot.appendingPathComponent("NotAnApp")))
            let fakeWritableApp = archiveRoot.appendingPathComponent("ClickWheel.app")
            XCTAssertTrue(Updater.canSelfReplace(bundleURL: fakeWritableApp))

            let fakeZip = archiveRoot.appendingPathComponent("ClickWheel-test.zip")
            try Data("fake-zip-payload-v1.3.0".utf8).write(to: fakeZip)
            let hash = try Updater.sha256Hex(of: fakeZip)
            let privKey = Curve25519.Signing.PrivateKey()
            let pubKeyB64 = privKey.publicKey.rawRepresentation.base64EncodedString()
            let otherPubB64 = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()

            var manifest = UpdateManifest(
                version: "1.3.0",
                build: 4,
                downloadURL: "https://github.com/oleksiikutuzov/ClickWheel/releases/download/v1.3.0/ClickWheel-macOS-arm64.zip",
                releaseNotesURL: "https://github.com/oleksiikutuzov/ClickWheel/releases/tag/v1.3.0",
                sha256: hash,
                signature: nil
            )
            let sig = try privKey.signature(for: Data(manifest.canonicalPayload.utf8)).base64EncodedString()
            manifest.signature = sig

            // JSON round-trip
            let encodedManifest = try JSONEncoder().encode(manifest)
            let decodedManifest = try JSONDecoder().decode(UpdateManifest.self, from: encodedManifest)
            XCTAssertEqual(decodedManifest, manifest)

            // Valid archive + valid signature passes
            try Updater.verifyUpdateArchive(at: fakeZip, manifest: decodedManifest, publicKeyBase64: pubKeyB64)
            // Unsigned check (when no publicKeyBase64 configured) still validates SHA-256
            try Updater.verifyUpdateArchive(at: fakeZip, manifest: decodedManifest, publicKeyBase64: "")

            // Missing signature fails when publicKeyBase64 is set
            var unsignedManifest = decodedManifest
            unsignedManifest.signature = nil
            var threwMissingSig = false
            do { try Updater.verifyUpdateArchive(at: fakeZip, manifest: unsignedManifest, publicKeyBase64: pubKeyB64) } catch { threwMissingSig = true }
            XCTAssertTrue(threwMissingSig)

            // Wrong public key fails
            var threwWrongKey = false
            do { try Updater.verifyUpdateArchive(at: fakeZip, manifest: decodedManifest, publicKeyBase64: otherPubB64) } catch { threwWrongKey = true }
            XCTAssertTrue(threwWrongKey)

            // Tampered version fails signature verification
            var tamperedVersion = decodedManifest
            tamperedVersion.version = "9.9.9"
            var threwTamperedVersion = false
            do { try Updater.verifyUpdateArchive(at: fakeZip, manifest: tamperedVersion, publicKeyBase64: pubKeyB64) } catch { threwTamperedVersion = true }
            XCTAssertTrue(threwTamperedVersion)

            // Tampered archive bytes fails SHA-256 check
            try Data("corrupted-bytes".utf8).write(to: fakeZip)
            var threwBadHash = false
            do { try Updater.verifyUpdateArchive(at: fakeZip, manifest: decodedManifest, publicKeyBase64: pubKeyB64) } catch { threwBadHash = true }
            XCTAssertTrue(threwBadHash)

            // Embedded publicKeyBase64, when configured, must be a valid 32-byte Ed25519 key
            if !Updater.publicKeyBase64.isEmpty {
                let raw = try XCTUnwrap(Data(base64Encoded: Updater.publicKeyBase64))
                XCTAssertEqual(raw.count, 32)
                _ = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
            }
        } catch {
            fatalError("Archive index test failed: \(error)")
        }
    }

    func testSnapshotManagementAndPruning() throws {
        let fm = FileManager.default
        let fakeIPod = fm.temporaryDirectory.appendingPathComponent("cw-snap-\(UUID().uuidString)")
        let itunesDir = fakeIPod.appendingPathComponent("iPod_Control/iTunes")
        try fm.createDirectory(at: itunesDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: fakeIPod) }

        var dbData = Data("mhbd".utf8)
        dbData.append(Data(repeating: 0, count: 64))
        try dbData.write(to: itunesDir.appendingPathComponent("iTunesDB"))
        let initialURL = itunesDir.appendingPathComponent("iTunesDB.clickwheel.bak")
        try dbData.write(to: initialURL)

        // Before Backups/ exists, backupsDirectoryURL points to iTunes/
        let beforeDir = try XCTUnwrap(IPod.backupsDirectoryURL(on: fakeIPod))
        XCTAssertEqual(beforeDir.standardizedFileURL.resolvingSymlinksInPath().path, itunesDir.standardizedFileURL.resolvingSymlinksInPath().path)

        let backupsDir = itunesDir.appendingPathComponent("Backups")
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        let afterDir = try XCTUnwrap(IPod.backupsDirectoryURL(on: fakeIPod))
        XCTAssertEqual(afterDir.standardizedFileURL.resolvingSymlinksInPath().path, backupsDir.standardizedFileURL.resolvingSymlinksInPath().path)

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        func writeBak(_ name: String, offset: TimeInterval) throws -> URL {
            let url = backupsDir.appendingPathComponent(name)
            try dbData.write(to: url)
            try fm.setAttributes([.modificationDate: base.addingTimeInterval(offset)], ofItemAtPath: url.path)
            return url
        }

        let auto1 = try writeBak("iTunesDB-2026-01-01-000001-pre-repair.bak", offset: 1)
        let auto2 = try writeBak("iTunesDB-2026-01-01-000002-pre-restore.bak", offset: 2)
        let auto3 = try writeBak("iTunesDB-2026-01-01-000003-auto.bak", offset: 3)
        let auto4 = try writeBak("iTunesDB-2026-01-01-000004-pre-sync.bak", offset: 4)
        let auto5 = try writeBak("iTunesDB-2026-01-01-000005-pre-delete.bak", offset: 5)
        let manual1 = try writeBak("iTunesDB-2026-01-01-000000-snapshot.bak", offset: 0)
        let manual2 = try writeBak("iTunesDB-2026-01-01-000006-snapshot.bak", offset: 6)

        // Prune to keep newest 3 automatic backups (auto, pre-sync, pre-delete, pre-repair, pre-restore)
        let pruned = IPod.pruneAutomaticSnapshots(in: backupsDir, keepNewest: 3)
        XCTAssertEqual(pruned, 2)
        XCTAssertFalse(fm.fileExists(atPath: auto1.path))
        XCTAssertFalse(fm.fileExists(atPath: auto2.path))
        XCTAssertTrue(fm.fileExists(atPath: auto3.path))
        XCTAssertTrue(fm.fileExists(atPath: auto4.path))
        XCTAssertTrue(fm.fileExists(atPath: auto5.path))
        XCTAssertTrue(fm.fileExists(atPath: manual1.path))
        XCTAssertTrue(fm.fileExists(atPath: manual2.path))
        XCTAssertTrue(fm.fileExists(atPath: initialURL.path))

        // Delete manual snapshot succeeds
        let manualSnap = IPodBackupSnapshot(name: "manual1", url: manual1, date: base, sizeBytes: Int64(dbData.count))
        XCTAssertFalse(manualSnap.isInitialBackup)
        XCTAssertFalse(manualSnap.isAutomaticBackup)
        try IPod.deleteSnapshot(manualSnap, on: fakeIPod)
        XCTAssertFalse(fm.fileExists(atPath: manual1.path))

        // Initial Automatic Backup is protected
        let initialSnap = IPodBackupSnapshot(name: "Initial Automatic Backup", url: initialURL, date: base, sizeBytes: Int64(dbData.count))
        XCTAssertTrue(initialSnap.isInitialBackup)
        var threwInitial = false
        do { try IPod.deleteSnapshot(initialSnap, on: fakeIPod) } catch { threwInitial = true }
        XCTAssertTrue(threwInitial)
        XCTAssertTrue(fm.fileExists(atPath: initialURL.path))

        // File outside Backups/ is rejected
        let rogueURL = itunesDir.appendingPathComponent("rogue.bak")
        try dbData.write(to: rogueURL)
        let rogueSnap = IPodBackupSnapshot(name: "rogue", url: rogueURL, date: base, sizeBytes: Int64(dbData.count))
        var threwOutside = false
        do { try IPod.deleteSnapshot(rogueSnap, on: fakeIPod) } catch { threwOutside = true }
        XCTAssertTrue(threwOutside)
        XCTAssertTrue(fm.fileExists(atPath: rogueURL.path))

        // Daily-on-change & deduplicated snapshot tests in a clean mock volume
        let autoIPod = fm.temporaryDirectory.appendingPathComponent("cw-auto-\(UUID().uuidString)")
        let autoITunes = autoIPod.appendingPathComponent("iPod_Control/iTunes")
        try fm.createDirectory(at: autoITunes, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: autoIPod) }

        let autoDBURL = autoITunes.appendingPathComponent("iTunesDB")
        let autoInitialURL = autoITunes.appendingPathComponent("iTunesDB.clickwheel.bak")
        try dbData.write(to: autoDBURL)
        try dbData.write(to: autoInitialURL)
        try fm.setAttributes([.modificationDate: base], ofItemAtPath: autoInitialURL.path)

        // Byte-identical DB skips createSnapshotIfChanged
        let skippedSame = try IPod.createSnapshotIfChanged(on: autoIPod, label: "pre-sync", now: base.addingTimeInterval(3600))
        XCTAssertTrue(skippedSame == nil)

        // Modify DB bytes
        var changedDB = dbData
        changedDB[20] = 42
        try changedDB.write(to: autoDBURL)

        // Too soon (<24h): ensureDailyAutoSnapshot skips even when DB changed
        let skippedSoon = IPod.ensureDailyAutoSnapshot(on: autoIPod, now: base.addingTimeInterval(3600))
        XCTAssertTrue(skippedSoon == nil)

        // After 25h with changed DB: creates *-auto.bak
        let dailySnap = try XCTUnwrap(IPod.ensureDailyAutoSnapshot(on: autoIPod, now: base.addingTimeInterval(25 * 3600)))
        XCTAssertTrue(dailySnap.isAutomaticBackup)
        XCTAssertTrue(dailySnap.name.hasSuffix("-auto.bak"))

        // After another 25h with UNCHANGED DB: skips
        let skippedUnchanged = IPod.ensureDailyAutoSnapshot(on: autoIPod, now: base.addingTimeInterval(50 * 3600))
        XCTAssertTrue(skippedUnchanged == nil)

        // Explicit createSnapshotIfChanged after change creates pre-sync snapshot
        var changedDB2 = changedDB
        changedDB2[21] = 99
        try changedDB2.write(to: autoDBURL)
        let preSyncSnap = try XCTUnwrap(IPod.createSnapshotIfChanged(on: autoIPod, label: "pre-sync", now: base.addingTimeInterval(51 * 3600)))
        XCTAssertTrue(preSyncSnap.isAutomaticBackup)
        XCTAssertTrue(preSyncSnap.name.hasSuffix("-pre-sync.bak"))

        // Live deviceInfo capacity & audioBytes reflect newly written files without URL cache staleness
        let infoBefore = IPod.deviceInfo(for: autoIPod)
        XCTAssertTrue(infoBefore.totalBytes > 0)
        XCTAssertTrue(infoBefore.freeBytes > 0)
        let f00Dir = autoIPod.appendingPathComponent("iPod_Control/Music/F00")
        try fm.createDirectory(at: f00Dir, withIntermediateDirectories: true)
        let audioPayload = Data(repeating: 7, count: 4096)
        try audioPayload.write(to: f00Dir.appendingPathComponent("ABCD.m4a"))
        let infoAfter = IPod.deviceInfo(for: autoIPod)
        XCTAssertEqual(infoAfter.audioBytes, infoBefore.audioBytes + Int64(audioPayload.count))
    }

    func testTelemetryPayloadAndPrivacy() throws {
        let suiteName = "test.clickwheel.telemetry.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Opt-out and environment guards
        XCTAssertTrue(Telemetry.isEnabled(defaults: defaults, environment: [:]))
        XCTAssertFalse(Telemetry.isEnabled(defaults: defaults, environment: ["DO_NOT_TRACK": "1"]))
        XCTAssertFalse(Telemetry.isEnabled(defaults: defaults, environment: ["CLICKWHEEL_DISABLE_TELEMETRY": "1"]))
        defaults.set(false, forKey: Telemetry.enabledDefaultsKey)
        XCTAssertFalse(Telemetry.isEnabled(defaults: defaults, environment: [:]))
        defaults.set(true, forKey: Telemetry.enabledDefaultsKey)
        XCTAssertTrue(Telemetry.isEnabled(defaults: defaults, environment: [:]))

        // Anonymous hashed install ID is stable, 64-char lowercase hex, and never raw UUID
        let user1 = Telemetry.anonymousClientUser(defaults: defaults)
        let user2 = Telemetry.anonymousClientUser(defaults: defaults)
        let rawUUID = try XCTUnwrap(defaults.string(forKey: Telemetry.installIDDefaultsKey))
        XCTAssertEqual(user1, user2)
        XCTAssertEqual(user1.count, 64)
        XCTAssertNotEqual(user1, rawUUID)
        XCTAssertTrue(user1.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) })

        // Coarse iPod model sanitization
        XCTAssertEqual(Telemetry.coarseIPodModel(from: " m9282 "), "M9282")
        XCTAssertEqual(Telemetry.coarseIPodModel(from: ""), "unknown")
        XCTAssertEqual(Telemetry.coarseIPodModel(from: "TOO_LONG_SERIAL_OR_MODEL_NAME"), "unknown")

        // Endpoint & flat TelemetryDeck v3 JSON array format
        XCTAssertEqual(Telemetry.ingestURL.absoluteString, "https://nom.telemetrydeck.com/v3/com.oleksiikutuzov/")
        let fixedDate = Date(timeIntervalSince1970: 1_766_361_600)
        let data = try Telemetry.encodeSignals(
            "TelemetryDeck.Session.started",
            parameters: ["model": "M9282", "custom key": "ok"],
            clientUser: user1,
            sessionID: "11111111-1111-1111-1111-111111111111",
            isTestMode: true,
            receivedAt: fixedDate
        )
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: String]])
        XCTAssertEqual(decoded.count, 1)
        let item = decoded[0]
        XCTAssertEqual(item["appID"], "062BC3A5-3652-4BE3-927D-5EC7C24E3F6C")
        XCTAssertEqual(item["type"], "TelemetryDeck.Session.started")
        XCTAssertEqual(item["clientUser"], user1)
        XCTAssertEqual(item["sessionID"], "11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(item["isTestMode"], "true")
        XCTAssertEqual(item["TelemetryDeck.Device.operatingSystem"], "macOS")
        XCTAssertEqual(item["model"], "M9282")
        XCTAssertEqual(item["custom_key"], "ok")
        XCTAssertTrue(item["receivedAt"] != nil)
    }

    func testPlaylistMirrorAppleScriptAndReporting() {
        let specs = [
            MirrorTrackSpec(ipodTrackID: 1, persistentIDHex: "AAAA111122223333", title: "Local Song", artist: "Artist A"),
            MirrorTrackSpec(ipodTrackID: 2, persistentIDHex: "BBBB444455556666", title: "Cloud Song", artist: "Artist B", sourcePlaylistName: "Hitster"),
            MirrorTrackSpec(ipodTrackID: 3, persistentIDHex: nil, title: "Fallback Song", artist: "Artist C")
        ]
        let script = MusicAppBridge.buildMirrorPlaylistAppleScript(name: "Vacation Mix", tracks: specs)

        // Guards empty and 1-track playlists before reading persistent IDs
        XCTAssertTrue(script.contains("if (count of tracks of targetPL) > 0 then"))
        XCTAssertTrue(script.contains("if class of rawIDs is list then"))
        // Avoids targeting smart playlists
        XCTAssertTrue(script.contains("if (smart of candidatePL) is false then"))
        // Includes source playlist hint and subscription playlists fallback
        XCTAssertTrue(script.contains("playlist \"Hitster\""))
        XCTAssertTrue(script.contains("repeat with sp in (subscription playlists)"))
        // Two-phase order-preserving repair while protecting user-added extra tracks
        XCTAssertTrue(script.contains("set resolvedTracks to {}"))
        XCTAssertTrue(script.contains("set hasExtraTracks to false"))
        XCTAssertTrue(script.contains("delete every track of targetPL"))
        // Preserves exact track order and includes fallback lookup + error reporting
        let idx1 = script.range(of: "AAAA111122223333")?.lowerBound
        let idx2 = script.range(of: "BBBB444455556666")?.lowerBound
        let idx3 = script.range(of: "Fallback Song")?.lowerBound
        XCTAssertTrue(idx1 != nil && idx2 != nil && idx3 != nil)
        XCTAssertTrue(idx1! < idx2! && idx2! < idx3!)
        XCTAssertTrue(script.contains("whose name is \"Fallback Song\" and artist is \"Artist C\""))
        XCTAssertTrue(script.contains("if resolvedPIDs does not contain actualPID then"))
        XCTAssertTrue(script.contains("on error errMsg number errNum"))
        XCTAssertTrue(script.contains("return \"OK\" & tab & addedCount & tab & existingCount & tab & failedCount & tab & firstErr"))

        // Parser accurately reports added/existing/failed + errors
        let okSummary = MusicAppBridge.parseMirrorPlaylistAppleScriptOutput(
            "OK\t30\t4\t0\t\n",
            name: "Vacation Mix",
            requestedTracks: 34
        )
        XCTAssertEqual(okSummary.addedTracks, 30)
        XCTAssertEqual(okSummary.alreadyPresentTracks, 4)
        XCTAssertEqual(okSummary.failedTracks, 0)
        XCTAssertTrue(okSummary.errors.isEmpty)

        let partialSummary = MusicAppBridge.parseMirrorPlaylistAppleScriptOutput(
            "OK\t28\t2\t2\tTrack not found in Music.app: Missing",
            name: "After Dark",
            requestedTracks: 34,
            preSkippedExisting: 1,
            unresolvedCount: 1
        )
        XCTAssertEqual(partialSummary.addedTracks, 28)
        XCTAssertEqual(partialSummary.alreadyPresentTracks, 3)
        XCTAssertEqual(partialSummary.failedTracks, 3)
        XCTAssertEqual(partialSummary.errors.count, 1)
        XCTAssertTrue(partialSummary.errors[0].contains("Missing"))

        // Malformed or empty response must never report silent success
        let badSummary = MusicAppBridge.parseMirrorPlaylistAppleScriptOutput(
            "",
            name: "Vacation Mix",
            requestedTracks: 34
        )
        XCTAssertEqual(badSummary.addedTracks, 0)
        XCTAssertEqual(badSummary.failedTracks, 34)
        XCTAssertEqual(badSummary.errors.count, 1)

        // Summary banner reports actual added tracks and failures honestly
        var report = MusicBridgeSyncReport()
        report.playlistsMirrored = 2
        report.playlistTracksAdded = 64
        XCTAssertTrue(report.summaryBanner.contains("2 playlists mirrored (+64 tracks)"))
        report.playlistTracksFailed = 3
        XCTAssertTrue(report.summaryBanner.contains("3 playlist tracks failed"))

        // Empty existing mirrored playlist is repaired on next sync, while populated playlist is skipped
        let track1 = IPodTrack(
            id: 1, title: "Song One", artist: "Artist A", album: "Alb", albumArtist: "Artist A",
            genre: "Pop", composer: "", filetypeDesc: "", ipodPath: ":iPod_Control:Music:F00:A.m4a",
            fileURL: nil, fileExists: true, fileSize: 1000, durationMs: 180000, trackNumber: 1,
            totalTracks: 1, discNumber: 1, totalDiscs: 1, year: 2025, bitrateKbps: 1000,
            sampleRate: 44100, playCount: 0, rating: 0, lastPlayedMac: 0, dateAddedMac: 0
        )
        let m1 = MusicAppTrack(
            id: "1111222233334444", title: "Song One", artist: "Artist A", album: "Alb",
            albumArtist: "Artist A", genre: "Pop", year: 2025, trackNumber: 1, rating: 0, playCount: 0, localFileURL: nil
        )
        let ipodPL = IPodPlaylist(id: 99, name: "Vacation Mix", isMaster: false, isSmart: false, trackIDs: [1])
        let emptyPL = MusicAppPlaylist(id: "PL1", name: "Vacation Mix", tracks: [])
        let repairPlan = MusicAppBridge.planFullLibrarySync(
            ipodTracks: [track1], ipodPlaylists: [ipodPL], musicTracks: [m1], musicPlaylists: [emptyPL], deviceLedger: MusicDeviceLedger()
        )
        XCTAssertEqual(repairPlan.playlistsToMirrorToMusicApp.count, 1)

        let fullPL = MusicAppPlaylist(id: "PL1", name: "Vacation Mix", tracks: [m1])
        let syncedPlan = MusicAppBridge.planFullLibrarySync(
            ipodTracks: [track1], ipodPlaylists: [ipodPL], musicTracks: [m1], musicPlaylists: [fullPL], deviceLedger: MusicDeviceLedger()
        )
        XCTAssertEqual(syncedPlan.playlistsToMirrorToMusicApp.count, 0)

        // Out-of-order mirrored playlist is queued for order repair
        let track2 = IPodTrack(
            id: 2, title: "Song Two", artist: "Artist B", album: "Alb", albumArtist: "Artist B",
            genre: "Pop", composer: "", filetypeDesc: "", ipodPath: ":iPod_Control:Music:F00:B.m4a",
            fileURL: nil, fileExists: true, fileSize: 1000, durationMs: 180000, trackNumber: 2,
            totalTracks: 2, discNumber: 1, totalDiscs: 1, year: 2025, bitrateKbps: 1000,
            sampleRate: 44100, playCount: 0, rating: 0, lastPlayedMac: 0, dateAddedMac: 0
        )
        let m2 = MusicAppTrack(
            id: "5555666677778888", title: "Song Two", artist: "Artist B", album: "Alb",
            albumArtist: "Artist B", genre: "Pop", year: 2025, trackNumber: 2, rating: 0, playCount: 0, localFileURL: nil
        )
        let twoTrackPL = IPodPlaylist(id: 99, name: "Vacation Mix", isMaster: false, isSmart: false, trackIDs: [1, 2])
        let wrongOrderPL = MusicAppPlaylist(id: "PL1", name: "Vacation Mix", tracks: [m2, m1])
        let reorderPlan = MusicAppBridge.planFullLibrarySync(
            ipodTracks: [track1, track2], ipodPlaylists: [twoTrackPL], musicTracks: [m1, m2], musicPlaylists: [wrongOrderPL], deviceLedger: MusicDeviceLedger()
        )
        XCTAssertEqual(reorderPlan.playlistsToMirrorToMusicApp.count, 1)

        let rightOrderPL = MusicAppPlaylist(id: "PL1", name: "Vacation Mix", tracks: [m1, m2])
        let exactOrderPlan = MusicAppBridge.planFullLibrarySync(
            ipodTracks: [track1, track2], ipodPlaylists: [twoTrackPL], musicTracks: [m1, m2], musicPlaylists: [rightOrderPL], deviceLedger: MusicDeviceLedger()
        )
        XCTAssertEqual(exactOrderPlan.playlistsToMirrorToMusicApp.count, 0)
    }
}
