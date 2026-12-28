// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NoshCore",
    platforms: [.iOS("26.0"), .macOS("15.0")],
    products: [.library(name: "NoshCore", targets: ["NoshCore"])],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams", from: "6.0.0"),
    ],
    targets: [
        .target(name: "NoshCore", dependencies: ["Yams"]),
        .testTarget(name: "NoshCoreTests", dependencies: ["NoshCore", "Yams"], resources: [.copy("Fixtures")]),
    ]
)
