// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "DisplayKit",
  platforms: [.macOS(.v26)],
  products: [.library(name: "DisplayKit", targets: ["DisplayKit"])],
  targets: [
    .target(name: "DisplayKit"),
    .testTarget(name: "DisplayKitTests", dependencies: ["DisplayKit"]),
  ]
)
