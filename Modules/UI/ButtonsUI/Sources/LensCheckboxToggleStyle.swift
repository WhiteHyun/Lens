import SwiftUI

public struct LensCheckboxToggleStyle: ToggleStyle {
  public init() {
  }

  public func makeBody(configuration: Configuration) -> some View {
    Toggle(configuration)
      .toggleStyle(.checkbox)
      .tint(LensSwitchToggleStyle.onColor)
  }
}

extension ToggleStyle where Self == LensCheckboxToggleStyle {
  public static var lensCheckbox: LensCheckboxToggleStyle {
    LensCheckboxToggleStyle()
  }
}
