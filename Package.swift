// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ESQMulti",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure protocol / data-format code, no UI, no CoreMIDI.
        .target(name: "ESQCore", path: "Sources/ESQCore"),
        // The SwiftUI + CoreMIDI app.
        .executableTarget(name: "ESQMulti", dependencies: ["ESQCore"], path: "Sources/ESQMulti"),
        // Command-line self test of the encoders/parsers (no XCTest needed).
        // Virtual "Fake ESQ-1" MIDI device for testing without hardware.
        .executableTarget(name: "FakeESQ", dependencies: ["ESQCore"], path: "Sources/FakeESQ"),
        .executableTarget(name: "ESQSelfTest", dependencies: ["ESQCore"], path: "Sources/ESQSelfTest"),
    ]
)
