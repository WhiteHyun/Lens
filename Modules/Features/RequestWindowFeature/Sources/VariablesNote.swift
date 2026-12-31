import DesignTokens
import SwiftUI
import TooltipUI

struct VariablesNote: View {
  let set: [String]
  let missing: [String]
  let setValue: (String) -> Void

  var body: some View {
    ViewThatFits(in: .horizontal) {
      line
      ScrollView(.horizontal) { line }
        .scrollIndicators(.never)
    }
    .font(.appCaption)
    .lineLimit(1)
  }

  private var line: some View {
    HStack(spacing: AppLayout.Padding.md) {
      if !set.isEmpty {
        Label("Uses \(set.formatted(.list(type: .and)))", systemImage: "curlybraces")
          .foregroundStyle(.secondary)
          .lensTooltip(Self.explanation)
      }
      if !missing.isEmpty {
        HStack(spacing: AppLayout.Padding.xs) {
          Label("Not set:", systemImage: "exclamationmark.triangle")
            .lensTooltip(Self.explanation)
          ForEach(missing, id: \.self) { name in
            UnsetVariableButton(name: name) { setValue(name) }
          }
        }
        .foregroundStyle(Color.lensTextWarning)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("requestVariablesNotSet")
      }
    }
    .fixedSize()
  }

  private static let explanation: LocalizedStringResource =
    "Lens fills in {{name}} from the Space’s variables when it sends. A variable that isn’t set goes out as written."
}

private struct UnsetVariableButton: View {
  let name: String
  let action: () -> Void
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Text(verbatim: name)
        .underline(isHovered)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .lensTooltip("Set a Value")
    .accessibilityLabel("Set a value for \(name)")
    .accessibilityIdentifier("requestSetVariable")
  }
}
