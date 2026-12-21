// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "ClickWheel", platforms: [.macOS(.v14)], products: [.executable(name: "ClickWheel", targets: ["ClickWheel"])], targets: [.executableTarget(name: "ClickWheel")], swiftLanguageModes: [.v5])
