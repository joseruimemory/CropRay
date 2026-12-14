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
    ]
)
