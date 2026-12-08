// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BingWallpaper",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "BingWallpaper", targets: ["BingWallpaper"])
    ],
    targets: [
        // All application logic lives in the library so it can be unit tested.
        .target(
            name: "BingWallpaperKit",
            path: "Sources/BingWallpaperKit"
        ),
        // Thin executable shim (menu bar app entry point).
        .executableTarget(
            name: "BingWallpaper",
            dependencies: ["BingWallpaperKit"],
            path: "Sources/BingWallpaper"
        ),
        // Requires a full Xcode toolchain for XCTest; see scripts/test.sh.
        .testTarget(
            name: "BingWallpaperKitTests",
            dependencies: ["BingWallpaperKit"],
            path: "Tests/BingWallpaperKitTests"
        )
    ]
)
