// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Lucid",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "Lucid", targets: ["Lucid"]),
        .executable(name: "com.lagunovsky.lucid.helper", targets: ["LucidHelper"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        .executableTarget(
            name: "Lucid",
            dependencies: [
                "Shared",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/Lucid",
            exclude: [
                "Resources/Info.plist",
                "Resources/Credits.rtf",
                "Resources/AppIcon.icns",
                "Resources/AppIcon-master.png",
                "Resources/Lucid.icon",
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", "Sources/Lucid/Resources/Info.plist",
                    // Sparkle.framework is embedded in Contents/Frameworks
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                ])
            ]
        ),
        .executableTarget(
            name: "LucidHelper",
            dependencies: ["Shared"],
            path: "Sources/LucidHelper"
        ),
        .target(
            name: "Shared",
            path: "Sources/Shared"
        )
    ]
)
