// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "CropRay",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CropRayCore", targets: ["CropRayCore"]),
        .executable(name: "CropRayApp", targets: ["CropRayApp"]),
    ],
    targets: [
        .target(name: "CropRayCore"),
        .executableTarget(name: "CropRayApp", dependencies: ["CropRayCore"]),
        .testTarget(name: "CropRayCoreTests", dependencies: ["CropRayCore"]),
        // The window app's own behaviour (chamber, sound, rendering), tested through the executable target.
        .testTarget(name: "CropRayAppTests", dependencies: ["CropRayApp"]),
    ]
)
