// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Luma",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Luma",
            path: "Sources/Luma",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
    ]
)
