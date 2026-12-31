import SwiftUI

public enum SetupMotion {
  public nonisolated enum Direction: Equatable, Sendable {
    case forward
    case back

    var incomingOffset: CGFloat {
      self == .forward ? 400 : -400
    }

    var outgoingOffset: CGFloat {
      -incomingOffset
    }
  }

  public static let title: Animation = .spring(response: 0.4, dampingFraction: 0.8)
  public static let description: Animation = .spring(response: 0.5, dampingFraction: 0.8)
  public static let button: Animation = .spring(response: 0.3, dampingFraction: 0.45)
  public static let titleLineSpacing = 36 - NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: 35, weight: .bold))
  public static let bodyLineSpacing = 21 - NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: 15))

  public static func prefersReducedMotion(systemPreference: Bool) -> Bool {
    #if DEBUG
    let environment = ProcessInfo.processInfo.environment
    if
      environment["LENS_TEST_ISOLATION"] == "1",
      environment["LENS_UI_TESTING"] == "1",
      ["fresh", "ready"].contains(environment["LENS_SETUP_FIXTURE"]),
      environment["LENS_SETUP_REDUCE_MOTION"] == "1" {
      return true
    }
    #endif
    return systemPreference
  }

  public static func transition(_ direction: Direction, reduceMotion: Bool) -> AnyTransition {
    guard !reduceMotion else { return .identity }
    return .asymmetric(
      insertion: .offset(x: direction.incomingOffset),
      removal: .offset(x: direction.outgoingOffset),
    )
  }
}

public struct SetupProgressionButtonStyle: ButtonStyle {
  public init() {
  }

  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

  private var reduceMotion: Bool {
    SetupMotion.prefersReducedMotion(systemPreference: systemReduceMotion)
  }

  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  public func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .contentShape(Rectangle())
      .scaleEffect(reduceMotion || !isEnabled ? 1 : configuration.isPressed ? 0.98 : isHovered ? 1.02 : 1)
      .onHover { isHovered = $0 }
      .animation(reduceMotion ? nil : SetupMotion.button, value: configuration.isPressed)
      .animation(reduceMotion ? nil : SetupMotion.button, value: isHovered)
  }
}

public nonisolated struct SetupScallopedEdge: Shape {
  public init() {
  }

  public func path(in rect: CGRect) -> Path {
    let count = max(1, Int((rect.height / 17).rounded()))
    let pitch = rect.height / CGFloat(count)
    let quarter = pitch / 4
    var path = Path()
    path.move(to: CGPoint(x: rect.maxX, y: rect.maxY))
    path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
    path.addLine(to: rect.origin)
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
    for index in 0 ..< count {
      let top = rect.minY + CGFloat(index) * pitch
      let middle = top + pitch / 2
      let bottom = top + pitch
      path.addCurve(
        to: CGPoint(x: rect.maxX - 4, y: middle),
        control1: CGPoint(x: rect.maxX, y: top + quarter),
        control2: CGPoint(x: rect.maxX - 4, y: middle - quarter),
      )
      path.addCurve(
        to: CGPoint(x: rect.maxX, y: bottom),
        control1: CGPoint(x: rect.maxX - 4, y: middle + quarter),
        control2: CGPoint(x: rect.maxX, y: bottom - quarter),
      )
    }
    path.closeSubpath()
    return path
  }
}
