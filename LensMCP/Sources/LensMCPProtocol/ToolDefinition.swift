import Foundation

public struct ToolDefinition: Sendable, Equatable {
  public var name: String
  public var title: String?
  public var description: String
  public var inputSchema: JSONValue
  public var isReadOnly: Bool
  public var isDestructive: Bool
  public var isOpenWorld: Bool
  public var meta: [String: JSONValue]

  public init(
    name: String,
    title: String? = nil,
    description: String,
    inputSchema: JSONValue,
    isReadOnly: Bool = true,
    isDestructive: Bool = false,
    isOpenWorld: Bool = false,
    meta: [String: JSONValue] = [:],
  ) {
    self.name = name
    self.title = title
    self.description = description
    self.inputSchema = inputSchema
    self.isReadOnly = isReadOnly
    self.isDestructive = isDestructive
    self.isOpenWorld = isOpenWorld
    self.meta = meta
  }

  public var jsonValue: JSONValue {
    var annotations: [String: JSONValue] = [
      "readOnlyHint": .bool(isReadOnly),
      "openWorldHint": .bool(isOpenWorld),
    ]
    if !isReadOnly {
      annotations["destructiveHint"] = .bool(isDestructive)
    }
    var tool: [String: JSONValue] = [
      "name": .string(name),
      "description": .string(description),
      "inputSchema": inputSchema,
      "annotations": .object(annotations),
    ]
    if let title {
      tool["title"] = .string(title)
    }
    if !meta.isEmpty {
      tool["_meta"] = .object(meta)
    }
    return .object(tool)
  }
}

public struct ClientIdentity: Sendable, Equatable, Codable {
  public var name: String
  public var version: String

  public init(name: String, version: String) {
    self.name = name
    self.version = version
  }
}
