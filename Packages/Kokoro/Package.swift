// swift-tools-version: 5.10
//
// Vendored Kokoro-82M inference for Mi Speaks. See NOTICE for provenance and
// the list of local modifications.
//
// Vendored rather than consumed as a remote package for three reasons: the
// upstream manifest declares macOS only and Mi Speaks needs iOS; a shipping
// App Store build should not depend on a third-party repository staying
// reachable; and the engine needs small local patches that are easier to own
// here than to carry as a fork.

import PackageDescription

let package = Package(
    name: "Kokoro",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "Kokoro", targets: ["Kokoro"]),
        .library(name: "Misaki", targets: ["Misaki"]),
    ],
    dependencies: [
        // Apple's MLX. Pinned exactly: MLX moves fast and a silent minor bump
        // would change the numbers the engine was measured against.
        .package(url: "https://github.com/ml-explore/mlx-swift.git", exact: "0.31.3"),
    ],
    targets: [
        .target(
            name: "Misaki",
            resources: [.process("Resources")]
        ),
        .target(
            name: "Kokoro",
            dependencies: [
                "Misaki",
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXFast", package: "mlx-swift"),
                .product(name: "MLXNN", package: "mlx-swift"),
            ]
        ),
    ]
)
