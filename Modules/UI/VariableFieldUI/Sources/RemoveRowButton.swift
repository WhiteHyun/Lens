import ButtonsUI
import SwiftUI
import TooltipUI

public struct RemoveRowButton: View {
  private let title: LocalizedStringResource
  private let action: () -> Void

  public init(_ title: LocalizedStringResource, action: @escaping () -> Void) {
    self.title = title
    self.action = action
  }

  public var body: some View {
    Button(action: clicked) {
      Image(systemName: "minus.circle.fill")
        .foregroundStyle(.secondary)
        .accessibilityLabel(Text(title))
    }
    .buttonStyle(.plain)
    .allowsWindowActivationEvents(false)
    .lensTooltip(title)
  }

  private func clicked() {
    SecondClickGuard.shared.start()
    action()
  }
}
