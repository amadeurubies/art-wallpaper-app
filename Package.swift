// swift-tools-version: 5.10
import PackageDescription

// Resources/ is deliberately not declared here. SwiftPM's generated Bundle.module accessor bakes the
// build machine's absolute path into the binary; scripts/build-app.sh copies the folder into the app instead.
let package = Package(
    name: "ArtWallpaper",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "WallpaperCore"),
        .executableTarget(name: "ArtWallpaper", dependencies: ["WallpaperCore"]),
        .testTarget(name: "WallpaperCoreTests", dependencies: ["WallpaperCore"]),
        .testTarget(name: "ArtWallpaperTests", dependencies: ["ArtWallpaper", "WallpaperCore"]),
    ]
)
