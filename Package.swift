// swift-tools-version: 6.4
import PackageDescription

let settings: [SwiftSetting] = [
    .strictMemorySafety(), .enableUpcomingFeature("InternalImportsByDefault"), .enableUpcomingFeature("ExistentialAny"), .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"), .enableExperimentalFeature("Lifetimes"),
]
let interface: [SwiftSetting] = settings + [.defaultIsolation(MainActor.self)]
func own(_ name: String, _ version: Version) -> Package.Dependency { .package(url: "https://github.com/414141x0/\(name)", from: version) }
func loom(_ names: String...) -> [Target.Dependency] { names.map { .product(name: $0, package: "loom") } }
let tls: [Target.Dependency] = [.product(name: "TLS", package: "swift-tls"), .product(name: "TLSCore", package: "swift-tls")]
let json: Target.Dependency = .product(name: "JSON", package: "swift-json"), locale: Target.Dependency = .product(name: "LocaleKit", package: "swift-locale")

let package = Package(
    name: "DiscoTime",
    platforms: [.macOS("27.0"), .iOS("27.0"), .visionOS("27.0")],
    products: [
        .library(name: "DiscoCore", targets: ["DiscoCore"]),
        .library(name: "DiscoUI", targets: ["DiscoUI"]),
        .executable(name: "DiscoTime", targets: ["DiscoTime"]),
    ],
    dependencies: [
        own("loom", "0.1.2"),
        own("swift-json", "0.1.1"), own("swift-tls", "0.1.0"), own("swift-cg", "0.4.4"), own("swift-parallel", "0.2.0"),
        own("swift-executors", "0.2.0"), own("swift-locale", "0.1.0"), own("swift-symbols", "0.3.0"), own("swift-font", "0.5.1"),
    ],
    targets: [
        .target(
            name: "DiscoCore",
            dependencies: tls + [json, locale, .product(name: "ByteCodecs", package: "swift-cg"), .product(name: "Executors", package: "swift-executors")] + loom("Loom", "LoomSystem"),
            swiftSettings: settings),
        .target(
            name: "DiscoUI",
            dependencies: ["DiscoCore", locale, .product(name: "Parallel", package: "swift-parallel"), .product(name: "VectorSymbols", package: "swift-symbols")]
                + loom("Loom", "LoomFlow", "LoomMedia", "LoomSystem", "LoomViews"),
            swiftSettings: interface),
        .executableTarget(name: "DiscoTime", dependencies: ["DiscoUI"] + loom("Loom", "LoomApple", "LoomSystem", "LoomViews"), swiftSettings: interface),
        .testTarget(
            name: "DiscoTests",
            dependencies: ["DiscoCore", "DiscoUI", json, .product(name: "TLSTypes", package: "swift-tls"), .product(name: "FontLayout", package: "swift-font")] + tls + loom("Loom", "LoomViews"),
            swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]),
    ]
)
