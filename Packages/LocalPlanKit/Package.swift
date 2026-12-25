// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LocalPlanKit",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "CoreDomain", targets: ["CoreDomain"]),
        .library(name: "Storage", targets: ["Storage"]),
        .library(name: "AppState", targets: ["AppState"]),
        .library(name: "AppFeatures", targets: ["AppFeatures"]),
        .executable(name: "localplan", targets: ["LocalPlanCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1")
    ],
    targets: [
        .target(
            name: "CoreDomain",
            dependencies: []
        ),
        .target(
            name: "Storage",
            dependencies: [
                "CoreDomain",
                .product(name: "GRDB", package: "GRDB.swift")
            ]
        ),
        .target(
            name: "AppState",
            dependencies: [
                "CoreDomain"
            ]
        ),
        .target(
            name: "AppFeatures",
            dependencies: [
                "CoreDomain",
                "AppState"
            ]
        ),
        .target(
            name: "LocalPlanCLICore",
            dependencies: [
                "CoreDomain",
                "Storage"
            ]
        ),
        .executableTarget(
            name: "LocalPlanCLI",
            dependencies: [
                "LocalPlanCLICore"
            ]
        ),
        .testTarget(
            name: "CoreDomainTests",
            dependencies: ["CoreDomain"]
        ),
        .testTarget(
            name: "StorageTests",
            dependencies: ["CoreDomain", "Storage"]
        ),
        .testTarget(
            name: "AppStateTests",
            dependencies: ["CoreDomain", "AppState"]
        ),
        .testTarget(
            name: "LocalPlanCLITests",
            dependencies: ["CoreDomain", "Storage", "LocalPlanCLICore"]
        )
    ]
)
