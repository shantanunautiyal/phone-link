// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PhoneLinkDroplet",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PhoneLinkDroplet", type: .dynamic, targets: ["PhoneLinkDroplet"])
    ],
    dependencies: [
        .package(url: "https://gitlab.com/droppyformac1/droppykit.git", from: "1.23.0")
    ],
    targets: [
        .target(
            name: "PhoneLinkDroplet",
            dependencies: [.product(name: "DroppyKit", package: "droppykit")]
        ),
        .executableTarget(
            name: "PhoneLinkDropletHarness",
            dependencies: [
                "PhoneLinkDroplet",
                .product(name: "DroppyKitHarness", package: "droppykit")
            ]
        )
    ]
)
