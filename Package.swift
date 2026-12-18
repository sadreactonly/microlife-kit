// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = [
  .library(name: "MicrolifeKit", targets: ["MicrolifeKit"]),
  .library(name: "MicrolifeSync", targets: ["MicrolifeSync"]),
  .executable(name: "microlife", targets: ["microlife"]),
]
var targets: [Target] = [
  .target(name: "MicrolifeKit"),
  .target(name: "MicrolifeSync", dependencies: ["MicrolifeKit"]),
  .testTarget(name: "MicrolifeSyncTests", dependencies: ["MicrolifeSync", "MicrolifeKit"]),
  .testTarget(name: "MicrolifeKitTests", dependencies: ["MicrolifeKit"]),
]
var cliDependencies: [Target.Dependency] = ["MicrolifeKit"]

#if os(macOS)
  products.append(.library(name: "MicrolifePairing", targets: ["MicrolifePairing"]))
  targets.append(.target(name: "MicrolifePairing", dependencies: ["MicrolifeSync"]))
  targets.append(
    .testTarget(name: "MicrolifePairingTests", dependencies: ["MicrolifePairing", "MicrolifeSync"]))
  products.append(.library(name: "MicrolifeUSB", targets: ["MicrolifeUSB"]))
  targets.append(.target(name: "MicrolifeUSB", dependencies: ["MicrolifeKit"]))
  cliDependencies.append(.target(name: "MicrolifeUSB", condition: .when(platforms: [.macOS])))
#endif

targets.append(.executableTarget(name: "microlife", dependencies: cliDependencies))

let package = Package(
  name: "MicrolifeKit",
  platforms: [.macOS(.v13), .iOS(.v17)],
  products: products,
  targets: targets
)
