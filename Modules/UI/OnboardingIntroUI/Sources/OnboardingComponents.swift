import DesignTokens
import SwiftUI

public struct PressableButtonStyle: ButtonStyle {
  public init(
    hoverScale: CGFloat = 1.05,
    pressScale: CGFloat = 0.95,
    hoverBacking: Bool = false,
  ) {
    self.hoverScale = hoverScale
    self.pressScale = pressScale
    self.hoverBacking = hoverBacking
  }

  var hoverScale: CGFloat = 1.05
  var pressScale: CGFloat = 0.95
  var hoverBacking = false

  public func makeBody(configuration: Configuration) -> some View {
    PressableBody(
      configuration: configuration,
      hoverScale: hoverScale,
      pressScale: pressScale,
      hoverBacking: hoverBacking,
    )
  }

  private struct PressableBody: View {
    let configuration: Configuration
    let hoverScale: CGFloat
    let pressScale: CGFloat
    let hoverBacking: Bool

    @State private var hovering = false

    var body: some View {
      configuration.label
        .padding(hoverBacking ? 6 : 0)
        .background {
          if hoverBacking {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
              .fill(.primary.opacity(hovering ? 0.09 : 0))
          }
        }
        .contentShape(Rectangle())
        .scaleEffect(configuration.isPressed ? pressScale : (hovering ? hoverScale : 1))
        .animation(.spring(response: 0.28, dampingFraction: 0.65), value: configuration.isPressed)
        .animation(.easeOut(duration: 0.16), value: hovering)
        .onHover { hovering = $0 }
    }
  }
}

extension ButtonStyle where Self == PressableButtonStyle {
  public static var pressable: PressableButtonStyle {
    PressableButtonStyle()
  }

  public static func pressable(hover: CGFloat, press: CGFloat) -> PressableButtonStyle {
    PressableButtonStyle(hoverScale: hover, pressScale: press)
  }

  public static var pressableBacked: PressableButtonStyle {
    PressableButtonStyle(hoverBacking: true)
  }
}

public nonisolated struct SawtoothTrailingEdge: Shape {
  var tooth: CGFloat = 7
  var period: CGFloat = 18

  public func path(in rect: CGRect) -> Path {
    var path = Path()
    let edge = rect.maxX - tooth
    path.move(to: CGPoint(x: rect.minX, y: rect.minY))
    path.addLine(to: CGPoint(x: edge, y: rect.minY))

    var y = rect.minY
    var out = true
    while y < rect.maxY {
      let nextY = min(y + period / 2, rect.maxY)
      path.addLine(to: CGPoint(x: out ? rect.maxX : edge, y: nextY))
      y = nextY
      out.toggle()
    }

    path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
    path.closeSubpath()
    return path
  }
}

public struct StatusCheckRow: View {
  public init(
    text: String,
    done: Bool,
  ) {
    self.text = text
    self.done = done
  }

  let text: String
  let done: Bool

  public var body: some View {
    HStack(spacing: 10) {
      Image(systemName: done ? "checkmark.circle.fill" : "circle")
        .font(.system(size: 15))
        .foregroundStyle(done ? Color.lensFillSuccess : Color.lensTextQuaternary)
      Text(text)
        .font(.lensSubtextLarge)
        .foregroundStyle(Color.lensTextSecondary)
      Spacer(minLength: 0)
    }
  }
}

public struct LensMark: View {
  public init() {
  }

  public static let bounds: CGRect = .init(x: 192, y: 152, width: 640, height: 720)
  public static let aspectRatio = bounds.width / bounds.height

  private static let upperPane = Path { path in
    path.move(to: CGPoint(x: 440, y: 152))
    path.addCurve(
      to: CGPoint(x: 192, y: 400),
      control1: CGPoint(x: 303.033, y: 152),
      control2: CGPoint(x: 192, y: 263.033),
    )
    path.addCurve(
      to: CGPoint(x: 440, y: 648),
      control1: CGPoint(x: 192, y: 536.967),
      control2: CGPoint(x: 303.033, y: 648),
    )
    path.addCurve(
      to: CGPoint(x: 524, y: 640),
      control1: CGPoint(x: 468, y: 648),
      control2: CGPoint(x: 496, y: 645),
    )
    path.addLine(to: CGPoint(x: 524, y: 610))
    path.addLine(to: CGPoint(x: 486, y: 610))
    path.addCurve(
      to: CGPoint(x: 440, y: 564),
      control1: CGPoint(x: 460.595, y: 610),
      control2: CGPoint(x: 440, y: 589.405),
    )
    path.addLine(to: CGPoint(x: 440, y: 152))
    path.closeSubpath()
  }

  private static let lowerPane = Path { path in
    path.move(to: CGPoint(x: 500, y: 386))
    path.addCurve(
      to: CGPoint(x: 832, y: 629),
      control1: CGPoint(x: 683.363, y: 386),
      control2: CGPoint(x: 832, y: 494.794),
    )
    path.addCurve(
      to: CGPoint(x: 584, y: 872),
      control1: CGPoint(x: 832, y: 763.206),
      control2: CGPoint(x: 720.967, y: 872),
    )
    path.addLine(to: CGPoint(x: 584, y: 598))
    path.addCurve(
      to: CGPoint(x: 536, y: 550),
      control1: CGPoint(x: 584, y: 571.494),
      control2: CGPoint(x: 562.506, y: 550),
    )
    path.addLine(to: CGPoint(x: 500, y: 550))
    path.addLine(to: CGPoint(x: 500, y: 386))
    path.closeSubpath()
  }

  public static func panes(in size: CGSize) -> [Path] {
    let scale = min(size.width / bounds.width, size.height / bounds.height)
    let transform = CGAffineTransform(
      a: scale,
      b: 0,
      c: 0,
      d: scale,
      tx: (size.width - bounds.width * scale) / 2 - bounds.minX * scale,
      ty: (size.height - bounds.height * scale) / 2 - bounds.minY * scale,
    )
    return [upperPane.applying(transform), lowerPane.applying(transform)]
  }

  public var body: some View {
    Canvas { context, size in
      let colors = [
        Color(red: 0.66, green: 0.67, blue: 0.93),
        Color(red: 0.72, green: 0.80, blue: 0.92),
      ]
      for (pane, color) in zip(Self.panes(in: size), colors) {
        context.fill(pane, with: .color(color))
      }
    }
  }
}

public struct LensMarkGlyph: View {
  public init(
    height: CGFloat
  ) {
    self.height = height
  }

  var height: CGFloat

  public var body: some View {
    LensMark()
      .frame(width: height * LensMark.aspectRatio, height: height)
  }
}
