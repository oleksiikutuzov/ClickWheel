import CryptoKit
import Foundation

struct UpdateManifest: Codable, Equatable, Sendable {
    var version: String
    var build: Int
    var downloadURL: String
    var releaseNotesURL: String
    var sha256: String
    var signature: String?

    var canonicalPayload: String {
        "\(Self.cleanVersion(version))|\(build)|\(sha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    static func cleanVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        return s
    }
}

enum Updater {
    static let repoSlug = "oleksiikutuzov/ClickWheel"
    static let manifestURL = URL(string: "https://github.com/oleksiikutuzov/ClickWheel/releases/latest/download/latest.json")!
    static let expectedBundleID = "local.clickwheel.app"
    /// Set to the base64-encoded raw 32-byte Ed25519 public key emitted by `swift scripts/sign_update.swift --keygen`
    /// once `UPDATE_SIGNING_KEY` is configured in GitHub repository secrets. When non-empty, signature verification is strictly required.
    static let publicKeyBase64 = "uEnrxyYWKnhifv7M3eGwqJkvfB8PMgPPEyHYVL7RKVA="
    static let checkForUpdatesNotification = Notification.Name("local.clickwheel.checkForUpdates")

    static func currentVersionAndBuild(bundle: Bundle = .main) -> (version: String, build: Int) {
        let info = bundle.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0.0.0"
        let buildString = (info?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0"
        return (version.isEmpty ? "0.0.0" : version, Int(buildString) ?? 0)
    }

    static func isNewer(
        remoteVersion: String,
        remoteBuild: Int,
        currentVersion: String,
        currentBuild: Int
    ) -> Bool {
        let rParts = numericVersionParts(remoteVersion)
        let cParts = numericVersionParts(currentVersion)
        let maxLen = max(rParts.count, cParts.count)
        for i in 0..<maxLen {
            let rv = i < rParts.count ? rParts[i] : 0
            let cv = i < cParts.count ? cParts[i] : 0
            if rv != cv {
                return rv > cv
            }
        }
        return remoteBuild > currentBuild
    }

    private static func numericVersionParts(_ raw: String) -> [Int] {
        let cleaned = UpdateManifest.cleanVersion(raw)
        let core = cleaned.split(separator: "-", maxSplits: 1).first.map(String.init) ?? cleaned
        return core.split(separator: ".").map { Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
    }

    static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        if host == "github.com" {
            return url.path.lowercased().hasPrefix("/\(repoSlug.lowercased())/")
        }
        return host.hasSuffix(".githubusercontent.com")
    }

    static func canSelfReplace(bundleURL: URL) -> Bool {
        guard bundleURL.pathExtension.lowercased() == "app" else { return false }
        if bundleURL.path.contains("/AppTranslocation/") { return false }
        let parent = bundleURL.deletingLastPathComponent()
        return FileManager.default.isWritableFile(atPath: parent.path)
    }

    static func fetchLatestManifest(from url: URL = manifestURL) async throws -> UpdateManifest {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("ClickWheel-Updater", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            if http.statusCode == 404 {
                throw updaterError("No public update feed found (HTTP 404). Make the GitHub repository public (with a published release) to enable OTA updates.")
            }
            throw updaterError("Update server returned HTTP \(http.statusCode).")
        }
        return try JSONDecoder().decode(UpdateManifest.self, from: data)
    }

    static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 65_536) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func verifyUpdateArchive(
        at zipURL: URL,
        manifest: UpdateManifest,
        publicKeyBase64: String = Updater.publicKeyBase64
    ) throws {
        let expectedHash = manifest.sha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard expectedHash.count == 64 else {
            throw updaterError("Update manifest contains an invalid SHA-256 checksum.")
        }
        let actualHash = try sha256Hex(of: zipURL)
        guard actualHash == expectedHash else {
            throw updaterError("Downloaded update failed SHA-256 checksum verification.")
        }

        let trimmedKey = publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return }

        guard let keyData = Data(base64Encoded: trimmedKey),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
            throw updaterError("Built-in update signing key is invalid.")
        }
        guard let sigB64 = manifest.signature?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sigB64.isEmpty,
              let sigData = Data(base64Encoded: sigB64) else {
            throw updaterError("Update manifest is missing a required Ed25519 signature.")
        }
        let payloadData = Data(manifest.canonicalPayload.utf8)
        guard publicKey.isValidSignature(sigData, for: payloadData) else {
            throw updaterError("Update signature verification failed.")
        }
    }

    private static func downloadLegacy(_ request: URLRequest, to destination: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            URLSession.shared.downloadTask(with: request) { location, response, error in
                do {
                    if let error { throw error }
                    guard let http = response as? HTTPURLResponse else {
                        throw updaterError("Update download returned an invalid response.")
                    }
                    guard http.statusCode == 200 else {
                        throw updaterError("Download failed with HTTP \(http.statusCode).")
                    }
                    guard let finalURL = http.url, isAllowedDownloadURL(finalURL), let location else {
                        throw updaterError("Blocked untrusted redirect URL during update download.")
                    }
                    try FileManager.default.moveItem(at: location, to: destination)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }.resume()
        }
    }

    static func downloadAndPrepareUpdate(
        manifest: UpdateManifest,
        publicKeyBase64: String = Updater.publicKeyBase64,
        onProgress: @escaping @Sendable (String, Double?) -> Void
    ) async throws -> URL {
        guard let downloadURL = URL(string: manifest.downloadURL), isAllowedDownloadURL(downloadURL) else {
            throw updaterError("Blocked untrusted update download URL.")
        }

        let fm = FileManager.default
        let stagingRoot = fm.temporaryDirectory.appendingPathComponent("clickwheel-ota-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let zipURL = stagingRoot.appendingPathComponent("update.zip")
        let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)

        do {
            var req = URLRequest(url: downloadURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
            req.setValue("ClickWheel-Updater", forHTTPHeaderField: "User-Agent")

            if #available(macOS 12, *) {
                let (bytes, response) = try await URLSession.shared.bytes(for: req)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    throw updaterError("Download failed with HTTP \(http.statusCode).")
                }
                if let finalURL = response.url, !isAllowedDownloadURL(finalURL) {
                    throw updaterError("Blocked untrusted redirect URL during update download.")
                }

                let totalBytes = response.expectedContentLength
                fm.createFile(atPath: zipURL.path, contents: nil)
                let outHandle = try FileHandle(forWritingTo: zipURL)
                defer { try? outHandle.close() }

                var buffer = Data()
                buffer.reserveCapacity(65_536)
                var downloadedBytes: Int64 = 0
                var lastReportedStep = -1

                for try await byte in bytes {
                    buffer.append(byte)
                    downloadedBytes += 1
                    if buffer.count >= 65_536 {
                        try outHandle.write(contentsOf: buffer)
                        buffer.removeAll(keepingCapacity: true)
                        if totalBytes > 0 {
                            let pct = Int((Double(downloadedBytes) / Double(totalBytes)) * 100)
                            if pct != lastReportedStep {
                                lastReportedStep = pct
                                let fraction = min(1.0, max(0.0, Double(downloadedBytes) / Double(totalBytes)))
                                onProgress("Downloading ClickWheel \(UpdateManifest.cleanVersion(manifest.version))…", fraction)
                            }
                        }
                    }
                }
                if !buffer.isEmpty {
                    try outHandle.write(contentsOf: buffer)
                }
                try outHandle.close()
            } else {
                onProgress("Downloading ClickWheel \(UpdateManifest.cleanVersion(manifest.version))…", nil)
                try await downloadLegacy(req, to: zipURL)
            }

            onProgress("Verifying checksum & signature…", nil)
            try verifyUpdateArchive(at: zipURL, manifest: manifest, publicKeyBase64: publicKeyBase64)

            onProgress("Extracting ClickWheel \(UpdateManifest.cleanVersion(manifest.version))…", nil)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-xk", zipURL.path, extractDir.path]
            try ditto.run()
            ditto.waitUntilExit()
            guard ditto.terminationStatus == 0 else {
                throw updaterError("Could not extract the downloaded update archive.")
            }

            let extractedItems = try fm.contentsOfDirectory(
                at: extractDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            )
            guard let stagedApp = extractedItems.first(where: { $0.pathExtension.lowercased() == "app" }) else {
                throw updaterError("Downloaded archive did not contain an application bundle.")
            }

            let plistURL = stagedApp.appendingPathComponent("Contents/Info.plist")
            guard let plistData = try? Data(contentsOf: plistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                  (plist["CFBundleIdentifier"] as? String) == expectedBundleID else {
                throw updaterError("Downloaded application bundle identifier does not match ClickWheel.")
            }

            return stagedApp
        } catch {
            try? fm.removeItem(at: stagingRoot)
            throw error
        }
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func launchSwapScript(
        stagedAppURL: URL,
        targetAppURL: URL,
        pid: Int32 = ProcessInfo.processInfo.processIdentifier
    ) throws {
        let stagingRoot = stagedAppURL.deletingLastPathComponent().deletingLastPathComponent()
        let backupURL = targetAppURL.deletingLastPathComponent()
            .appendingPathComponent(".\(targetAppURL.lastPathComponent).old-\(UUID().uuidString)")
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("clickwheel-swap-\(UUID().uuidString).sh")

        let qStaged = shellQuote(stagedAppURL.path)
        let qTarget = shellQuote(targetAppURL.path)
        let qBackup = shellQuote(backupURL.path)
        let qStagingRoot = shellQuote(stagingRoot.path)

        let script = """
        #!/bin/zsh
        typeset -i waited=0
        while kill -0 \(pid) 2>/dev/null; do
          if (( waited >= 300 )); then
            exit 1
          fi
          sleep 0.1
          waited=$((waited + 1))
        done

        if [[ -e \(qTarget) ]]; then
          mv \(qTarget) \(qBackup) || exit 1
        fi
        if ! mv \(qStaged) \(qTarget); then
          if [[ -e \(qBackup) ]]; then
            mv \(qBackup) \(qTarget) 2>/dev/null || true
          fi
          exit 1
        fi

        rm -rf \(qBackup) \(qStagingRoot)
        xattr -r -d com.apple.quarantine \(qTarget) 2>/dev/null || true
        open \(qTarget)
        rm -f "$0"
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = [scriptURL.path]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    private static func updaterError(_ message: String) -> NSError {
        NSError(domain: "ClickWheel.Updater", code: 10, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
