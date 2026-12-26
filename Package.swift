// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OpenAux",
    platforms: [.macOS("14.2")],
    dependencies: [
        // Installs updates (MIT licence). Pinned, because it runs with the app's permissions.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6"),
    ],
    targets: [
        .executableTarget(
            name: "OpenAux",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/OpenAux",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                // build-app.sh puts Sparkle.framework there.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        )
    ]
)
