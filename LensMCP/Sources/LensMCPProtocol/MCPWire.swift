import Foundation

public enum MCPWire {
  public static let version = 4

  public enum Role: String, Sendable, Equatable {
    case app
    case mcp
    case cli
    case store
  }

  public enum Message: Sendable, Equatable {
    case hello(wire: Int, role: Role, bridgeVersion: String, client: ClientIdentity?, pid: Int32)
    case welcome(wire: Int, appVersion: String, access: ToolAccess)
    case access(ToolAccess)
    case reject(reason: String)
    case call(id: Int, tool: String, arguments: JSONValue)
    case result(id: Int, result: ToolResult)
  }

  public static func defaultSocketPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
    if let override = environment["LENS_CORE_SOCKET"], !override.isEmpty {
      return override
    }
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return support.appending(path: LensPreferences.dataFolder).appending(path: "core.sock")
      .path(percentEncoded: false)
  }
}

public struct ToolAccess: Sendable, Equatable {
  public var control: Bool
  public var fullTools: Bool

  public static let coreReadOnly: ToolAccess = .init(control: false, fullTools: false)

  public init(control: Bool, fullTools: Bool) {
    self.control = control
    self.fullTools = fullTools
  }

  init(_ message: JSONValue) {
    control = message["control_enabled"] == .bool(true)
    fullTools = message["full_tools"] == .bool(true)
  }
}

extension MCPWire.Message {
  public func encoded() -> Data {
    let value: JSONValue =
      switch self {
      case let .hello(wire, role, bridgeVersion, client, pid):
        [
          "type": "hello",
          "wire": .integer(wire),
          "role": .string(role.rawValue),
          "bridge_version": .string(bridgeVersion),
          "client": client.map { ["name": .string($0.name), "version": .string($0.version)] } ?? .null,
          "pid": .integer(Int(pid)),
        ]

      case let .welcome(wire, appVersion, access):
        [
          "type": "welcome",
          "wire": .integer(wire),
          "app_version": .string(appVersion),
          "control_enabled": .bool(access.control),
          "full_tools": .bool(access.fullTools),
        ]

      case let .access(access):
        ["type": "access", "control_enabled": .bool(access.control), "full_tools": .bool(access.fullTools)]

      case let .reject(reason):
        ["type": "reject", "reason": .string(reason)]

      case let .call(id, tool, arguments):
        ["type": "call", "id": .integer(id), "tool": .string(tool), "arguments": arguments]

      case let .result(id, result):
        result.requiresApp
          ? ["type": "result", "id": .integer(id), "result": result.jsonValue, "requiresApp": true]
          : ["type": "result", "id": .integer(id), "result": result.jsonValue]
      }
    return Data(value.encoded().utf8)
  }

  public static func decode(_ data: Data) -> MCPWire.Message? {
    guard let value = try? JSONValue.decode(data), let type = value["type"]?.stringValue else { return nil }
    switch type {
    case "hello":
      guard let wire = value["wire"]?.intValue else { return nil }
      let client = value["client"]?["name"]?.stringValue.map {
        ClientIdentity(name: $0, version: value["client"]?["version"]?.stringValue ?? "")
      }
      return .hello(
        wire: wire,
        role: value["role"]?.stringValue.flatMap(MCPWire.Role.init(rawValue:)) ?? .mcp,
        bridgeVersion: value["bridge_version"]?.stringValue ?? "",
        client: client,
        pid: Int32(value["pid"]?.intValue ?? 0),
      )

    case "welcome":
      guard let wire = value["wire"]?.intValue else { return nil }
      return .welcome(wire: wire, appVersion: value["app_version"]?.stringValue ?? "", access: ToolAccess(value))

    case "access":
      return .access(ToolAccess(value))

    case "reject":
      return .reject(reason: value["reason"]?.stringValue ?? "Lens refused the connection.")

    case "call":
      guard let id = value["id"]?.intValue, let tool = value["tool"]?.stringValue else { return nil }
      return .call(id: id, tool: tool, arguments: value["arguments"] ?? .null)

    case "result":
      guard let id = value["id"]?.intValue, var result = value["result"].flatMap(ToolResult.init(jsonValue:)) else {
        return nil
      }
      result.requiresApp = value["requiresApp"]?.boolValue ?? false
      return .result(id: id, result: result)

    default:
      return nil
    }
  }
}

extension MCPWire.Message {
  public var frame: WireFrame {
    WireFrame(header: encoded())
  }

  public init?(frame: WireFrame) {
    guard let message = Self.decode(frame.header) else { return nil }
    self = message
  }
}
