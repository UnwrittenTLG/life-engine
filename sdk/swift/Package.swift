// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LifeEngine",
    products: [
        .library(name: "LifeEngine", targets: ["LifeEngine"]),
        .executable(name: "life-host", targets: ["LifeHost"])
    ],
    targets: [
        // The engine itself, as the static library `zig build` produces. The
        // path is relative to this package, so a host that vendors the engine
        // points it at its own build output.
        .systemLibrary(name: "CLife", path: "Sources/CLife"),
        .target(name: "LifeEngine", dependencies: ["CLife"]),
        // A real host rather than a test: it opens a world, lives a life and
        // reads every view back, so the binding is proven by running.
        .executableTarget(name: "LifeHost", dependencies: ["LifeEngine"])
    ]
)
