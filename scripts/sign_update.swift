#!/usr/bin/env swift
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func cleanVersion(_ raw: String) -> String {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while s.hasPrefix("v") || s.hasPrefix("V") {
        s.removeFirst()
    }
    return s
}

func sha256Hex(of fileURL: URL) throws -> String {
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

struct Manifest: Codable {
    var version: String
    var build: Int
    var downloadURL: String
    var releaseNotesURL: String
    var sha256: String
    var signature: String?
}

let args = Array(CommandLine.arguments.dropFirst())

if args.first == "--keygen" {
    let priv = Curve25519.Signing.PrivateKey()
    let privB64 = priv.rawRepresentation.base64EncodedString()
    let pubB64 = priv.publicKey.rawRepresentation.base64EncodedString()
    print("Add this secret to GitHub → Settings → Secrets and variables → Actions:")
    print("  UPDATE_SIGNING_KEY=\(privB64)")
    print("")
    print("Paste this public key into Sources/ClickWheel/Updater.swift:")
    print("  static let publicKeyBase64 = \"\(pubB64)\"")
    exit(0)
}

guard args.first == "--manifest" else {
    fail("Usage:\n  sign_update.swift --keygen\n  sign_update.swift --manifest --zip <path> --version <v> --build <b> --repo <owner/repo> --tag <tag> --out <latest.json>")
}

var opts = [String: String]()
var i = 1
while i + 1 < args.count {
    let key = args[i]
    let val = args[i + 1]
    if key.hasPrefix("--") {
        opts[String(key.dropFirst(2))] = val
    }
    i += 2
}

guard let zipPath = opts["zip"],
      let version = opts["version"],
      let buildStr = opts["build"], let build = Int(buildStr),
      let repo = opts["repo"],
      let tag = opts["tag"],
      let outPath = opts["out"] else {
    fail("Missing required arguments for --manifest.")
}

let zipURL = URL(fileURLWithPath: zipPath)
guard FileManager.default.fileExists(atPath: zipURL.path) else {
    fail("Archive not found at \(zipPath)")
}

let cleanedVer = cleanVersion(version)
let hash: String
do {
    hash = try sha256Hex(of: zipURL)
} catch {
    fail("Failed to compute SHA-256: \(error.localizedDescription)")
}

var signatureB64: String? = nil
if let envKey = ProcessInfo.processInfo.environment["UPDATE_SIGNING_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
   !envKey.isEmpty {
    guard let keyData = Data(base64Encoded: envKey),
          let privKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: keyData) else {
        fail("UPDATE_SIGNING_KEY is not a valid base64 raw Ed25519 private key.")
    }
    let payload = "\(cleanedVer)|\(build)|\(hash)"
    do {
        signatureB64 = try privKey.signature(for: Data(payload.utf8)).base64EncodedString()
    } catch {
        fail("Failed to sign manifest: \(error.localizedDescription)")
    }
} else {
    FileHandle.standardError.write(Data("note: UPDATE_SIGNING_KEY not set; writing unsigned manifest (SHA-256 only).\n".utf8))
}

let manifest = Manifest(
    version: cleanedVer,
    build: build,
    downloadURL: "https://github.com/\(repo)/releases/download/\(tag)/\(zipURL.lastPathComponent)",
    releaseNotesURL: "https://github.com/\(repo)/releases/tag/\(tag)",
    sha256: hash,
    signature: signatureB64
)

do {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(manifest)
    try data.write(to: URL(fileURLWithPath: outPath), options: .atomic)
    print("Wrote OTA manifest to \(outPath) (version \(cleanedVer), build \(build), signed: \(signatureB64 != nil))")
} catch {
    fail("Failed to write manifest: \(error.localizedDescription)")
}
