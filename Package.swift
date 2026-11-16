// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OpenPad",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "OpenPad",
            path: "Sources/OpenPad",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
