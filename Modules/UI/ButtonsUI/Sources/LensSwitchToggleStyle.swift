import SwiftUI

public struct LensSwitchToggleStyle: ToggleStyle {
  public static let onColor: Color = .green

  public init() {
  }

  public func makeBody(configuration: Configuration) -> some View {
    Toggle(configuration)
      .toggleStyle(.switch)
      .tint(Self.onColor)
      .allowsWindowActivationEvents(false)
  }
}

extension ToggleStyle where Self == LensSwitchToggleStyle {
  public static var lensSwitch: LensSwitchToggleStyle {
    LensSwitchToggleStyle()
  }
}
