// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "passage",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "passage",
            path: "Sources/passage",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
