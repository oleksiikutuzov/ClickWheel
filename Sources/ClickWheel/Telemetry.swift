import CryptoKit
import Foundation

enum Telemetry {
    static let appID = "062BC3A5-3652-4BE3-927D-5EC7C24E3F6C"
    static let namespace = "com.oleksiikutuzov"
    static let ingestURL = URL(string: "https://nom.telemetrydeck.com/v3/com.oleksiikutuzov/")!
    static let enabledDefaultsKey = "telemetryEnabled"
    static let installIDDefaultsKey = "telemetryInstallID"

    private static let sessionID = UUID().uuidString

    static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    static func isEnabled(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        if environment["DO_NOT_TRACK"] == "1" || environment["CLICKWHEEL_DISABLE_TELEMETRY"] == "1" {
            return false
        }
        return defaults.object(forKey: enabledDefaultsKey) == nil
            ? true
            : defaults.bool(forKey: enabledDefaultsKey)
    }

    static func anonymousClientUser(defaults: UserDefaults = .standard) -> String {
        let rawID: String
        if let existing = defaults.string(forKey: installIDDefaultsKey), !existing.isEmpty {
            rawID = existing
        } else {
            let generated = UUID().uuidString
            defaults.set(generated, forKey: installIDDefaultsKey)
            rawID = generated
        }
        let digest = SHA256.hash(data: Data("\(appID):\(rawID)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func sanitizeIdentifier(_ value: String) -> String {
        String(String.UnicodeScalarView(value.unicodeScalars.map { scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", ".", "_", "-":
                return scalar
            default:
                return "_"
            }
        }))
    }

    static func coarseIPodModel(from modelNumber: String) -> String {
        let trimmed = modelNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = String(trimmed.unicodeScalars.filter { scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9":
                return true
            default:
                return false
            }
        }).uppercased()
        guard !filtered.isEmpty, filtered.count <= 16 else { return "unknown" }
        return filtered
    }

    static func defaultParameters() -> [String: String] {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
        let build = (info?["CFBundleVersion"] as? String) ?? "0"
        let bundleID = (info?["CFBundleIdentifier"] as? String) ?? "local.clickwheel.app"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let arch = "arm64"
        #elseif arch(x86_64)
        let arch = "x86_64"
        #else
        let arch = "unknown"
        #endif
        return [
            "TelemetryDeck.AppInfo.version": version,
            "TelemetryDeck.AppInfo.buildNumber": build,
            "TelemetryDeck.AppInfo.versionAndBuildNumber": "\(version) (build \(build))",
            "TelemetryDeck.AppInfo.bundleIdentifier": bundleID,
            "TelemetryDeck.Device.platform": "macOS",
            "TelemetryDeck.Device.operatingSystem": "macOS",
            "TelemetryDeck.Device.systemVersion": "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            "TelemetryDeck.Device.systemMajorVersion": "macOS \(os.majorVersion)",
            "TelemetryDeck.Device.systemMajorMinorVersion": "macOS \(os.majorVersion).\(os.minorVersion)",
            "TelemetryDeck.Device.architecture": arch,
            "TelemetryDeck.RunContext.isDebug": isDebugBuild ? "true" : "false",
            "TelemetryDeck.RunContext.isAppStore": "false",
            "TelemetryDeck.SDK.name": "ClickWheelNative"
        ]
    }

    static func encodeSignals(
        _ type: String,
        parameters: [String: String] = [:],
        clientUser: String,
        sessionID: String,
        isTestMode: Bool,
        receivedAt: Date = Date()
    ) throws -> Data {
        var fields = [String: String]()
        let merged = defaultParameters().merging(parameters) { _, custom in custom }
        for (key, value) in merged {
            let sanitizedKey = sanitizeIdentifier(key)
            guard !sanitizedKey.isEmpty else { continue }
            fields[sanitizedKey] = value
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        fields["type"] = sanitizeIdentifier(type)
        fields["appID"] = appID
        fields["clientUser"] = clientUser
        fields["sessionID"] = sessionID
        fields["receivedAt"] = formatter.string(from: receivedAt)
        fields["isTestMode"] = isTestMode ? "true" : "false"

        return try JSONEncoder().encode([fields])
    }

    static func send(_ type: String, parameters: [String: String] = [:]) {
        guard isEnabled() else { return }
        let clientUser = anonymousClientUser()
        let session = sessionID
        let testMode = isDebugBuild
        guard let body = try? encodeSignals(
            type,
            parameters: parameters,
            clientUser: clientUser,
            sessionID: session,
            isTestMode: testMode
        ) else { return }

        Task.detached(priority: .utility) {
            var request = URLRequest(url: ingestURL)
            request.httpMethod = "POST"
            request.timeoutInterval = 10
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            _ = try? await URLSession.shared.data(for: request)
        }
    }
}
