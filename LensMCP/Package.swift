// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "LensMCP",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "LensMCPProtocol", targets: ["LensMCPProtocol"]),
    .library(name: "LensMCPServer", targets: ["LensMCPServer"]),
    .library(name: "LensMCPBridge", targets: ["LensMCPBridge"]),
    .executable(name: "lens-mcp-dev", targets: ["lens-mcp-dev"]),
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-log.git", from: "1.6.0"),
    .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "1.0.0"),
    .package(path: "../ProxyEngine"),
  ],
  targets: [
    .target(name: "LensMCPProtocol"),
    .target(
      name: "LensMCPServer",
      dependencies: [
        "LensMCPProtocol",
        .product(name: "ProxyEngine", package: "ProxyEngine"),
      ],
      resources: [.copy("Resources/SKILL.md")],
    ),
    .target(
      name: "LensMCPBridge",
      dependencies: [
        "LensMCPProtocol",
        .product(name: "MCP", package: "swift-sdk"),
        .product(name: "Logging", package: "swift-log"),
      ],
    ),
    .executableTarget(name: "lens-mcp-dev", dependencies: ["LensMCPBridge"]),
    .testTarget(name: "LensMCPProtocolTests", dependencies: ["LensMCPProtocol"]),
    .testTarget(name: "LensMCPBridgeTests", dependencies: ["LensMCPBridge", "LensMCPProtocol"]),
    .testTarget(
      name: "LensMCPServerTests",
      dependencies: [
        "LensMCPServer",
        .product(name: "ProxyEngine", package: "ProxyEngine"),
      ],
    ),
    .testTarget(
      name: "LensMCPIntegrationTests",
      dependencies: [
        "LensMCPServer",
        "LensMCPBridge",
        .product(name: "MCP", package: "swift-sdk"),
        .product(name: "ProxyEngine", package: "ProxyEngine"),
      ],
    ),
  ],
)
