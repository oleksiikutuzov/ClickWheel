import Foundation
func XCTAssertEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "") { precondition(a == b, "Expected equal: \(a) vs \(b) \(message)") }
func XCTAssertNotEqual<T: Equatable>(_ a: T, _ b: T) { precondition(a != b) }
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
        print("PASS: conversion, iPod parameters, metadata, overwrite protection, cancellation, separate streams, safe paths, gamdl wrapper")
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
        let before = try Data(contentsOf: output)
        let duplicate = try await CommandRunner().run(ffmpeg, arguments)
        XCTAssertNotEqual(duplicate.status, 0)
        let after = try Data(contentsOf: output)
        XCTAssertEqual(after, before)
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
        let aacArgs = Gamdl.arguments(url: parsed[0], outputDir: dir, preset: .aac)
        XCTAssertTrue(aacArgs.contains("aac,aac-web"))

        XCTAssertTrue(Gamdl.errorMessage(stdout: "", stderr: "Error: Apple Account email requires an interactive terminal").contains("Gamdl Sign In"))
        let script = try Gamdl.authScript(executable: URL(fileURLWithPath: "/usr/local/bin/gamdl"), directory: dir)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: script.path))

        let ffmpeg = try XCTUnwrap(Conversion.discover("ffmpeg"))
        let mockGamdl = dir.appendingPathComponent("mock-gamdl")
        let mockBody = "#!/bin/zsh\n\"\(ffmpeg.path)\" -v error -f lavfi -i sine=frequency=440:duration=1 -metadata title=Downloaded \"\(dir.path)/01 Downloaded.m4a\"\n"
        try Data(mockBody.utf8).write(to: mockGamdl)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockGamdl.path)
        let run = try await CommandRunner().run(mockGamdl, Gamdl.arguments(url: parsed[0], outputDir: dir, preset: .ipod), environment: Gamdl.environment())
        XCTAssertEqual(run.status, 0)
        XCTAssertEqual(Gamdl.downloadedFiles(in: dir).map(\.lastPathComponent), ["01 Downloaded.m4a"])
    }
}
