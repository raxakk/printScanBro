// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "printScanBro",
    platforms: [.macOS(.v13)],
    products: [
        // The programs are named by these products. Their targets have other
        // names: a target "psbscan" would share its build folder with the
        // library "PSBScan" on file systems that ignore case.
        .executable(name: "psbscan", targets: ["ScanCLI"]),
        .executable(name: "psbscand", targets: ["ScanDaemon"]),
    ],
    targets: [
        .target(name: "PSBScan"),
        .target(name: "PSBeSCL", dependencies: ["PSBScan"]),
        .executableTarget(name: "ScanCLI", dependencies: ["PSBScan"], path: "Sources/CLI"),
        .executableTarget(name: "ScanDaemon", dependencies: ["PSBScan", "PSBeSCL"], path: "Sources/Daemon"),
        // The tests live in "tests" (shared with the filter tests), not "Tests".
        .testTarget(name: "PSBScanTests", dependencies: ["PSBScan"], path: "tests/PSBScanTests"),
        .testTarget(name: "PSBeSCLTests", dependencies: ["PSBeSCL", "PSBScan"], path: "tests/PSBeSCLTests"),
    ]
)
