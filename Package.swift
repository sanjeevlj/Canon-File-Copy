// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CanonTether",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "CanonTether", targets: ["CanonTether"])
    ],
    targets: [
        .executableTarget(
            name: "CanonTether",
            path: ".",
            exclude: ["README.md", "CanonTether.xcodeproj", "Assets.xcassets"]
        )
    ]
)
