import DesignTokens
import SwiftUI

public struct CodeColorPreview: View {
  public init() {
  }

  public var body: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      pane(.light)
      pane(.dark)
    }
  }

  private func pane(_ mode: CodeColorTheme.Appearance) -> some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text(Self.json)
      Text(Self.swift)
    }
    .font(.appMonoSmall)
    .lineSpacing(2)
    .fixedSize()
    .padding(AppLayout.Padding.md)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .background(Color.lensBackgroundDefault, in: Self.shape)
    .overlay(Self.shape.strokeBorder(Color.lensBorderDefault))
    .clipShape(Self.shape)
    .environment(\.colorScheme, mode == .dark ? .dark : .light)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(mode == .dark ? "Dark mode preview" : "Light mode preview")
  }

  private static let shape: RoundedRectangle = .init(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous)

  private static var json: AttributedString {
    let lines: [[(String, SyntaxRole)]] = [
      [("{", .punctuation)],
      [("  ", .plain), ("\"id\"", .key), (": ", .punctuation), ("1024", .number), (",", .punctuation)],
      [("  ", .plain), ("\"name\"", .key), (": ", .punctuation), ("\"Lens\"", .string), (",", .punctuation)],
      [("  ", .plain), ("\"isPublic\"", .key), (": ", .punctuation), ("true", .keyword), (",", .punctuation)],
      [("  ", .plain), ("\"owner\"", .key), (": ", .punctuation), ("null", .null)],
      [("}", .punctuation)],
    ]
    var text = AttributedString()
    for (index, line) in lines.enumerated() {
      for (part, role) in line {
        var piece = AttributedString(part)
        piece.foregroundColor = role.color
        if role == .key {
          piece.inlinePresentationIntent = .stronglyEmphasized
        }
        text.append(piece)
      }
      if index < lines.count - 1 {
        text.append(AttributedString("\n"))
      }
    }
    return text
  }

  private static var swift: AttributedString {
    let lines = [
      "/// A project.",
      "struct Project: Codable {",
      "  let id: Int // 1024",
      "  let owner: Owner?",
      "}",
    ]
    var text = AttributedString()
    for (index, line) in lines.enumerated() {
      text.append(CodeSyntaxHighlighter.attributed(line, language: .swift))
      if index < lines.count - 1 {
        text.append(AttributedString("\n"))
      }
    }
    return text
  }
}
