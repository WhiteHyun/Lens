import SwiftUI

public struct PressButtonStyle<Look: ButtonStyle>: PrimitiveButtonStyle {
  private let look: Look
  private let actsOnPress: Bool

  public init(_ look: Look, actsOnPress: Bool = true) {
    self.look = look
    self.actsOnPress = actsOnPress
  }

  public func makeBody(configuration: Configuration) -> some View {
    PressButton(look: look, actsOnPress: actsOnPress, configuration: configuration)
  }
}

private struct PressButton<Look: ButtonStyle>: View {
  @MainActor
  private final class Click {
    var hasActed = false
  }

  let look: Look
  let actsOnPress: Bool
  let configuration: PrimitiveButtonStyleConfiguration
  @State private var click: Click = .init()

  var body: some View {
    Button(role: configuration.role, action: released) { configuration.label }
      .buttonStyle(look)
      .onPress { _ in pressed() } ended: { click.hasActed = false }
  }

  private func pressed() {
    guard actsOnPress else { return }
    click.hasActed = true
    configuration.trigger()
  }

  private func released() {
    guard !click.hasActed else {
      click.hasActed = false
      return
    }
    configuration.trigger()
  }
}
