// swift-tools-version: 6.0
import PackageDescription

// Platform-independent core of ScanSpace: domain models, persistence and view models.
// Deliberately Foundation/Observation-only so it builds and tests without a device,
// without the Simulator (`swift test` on macOS) and without RealityKit/RoomPlan.
// Resources (all processed, loaded through `Bundle.module`): the hand-written sample
// apartment (`Resources/SampleApartment.json`) and the bundled IKEA starter catalog
// (`Resources/ikea_catalog.json`).
let package = Package(
    name: "ScanSpaceKit",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "ScanSpaceKit", targets: ["ScanSpaceKit"]),
    ],
    targets: [
        .target(
            name: "ScanSpaceKit",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "ScanSpaceKitTests",
            dependencies: ["ScanSpaceKit"]
        ),
    ]
)
