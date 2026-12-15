// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "LinkKit",
  platforms: [.macOS(.v26)],
  products: [.library(name: "LinkKit", targets: ["LinkKit"])],
  targets: [
    .target(name: "LinkKit"),
    .testTarget(name: "LinkKitTests", dependencies: ["LinkKit"]),
  ]
)
