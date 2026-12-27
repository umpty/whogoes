// swift-tools-version: 6.4

import PackageDescription

let settings: [SwiftSetting] = [
  .treatAllWarnings(as: .error),
  .strictMemorySafety(),
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("ImmutableWeakCaptures"),
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
  name: "whogoes",
  platforms: [.macOS(.v15)],
  products: [
    .library(
      name: "Whogoes",
      targets: ["Whogoes"]
    ),
    .executable(
      name: "whogoes",
      targets: ["WhogoesCLI"]
    ),
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
    .package(url: "https://github.com/apple/swift-system", from: "1.9.1"),
  ],
  targets: [
    .target(
      name: "Whogoes",
      swiftSettings: settings
    ),
    .executableTarget(
      name: "WhogoesCLI",
      dependencies: [
        "Whogoes",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
        .product(name: "SystemPackage", package: "swift-system"),
      ],
      swiftSettings: settings
    ),
    .testTarget(
      name: "WhogoesTests",
      dependencies: ["Whogoes"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "WhogoesCLITests",
      dependencies: ["WhogoesCLI"],
      swiftSettings: settings
    ),
  ],
  swiftLanguageModes: [.v6]
)
