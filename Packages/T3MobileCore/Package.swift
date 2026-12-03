// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "T3MobileCore", platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "T3MobileCore", targets: ["T3MobileCore"])],
    targets: [.target(name: "T3MobileCore"), .testTarget(name: "T3MobileCoreTests", dependencies: ["T3MobileCore"], resources: [.copy("Fixtures")])])
