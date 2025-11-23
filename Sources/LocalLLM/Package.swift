// swift-tools-version:5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "LocalLLM",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "LocalLLM",
            targets: ["LocalLLM"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/Alamofire/Alamofire.git", from: "5.8.0")
    ],
    targets: [
        .target(
            name: "LocalLLM",
            dependencies: ["Alamofire"],
            path: ".",
            exclude: ["Package.swift", "README.md"],
            sources: [
                "Models",
                "Providers",
                "UI",
                "LocalLLMManager.swift"
            ]
        )
    ]
)
