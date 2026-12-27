// swift-tools-version:5.10
// Booth Buddy: the Mac setlist prep app that turns each client's music picks from
// the booking platform into a ready-to-prep set. Logic lives in plain-Foundation
// libraries that build and test on Linux; the SwiftUI app target is macOS only.
import PackageDescription

var targets: [Target] = [
    .target(
        name: "PrepCore"
    ),
    .target(
        name: "LibraryImport",
        dependencies: ["PrepCore"]
    ),
    .target(
        name: "PrepSync",
        dependencies: ["PrepCore"]
    ),
    .testTarget(
        name: "PrepCoreTests",
        dependencies: ["PrepCore", "LibraryImport"],
        resources: [.copy("Fixtures")]
    ),
    .testTarget(
        name: "LibraryImportTests",
        dependencies: ["LibraryImport", "PrepCore"]
    ),
    .testTarget(
        name: "PrepSyncTests",
        dependencies: ["PrepSync", "PrepCore"],
        resources: [.copy("Fixtures")]
    ),
]

var products: [Product] = [
    .library(name: "PrepCore", targets: ["PrepCore"]),
    .library(name: "LibraryImport", targets: ["LibraryImport"]),
    .library(name: "PrepSync", targets: ["PrepSync"]),
]

#if os(macOS)
targets.append(
    .executableTarget(
        name: "BoothBuddyApp",
        dependencies: ["PrepCore", "LibraryImport", "PrepSync"]
    )
)
products.append(.executable(name: "BoothBuddyApp", targets: ["BoothBuddyApp"]))
#endif

let package = Package(
    name: "BoothBuddy",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
