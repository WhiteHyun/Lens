import LensFoundation
import SwiftUI

extension EnvironmentValues {
  @Entry public var templateVariables: TemplateVariables?
}

extension View {
  public func templateVariables(_ variables: TemplateVariables?) -> some View {
    environment(\.templateVariables, variables)
  }
}
