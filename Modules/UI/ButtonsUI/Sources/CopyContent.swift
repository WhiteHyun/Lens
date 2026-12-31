import AppKit

public nonisolated enum CopyContent: Equatable, Sendable {
  case text(String)
  case picture([TypedData])

  public struct TypedData: Equatable, Sendable {
    public let type: String
    public let data: Data

    public init(type: String, data: Data) {
      self.type = type
      self.data = data
    }
  }

  @MainActor
  public func write(to pasteboard: NSPasteboard) {
    pasteboard.clearContents()
    switch self {
    case let .text(text):
      pasteboard.setString(text, forType: .string)

    case let .picture(types):
      let item = NSPasteboardItem()
      for typed in types {
        item.setData(typed.data, forType: NSPasteboard.PasteboardType(typed.type))
      }
      pasteboard.writeObjects([item])
    }
  }
}
