// swift-tools-version:6.4
import PackageDescription

let package = Package(
    name: "MonotaskCore",
    platforms: [
        .iOS(.v27),
        .macOS(.v14)
    ],
    products: [
        .library(name: "MonotaskCore", targets: ["MonotaskCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "6.29.0")
    ],
    targets: [
        .target(
            name: "MonotaskCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift")
            ]
        ),
        .testTarget(
            name: "MonotaskCoreTests",
            dependencies: [
                "MonotaskCore",
                .product(name: "GRDB", package: "GRDB.swift")
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
