// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "TawnyKit",
    platforms: [.iOS("27.0"), .watchOS("27.0"), .macOS("26.0")],
    products: [.library(name: "TawnyKit", targets: ["TawnyKit"])],
    targets: [
        .target(name: "TawnyKit"),
        .testTarget(name: "TawnyKitTests", dependencies: ["TawnyKit"]),
    ],
    swiftLanguageModes: [.v5]
)
