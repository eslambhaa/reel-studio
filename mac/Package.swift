// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "ReelStudio",
  defaultLocalization: "ar",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "ReelStudioCore"),
    .executableTarget(name: "licence-tool", dependencies: ["ReelStudioCore"], path: "Sources/LicenceTool"),
    // Fonts are copied into the .app by scripts/build-app.sh: SwiftPM bundles break code signing there.
    .executableTarget(name: "ReelStudio", dependencies: ["ReelStudioCore"], exclude: ["Resources"]),
    .testTarget(name: "ReelStudioCoreTests", dependencies: ["ReelStudioCore"]),
    .testTarget(name: "ReelStudioTests", dependencies: ["ReelStudio"]),
  ]
)
