// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Notchodoro",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Notchodoro",
            path: "Sources/Notchodoro"
        )
    ]
)
