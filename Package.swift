// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "TranslateGemmaApp",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "TranslateGemmaKit", targets: ["TranslateGemmaKit"]),
        .executable(name: "TranslateGemmaApp", targets: ["TranslateGemmaApp"]),
        .executable(name: "BatchTest", targets: ["BatchTest"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift.git", from: "0.33.1"),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm.git", from: "3.33.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.4.0"),
        .package(url: "https://github.com/huggingface/swift-huggingface.git", from: "1.0.2"),
        .package(url: "https://github.com/nalexn/ViewInspector.git", from: "0.10.5"),
    ],
    targets: [
        .target(
            name: "TranslateGemmaKit",
            dependencies: [
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
            ]
        ),
        .executableTarget(
            name: "TranslateGemmaApp",
            dependencies: [
                "TranslateGemmaKit"
            ],
            exclude: [
                "Resources/Info.plist",
                "Resources/TranslateGemmaApp.entitlements"
            ],
            resources: [
                .process("Resources")
            ]
        ),
        .executableTarget(
            name: "BatchTest",
            dependencies: [
                "TranslateGemmaKit"
            ]
        ),
        .testTarget(
            name: "TranslateGemmaAppTests",
            dependencies: [
                "TranslateGemmaKit",
                .product(name: "ViewInspector", package: "ViewInspector"),
            ]
        ),
    ]
)
