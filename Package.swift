// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MotoWatchApp",
    platforms: [
        .iOS(.v16)
    ],
    products: [
        .library(
            name: "MotoWatchApp",
            targets: ["MotoWatchApp"])
    ],
    targets: [
        .target(
            name: "MotoWatchApp",
            path: ".",
            exclude: [
                "project.yml",
                "Info.plist",
                "README.md"
            ]
        )
    ]
)