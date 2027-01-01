// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CapgoCapacitorRicoh360",
    platforms: [.iOS(.v16)],
    products: [
        .library(
            name: "CapgoCapacitorRicoh360",
            targets: ["Ricoh360CameraPlugin"])
    ],
    dependencies: [
        .package(url: "https://github.com/ionic-team/capacitor.git", from: "9.0.0"),
        .package(url: "https://github.com/Cap-go/capacitor-native-surface.git", from: "9.1.1"), // native-surface (configured by sync hook)
    ],
    targets: [
        .target(
            name: "Ricoh360CameraPlugin",
            dependencies: [
                .product(name: "Capacitor", package: "capacitor"),
                .product(name: "CapgoNativeSurfaceCore", package: "capacitor-native-surface"), // native-surface (configured by sync hook)
                .product(name: "CapgoCapacitorNativeSurface", package: "capacitor-native-surface"), // native-surface (configured by sync hook)
            ],
            path: "ios/Sources/Ricoh360CameraPlugin"),
        .testTarget(
            name: "Ricoh360CameraPluginTests",
            dependencies: ["Ricoh360CameraPlugin"],
            path: "ios/Tests/Ricoh360CameraPluginTests")
    ]
)
