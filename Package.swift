// swift-tools-version:5.9
import PackageDescription

// One module for the Mac app: Sources/PassageCore is the platform-neutral core that the iPad app
// compiles as well (see docs/adr/0001-passage-core.md); Sources/passage is the macOS app and the
// command line. scripts/check-core.sh checks that the core still builds on its own.
let package = Package(
    name: "passage",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "passage",
            path: "Sources",
            sources: ["PassageCore", "PassageApple", "passage"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
