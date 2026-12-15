// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "Panel",
  platforms: [.macOS(.v26)],
  products: [.executable(name: "Panel", targets: ["Panel"])],
  dependencies: [
    .package(path: "../../packages/panel/display-kit"),
    .package(path: "../../packages/panel/link-kit"),
  ],
  targets: [
    .executableTarget(
      name: "Panel",
      dependencies: [
        .product(name: "DisplayKit", package: "display-kit"),
        .product(name: "LinkKit", package: "link-kit"),
      ],
      path: "Mac/Sources"
    ),
    .testTarget(name: "PanelTests", dependencies: ["Panel"]),
  ]
)
