// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "ProxyEngine",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "ProxyEngine", targets: ["ProxyEngine"])
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-nio.git", from: "2.100.0"),
    .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.29.0"),
    .package(url: "https://github.com/apple/swift-certificates.git", from: "1.6.0"),
    .package(url: "https://github.com/apple/swift-crypto.git", from: "4.0.0"),
    .package(url: "https://github.com/apple/swift-log.git", from: "1.6.0"),
    .package(url: "https://github.com/f-meloni/SwiftBrotli.git", exact: "0.1.0"),
    .package(url: "https://github.com/facebook/zstd.git", exact: "1.5.7"),
  ],
  targets: [
    .target(
      name: "BrotliStreamingSupport",
      dependencies: [.product(name: "SwiftBrotli", package: "SwiftBrotli")],
    ),
    .target(
      name: "ProxyEngine",
      dependencies: [
        "BrotliStreamingSupport",
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "NIOPosix", package: "swift-nio"),
        .product(name: "NIOHTTP1", package: "swift-nio"),
        .product(name: "NIOTLS", package: "swift-nio"),
        .product(name: "NIOWebSocket", package: "swift-nio"),
        .product(name: "NIOSSL", package: "swift-nio-ssl"),
        .product(name: "X509", package: "swift-certificates"),
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "Logging", package: "swift-log"),
        .product(name: "SwiftBrotli", package: "SwiftBrotli"),
        .product(name: "libzstd", package: "zstd"),
      ],
    ),
    .testTarget(
      name: "ProxyEngineTests",
      dependencies: [
        "ProxyEngine",
        .product(name: "NIOEmbedded", package: "swift-nio"),
        .product(name: "NIOTLS", package: "swift-nio"),
        .product(name: "NIOSSL", package: "swift-nio-ssl"),
        .product(name: "X509", package: "swift-certificates"),
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "SwiftBrotli", package: "SwiftBrotli"),
        .product(name: "libzstd", package: "zstd"),
      ],
      swiftSettings: [
        .enableExperimentalFeature("StrictConcurrency")
      ],
    ),
  ],
)
