// swift-tools-version:6.0
// llama.cpp, for Hush's on-device next-word prediction. The framework isn't committed: run
// scripts/setup-llama.sh once to download the official release and add a Simulator stub.
import PackageDescription

let package = Package(
    name: "Llama",
    platforms: [.iOS(.v18)],
    products: [.library(name: "Llama", targets: ["llama"])],
    targets: [.binaryTarget(name: "llama", path: "llama.xcframework")]
)
