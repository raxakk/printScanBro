// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "printScanBro",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "PSBScan"),
        .target(name: "PSBeSCL", dependencies: ["PSBScan"]),
        // The folder names differ from the product names: the file system
        // ignores case, so "psbscan" would collide with "PSBScan".
        .executableTarget(name: "psbscan", dependencies: ["PSBScan"], path: "Sources/CLI"),
        .executableTarget(name: "psbscand", dependencies: ["PSBScan", "PSBeSCL"], path: "Sources/Daemon"),
        // The tests live in "tests" (shared with the filter tests), not "Tests".
        .testTarget(name: "PSBScanTests", dependencies: ["PSBScan"], path: "tests/PSBScanTests"),
        .testTarget(name: "PSBeSCLTests", dependencies: ["PSBeSCL", "PSBScan"], path: "tests/PSBeSCLTests"),
    ]
)
