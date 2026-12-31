import SwiftUI

public nonisolated enum RuleEditorPart: Hashable, Sendable {
  case header
  case field(RuleEditorField)
  case saveError
}

public struct RuleEditorPartBounds: PreferenceKey {
  public static let defaultValue: [RuleEditorPart: Anchor<CGRect>] = [:]

  public static func reduce(
    value: inout [RuleEditorPart: Anchor<CGRect>],
    nextValue: () -> [RuleEditorPart: Anchor<CGRect>],
  ) {
    value.merge(nextValue()) { first, _ in first }
  }
}

extension View {
  public func ruleEditorPart(_ part: RuleEditorPart) -> some View {
    transformAnchorPreference(key: RuleEditorPartBounds.self, value: .bounds) { $0[part] = $1 }
      .id(part)
  }
}

public struct RuleSaveErrorLabel: View {
  private let message: String

  public init(_ message: String) {
    self.message = message
  }

  public var body: some View {
    Label(message, systemImage: "exclamationmark.circle")
      .font(.caption)
      .foregroundStyle(Color.red)
      .fixedSize(horizontal: false, vertical: true)
      .ruleEditorPart(.saveError)
      .onAppear { AccessibilityNotification.Announcement(message).post() }
  }
}
