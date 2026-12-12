// swift-tools-version:5.9
// Builds only the pure-Swift logic in Shared/ so it can be tested with
// `swift test` on macOS or Linux. The watch app itself is built in Xcode
// (see docs/BUILD.md).
import PackageDescription

let package = Package(
    name: "HangryCore",
    products: [.library(name: "HangryCore", targets: ["HangryCore"])],
    targets: [
        .target(name: "HangryCore", path: "Shared"),
        .testTarget(name: "HangryCoreTests", dependencies: ["HangryCore"],
                    path: "Tests/HangryCoreTests"),
    ]
)
