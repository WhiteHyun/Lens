import Foundation

public struct ToolResult: Sendable, Equatable {
  public var texts: [String]
  public var isError: Bool
  public var requiresApp = false

  public init(texts: [String], isError: Bool = false) {
    self.texts = texts
    self.isError = isError
  }

  public static func error(_ message: String) -> ToolResult {
    ToolResult(texts: [message], isError: true)
  }

  public static func appRequired(_ tool: String) -> ToolResult {
    var result = ToolResult.error("\(tool) needs the Lens app, which isn't open. Open Lens, then try again.")
    result.requiresApp = true
    return result
  }

  public var jsonValue: JSONValue {
    [
      "content": .array(texts.map { ["type": "text", "text": .string($0)] }),
      "isError": .bool(isError),
    ]
  }

  public init?(jsonValue: JSONValue) {
    guard let content = jsonValue["content"]?.arrayValue else { return nil }
    texts = content.compactMap { $0["text"]?.stringValue }
    isError = jsonValue["isError"]?.boolValue ?? false
  }
}
