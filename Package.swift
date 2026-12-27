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
    .executable(
      name: "whogoes",
      targets: ["WhogoesApp"]
    ),
    .executable(
      name: "whogoes-helper",
      targets: ["WhogoesHelper"]
    ),
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
    .package(url: "https://github.com/apple/swift-system", from: "1.9.1"),
  ],
  targets: [
    .target(
      name: "WhogoesCore",
      swiftSettings: settings
    ),
    .target(
      name: "WhogoesGuard",
      dependencies: ["WhogoesCore"],
      swiftSettings: settings
    ),
    .executableTarget(
      name: "WhogoesHelper",
      dependencies: ["WhogoesCore", "WhogoesGuard"],
      swiftSettings: settings
    ),
    .target(
      name: "WhogoesStorage",
      dependencies: ["WhogoesCore"],
      swiftSettings: settings
    ),
    .target(
      name: "WhogoesSystem",
      dependencies: ["WhogoesCore"],
      swiftSettings: settings
    ),
    .target(
      name: "WhogoesInterface",
      dependencies: ["WhogoesCore", "WhogoesStorage"],
      swiftSettings: settings
    ),
    .executableTarget(
      name: "WhogoesApp",
      dependencies: [
        "WhogoesCore", "WhogoesInterface", "WhogoesStorage", "WhogoesSystem",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
        .product(name: "SystemPackage", package: "swift-system"),
      ],
      swiftSettings: settings
    ),
    .testTarget(
      name: "WhogoesCoreTests",
      dependencies: ["WhogoesCore"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "WhogoesGuardTests",
      dependencies: ["WhogoesCore", "WhogoesGuard", "WhogoesHelper"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "WhogoesStorageTests",
      dependencies: ["WhogoesCore", "WhogoesStorage"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "WhogoesSystemTests",
      dependencies: ["WhogoesCore", "WhogoesSystem"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "WhogoesInterfaceTests",
      dependencies: ["WhogoesCore", "WhogoesInterface", "WhogoesStorage"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "WhogoesAppTests",
      dependencies: ["WhogoesApp", "WhogoesCore", "WhogoesStorage"],
      swiftSettings: settings
    ),
  ],
  swiftLanguageModes: [.v6]
)
