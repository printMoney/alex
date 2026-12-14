// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Alex",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "Alex", targets: ["Alex"])
    ],
    targets: [
        .executableTarget(
            name: "Alex",
            path: "Sources/Alex",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ]
        ),
        .testTarget(
            name: "AlexTests",
            dependencies: ["Alex"],
            path: "Tests/AlexTests"
        )
    ]
)
