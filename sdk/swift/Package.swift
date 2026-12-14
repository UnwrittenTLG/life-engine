// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LifeEngine",
    products: [
        .library(name: "LifeEngine", targets: ["LifeEngine"])
    ],
    targets: [
        // The engine itself, as the static library `zig build` produces. The
        // path is relative to this package, so a host that vendors the engine
        // points it at its own build output.
        .systemLibrary(name: "CLife", path: "Sources/CLife"),
        .target(name: "LifeEngine", dependencies: ["CLife"])
    ]
)
