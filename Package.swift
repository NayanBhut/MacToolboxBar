// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "MacToolboxBar",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "MacToolboxBar", targets: ["MacToolboxBar"])],
    targets: [.executableTarget(name: "MacToolboxBar", path: "Sources/MacToolboxBar", linkerSettings: [
        .linkedFramework("EventKit"),
        .linkedFramework("Vision")
    ]), .testTarget(name: "MacToolboxBarTests", dependencies: ["MacToolboxBar"], resources: [.copy("Fixtures")])]
)
