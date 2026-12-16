// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "echo_platform",
    platforms: [.iOS(.v15)],
    products: [.library(name: "echo-platform", targets: ["echo_platform"])],
    dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
    targets: [
        .target(name: "EchoAudioDSP", linkerSettings: [
            .linkedFramework("AVFoundation"),
            .linkedFramework("MediaToolbox")
        ]),
        .target(name: "echo_platform", dependencies: [
            "EchoAudioDSP",
            .product(name: "FlutterFramework", package: "FlutterFramework")
        ])
    ],
    cxxLanguageStandard: .cxx17
)
