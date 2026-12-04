// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "CrateRoost",
  platforms: [.macOS(.v14)],
  products: [.executable(name: "CrateRoost", targets: ["CrateRoost"])],
  targets: [
    .target(name: "RoostCore"),
    .executableTarget(name: "CrateRoost", dependencies: ["RoostCore"]),
    .testTarget(name: "RoostCoreTests", dependencies: ["RoostCore"]),
  ]
)
