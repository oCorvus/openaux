// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OpenAux",
    platforms: [.macOS("14.2")],
    targets: [
        .executableTarget(
            name: "OpenAux",
            path: "Sources/OpenAux",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
            ]
        )
    ]
)
