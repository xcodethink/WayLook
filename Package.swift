// swift-tools-version: 6.0
import PackageDescription

// Checking for new versions (Sparkle, MIT) is built in only when WAYLOOK_UPDATES=1 is set for the build, as it is when
// a build is packed for download from the website. Every other build has no dependency to download and no updater in it.
// Sparkle is pinned to the commit of its 2.11.1 tag.
let updates = Context.environment["WAYLOOK_UPDATES"] == "1"

let package = Package(
    name: "BoardApp",
    // Chinese is the source language; its sentences are the keys of the word list, English is the translation.
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    dependencies: updates
        ? [.package(url: "https://github.com/sparkle-project/Sparkle", revision: "7653e0fd5fedeac1951de8059ca891396f8b808c")]
        : [],
    targets: [
        // The Zstandard decoder, upstream files unchanged (Sources/CZstd/LICENSE, BSD). Decoding only; no assembly, no
        // debug logging, so no build paths end up in the binary.
        .target(
            name: "CZstd",
            path: "Sources/CZstd",
            exclude: ["LICENSE"],
            sources: ["lib/common", "lib/decompress"],
            publicHeadersPath: "include",
            cSettings: [.define("ZSTD_DISABLE_ASM"), .define("DEBUGLEVEL", to: "0")]
        ),
        .executableTarget(
            name: "BoardApp",
            dependencies: ["CZstd"] + (updates ? [.product(name: "Sparkle", package: "Sparkle")] : []),
            path: "Sources/BoardApp",
            resources: [.process("Resources")],
            swiftSettings: [.swiftLanguageMode(.v5)],
            // The app finds Sparkle.framework in its Contents/Frameworks.
            linkerSettings: updates ? [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])] : []
        )
    ]
)
