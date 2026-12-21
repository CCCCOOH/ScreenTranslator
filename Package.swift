// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreenTranslator",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ScreenTranslator", targets: ["ScreenTranslator"])
    ],
    targets: [
        .executableTarget(
            name: "ScreenTranslator",
            path: "Sources/ScreenTranslator"
        )
    ]
)
