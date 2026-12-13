// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LogitechC910Control",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "C910Control", targets: ["C910Control"])
    ],
    targets: [
        .target(
            name: "C910USB",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreFoundation"),
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "C910Control",
            dependencies: ["C910USB"]
        )
    ]
)
