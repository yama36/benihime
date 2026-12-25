// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "benihime",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "benihime", targets: ["benihime"]),
        .executable(name: "benihime-pmset", targets: ["BenihimeHelper"])
    ],
    targets: [
        .target(
            name: "BenihimeDisplay",
            cSettings: [.unsafeFlags(["-fobjc-arc"])],
            linkerSettings: [.linkedFramework("CoreGraphics"), .linkedFramework("Foundation")]
        ),
        .target(name: "BenihimeCore", dependencies: ["BenihimeDisplay"]),
        .executableTarget(name: "benihime", dependencies: ["BenihimeCore"]),
        .executableTarget(name: "BenihimeHelper"),
        .testTarget(name: "BenihimeTests", dependencies: ["BenihimeCore", "benihime"])
    ],
    swiftLanguageModes: [.v5]
)
