import DockUI
import Foundation
import SwiftUI

public enum DetailPresentation: Equatable, Sendable {
  case none
  case dock

  public static let dockSpring: Animation = DockMotion.spring
}
