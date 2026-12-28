// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "novrin-dictate",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../novrin-kit")],
    targets: [
        .target(name: "DictateCore", dependencies: [.product(name: "NovrinKit", package: "novrin-kit")]),
        .executableTarget(name: "NovrinDictate", dependencies: [
            "DictateCore", .product(name: "NovrinKit", package: "novrin-kit"), .product(name: "NovrinUI", package: "novrin-kit"),
        ]),
        .testTarget(name: "DictateCoreTests", dependencies: ["DictateCore"]),
        .testTarget(name: "NovrinDictateTests", dependencies: ["NovrinDictate"]),
    ],
    swiftLanguageModes: [.v6]
)
