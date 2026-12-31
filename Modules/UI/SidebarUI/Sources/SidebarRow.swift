import DesignTokens
import MotionUI
import SwiftUI

extension View {
  public func sidebarRowContent() -> some View {
    padding(SidebarMetrics.rowInsets)
      .frame(maxWidth: .infinity, minHeight: SidebarMetrics.rowHeight, alignment: .leading)
      .contentShape(Rectangle())
  }

  public func sidebarRow(
    depth: Int,
    selected: Bool,
    alone: Bool = false,
    pressed: Bool = false,
    receiving: Bool = false,
  ) -> some View {
    modifier(SidebarRow(depth: depth, selected: selected, alone: alone, pressed: pressed, receiving: receiving))
  }

  public func sidebarSink() -> some View {
    modifier(SidebarSinkingHeader())
  }

  public func sidebarGroup(expanded: Bool, first: Bool = true, last: Bool = true) -> some View {
    let insets = SidebarMetrics.groupInsets(expanded: expanded, first: first, last: last)
    let spacing = first ? SidebarMetrics.groupSpacing : 0
    return padding(.horizontal, SidebarMetrics.cardInset)
      .padding(.top, insets.top - spacing)
      .padding(.bottom, insets.bottom)
      .background {
        if expanded {
          let radius = SidebarMetrics.cardRadius
          SidebarCard()
            .padding(.top, first ? 0 : -2 * radius)
            .padding(.bottom, last ? 0 : -2 * radius)
            .clipped()
            .allowsHitTesting(false)
        }
      }
      .padding(.top, spacing)
  }
}

public struct SidebarCard: View {
  public init() {
  }

  public var body: some View {
    RoundedRectangle(cornerRadius: SidebarMetrics.cardRadius, style: .continuous)
      .fill(SidebarFill.rest)
      .strokeBorder(SidebarFill.hairline, lineWidth: 0.5)
  }
}

private struct SidebarRow: ViewModifier {
  let depth: Int
  let selected: Bool
  let alone: Bool
  let pressed: Bool
  let receiving: Bool
  @State private var isHovering = false
  @State private var isButtonPressed = false

  private var isPressed: Bool {
    pressed || isButtonPressed
  }

  func body(content: Content) -> some View {
    content
      .background {
        SidebarHighlight(
          state: selected ? .selected : isPressed ? .pressed : isHovering || receiving ? .hovered : nil,
          radius: alone ? SidebarMetrics.tileRadius : SidebarMetrics.rowRadius,
        )
        .padding(.horizontal, alone ? -SidebarMetrics.cardInset : 0)
        .animation(.lensHover, value: isHovering)
        .animation(pressed || selected ? nil : .lensHover, value: isPressed)
        .animation(.lensHover, value: receiving)
      }
      .modifier(SidebarSink(isPressed: isPressed))
      .onHover { isHovering = $0 }
      .onPreferenceChange(SidebarPressedKey.self) { isButtonPressed = $0 }
      .padding(.leading, CGFloat(depth) * SidebarMetrics.indent)
  }
}

private struct SidebarSinkingHeader: ViewModifier {
  @State private var isPressed = false

  func body(content: Content) -> some View {
    content
      .modifier(SidebarSink(isPressed: isPressed))
      .onPreferenceChange(SidebarPressedKey.self) { isPressed = $0 }
  }
}

private struct SidebarSink: ViewModifier {
  private static let scale = 0.992

  let isPressed: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content
      .scaleEffect(isPressed && !reduceMotion ? Self.scale : 1)
      .animation(.sidebarPress.unlessReduced(reduceMotion), value: isPressed)
  }
}

struct SidebarHighlight: View {
  enum State { case hovered, pressed, selected }

  let state: State?
  let radius: CGFloat
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
      .fill(fill)
      .shadow(color: .black.opacity(state == .selected && colorScheme == .light ? 0.08 : 0), radius: 3, y: 1)
  }

  private var fill: Color {
    switch state {
    case .selected: SidebarFill.selected
    case .pressed: SidebarFill.pressed
    case .hovered: SidebarFill.hovered
    case nil: .clear
    }
  }
}

public struct SidebarRowButtonStyle: ButtonStyle {
  public init() {
  }

  public func makeBody(configuration: Configuration) -> some View {
    configuration.label.preference(key: SidebarPressedKey.self, value: configuration.isPressed)
  }
}

extension ButtonStyle where Self == SidebarRowButtonStyle {
  public static var sidebarRow: Self {
    Self()
  }
}

private struct SidebarPressedKey: PreferenceKey {
  static let defaultValue = false

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

public struct SidebarDisclosure: View {
  let expanded: Bool

  public init(expanded: Bool) {
    self.expanded = expanded
  }

  public var body: some View {
    Image(systemName: "chevron.right")
      .font(.system(size: 9, weight: .semibold))
      .foregroundStyle(SidebarInk.quiet)
      .rotationEffect(.degrees(expanded ? 90 : 0))
      .frame(width: 16, height: 28)
      .contentShape(Rectangle())
  }
}

public struct SidebarRevealButton: View {
  let action: () -> Void

  public init(action: @escaping () -> Void) {
    self.action = action
  }

  public var body: some View {
    Button(action: action) {
      Circle()
        .fill(.tint)
        .strokeBorder(.white, lineWidth: 1)
        .frame(width: 8, height: 8)
        .frame(width: 20, height: 20)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}
