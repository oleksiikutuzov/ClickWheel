// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "GrooveDock", platforms: [.macOS(.v14)], products: [.executable(name: "GrooveDock", targets: ["GrooveDock"])], targets: [.executableTarget(name: "GrooveDock")], swiftLanguageModes: [.v5])
