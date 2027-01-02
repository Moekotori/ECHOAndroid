#!/usr/bin/env bash
# Fast checks on macOS or Linux. This does not replace an Xcode build.
set -euo pipefail
cd "$(dirname "$0")/.."
package=packages/echo_platform/ios/echo_platform
src="$package/Sources/echo_platform"
dsp="$package/Sources/EchoAudioDSP"
tests="$package/Tests/echo_platformTests"
work="$(mktemp -d "${TMPDIR:-/tmp}/echo-ios-check.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT

swiftc -frontend -parse -swift-version 5 "$src"/*.swift "$tests"/*.swift ios/Runner/*.swift
"${CXX:-c++}" -std=c++17 -I"$dsp/include" "$dsp/EchoPCM.cpp" \
    packages/echo_platform/ios/tests/pcm_smoke.cpp -o "$work/pcm-check"
"$work/pcm-check"

# Build the Foundation-only sources independently of FlutterFramework, UIKit
# and AVFoundation. Copy the actual tests so SwiftPM discovers new methods.
mkdir -p "$work/Sources/echo_platform" "$work/Tests/echo_platformTests"
for unit in IosAudioSessionPolicy IosShuffleOrder IosFolderImport IosCueSheet IosTrackMoments; do
    cp "$src/$unit.swift" "$work/Sources/echo_platform/"
    cp "$tests/${unit}Tests.swift" "$work/Tests/echo_platformTests/"
done
cp "$src"/IosBroadcast{Directory,Request,Store}.swift "$src/IosPodcastFeed.swift" "$work/Sources/echo_platform/"
cp "$tests/IosBroadcastTests.swift" "$work/Tests/echo_platformTests/"
cat > "$work/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "EchoNativeChecks",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "echo_platform"),
        .testTarget(name: "echo_platformTests", dependencies: ["echo_platform"])
    ]
)
SWIFT
swift test --package-path "$work" --jobs 4
