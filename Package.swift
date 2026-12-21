// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Clave",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ClaveEngine", targets: ["ClaveEngine"]),
        .library(name: "ClaveTags", targets: ["ClaveTags"]),
        .library(name: "ClaveLibrary", targets: ["ClaveLibrary"]),
        .library(name: "ClaveStems", targets: ["ClaveStems"]),
        .executable(name: "clave-cli", targets: ["clave-cli"]),
        .executable(name: "Clave", targets: ["ClaveApp"]),
    ],
    targets: [
        .target(name: "CStbVorbis"),
        .target(name: "ClaveLanguage"),
        .target(name: "ClaveEngine", dependencies: ["CStbVorbis", "ClaveLanguage"]),
        .target(name: "ClaveTags", dependencies: ["ClaveLanguage"]),
        .target(name: "ClaveStems", dependencies: ["ClaveLanguage"]),
        .target(
            name: "ClaveLibrary",
            dependencies: ["ClaveEngine", "ClaveTags", "ClaveLanguage"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(name: "clave-cli", dependencies: ["ClaveEngine", "ClaveTags", "ClaveLibrary", "ClaveStems"]),
        .executableTarget(name: "ClaveApp", dependencies: ["ClaveEngine", "ClaveLibrary", "ClaveStems", "ClaveLanguage"]),
        .testTarget(name: "ClaveLanguageTests", dependencies: ["ClaveLanguage"]),
        .testTarget(name: "ClaveEngineTests", dependencies: ["ClaveEngine", "ClaveTestSupport"]),
        .target(name: "ClaveTestSupport", path: "Tests/ClaveTestSupport"),
        .testTarget(name: "ClaveTagsTests", dependencies: ["ClaveTags", "ClaveTestSupport"]),
        .testTarget(name: "ClaveStemsTests", dependencies: ["ClaveStems", "ClaveTestSupport"]),
        .testTarget(name: "ClaveLibraryTests", dependencies: ["ClaveLibrary", "ClaveEngine", "ClaveTags", "ClaveTestSupport"]),
        .testTarget(name: "ClaveAppTests", dependencies: ["ClaveApp", "ClaveLibrary", "ClaveEngine", "ClaveStems", "ClaveTags", "ClaveLanguage", "ClaveTestSupport"]),
    ],
    swiftLanguageModes: [.v5]
)
