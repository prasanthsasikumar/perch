// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PerchActions",
    platforms: [.macOS(.v14)],
    products: [
        // What an action is: the types, key chords and permission states.
        .library(name: "PerchActions", targets: ["PerchActions"]),
        // Doing it: the executor and the companion's permissions.
        .library(name: "PerchActionRunner", targets: ["PerchActionRunner"]),
        // The action picker menu.
        .library(name: "PerchActionsUI", targets: ["PerchActionsUI"]),
    ],
    targets: [
        .target(name: "PerchActions"),
        .target(name: "PerchActionRunner", dependencies: ["PerchActions"]),
        .target(name: "PerchActionsUI", dependencies: ["PerchActions"]),
        .testTarget(name: "PerchActionsTests", dependencies: ["PerchActions"]),
    ]
)
