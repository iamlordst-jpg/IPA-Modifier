// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "IPACore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "IPACore", targets: ["IPACore"])],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.19"),
        .package(url: "https://github.com/xtool-org/xtool-core", .upToNextMinor(from: "1.5.0")),
    ],
    targets: [
        .target(
            name: "ZSignBridge",
            dependencies: [.product(name: "OpenSSL", package: "xtool-core")],
            exclude: ["zsign/LICENSE"],
            cxxSettings: [.headerSearchPath("zsign"), .headerSearchPath("zsign/common")]
        ),
        .target(name: "IPACore", dependencies: ["ZSignBridge", .product(name: "ZIPFoundation", package: "ZIPFoundation")]),
        .testTarget(name: "IPACoreTests", dependencies: ["IPACore"]),
    ],
    cxxLanguageStandard: .cxx17
)
