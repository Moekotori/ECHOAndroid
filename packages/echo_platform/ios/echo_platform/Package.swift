// swift-tools-version: 5.9
import PackageDescription
import Foundation

let cueFramework = "Vendor/EchoCueFFmpeg.xcframework"
let withCue = FileManager.default.fileExists(atPath: URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().appendingPathComponent(cueFramework).appendingPathComponent("Info.plist").path)
let cueDependencies: [Target.Dependency] = withCue ? ["EchoCueFFmpeg"] : []
let cueTargets: [Target] = withCue ? [.binaryTarget(name: "EchoCueFFmpeg", path: cueFramework)] : []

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
        .target(name: "echo_platform", dependencies: cueDependencies + [
            "EchoAudioDSP",
            .product(name: "FlutterFramework", package: "FlutterFramework")
        ], resources: [.process("PrivacyInfo.xcprivacy")]),
        .testTarget(name: "echo_platformTests", dependencies: ["echo_platform"])
    ] + cueTargets,
    cxxLanguageStandard: .cxx17
)
