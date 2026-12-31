import AppKit
import SwiftUI

public nonisolated enum SyntaxRole: String, Sendable, CaseIterable, Codable {
  case plain
  case key
  case string
  case number
  case keyword
  case null
  case type
  case systemType
  case annotation
  case comment
  case docComment
  case punctuation

  @MainActor
  public var color: Color {
    _ = CodeColorSettings.shared.revision
    return Color(nsColor: nsColor)
  }

  public var nsColor: NSColor {
    CodeColorPalette.shared.color(for: self)
  }
}
