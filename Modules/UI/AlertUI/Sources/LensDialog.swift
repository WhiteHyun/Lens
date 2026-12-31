import ButtonsUI
import DesignTokens
import MotionUI
import SwiftUI

struct DialogScreen<Panel: View>: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme

  let scrim: (ColorScheme) -> Color
  let inputGuard: DialogGuard?
  let onEscape: () -> Void
  @ViewBuilder let panel: () -> Panel

  var body: some View {
    ZStack {
      scrim(colorScheme)
        .ignoresSafeArea()
        .contentShape(Rectangle())

      panel()
        .disabled(isGuarded)
        .animation(.lensFade.unlessReduced(reduceMotion), value: isGuarded)
    }
    .buttonsIgnoreActivatingClick()
    .onExitCommand { escapePressed() }
  }

  private var isGuarded: Bool {
    inputGuard?.isOn == true
  }

  private func escapePressed() {
    guard !isGuarded else { return }
    onEscape()
  }
}

extension View {
  public func lensDialog(
    isPresented: Binding<Bool>,
    onEscape: @escaping () -> Void,
    onReturn: (() -> Void)? = nil,
    @ViewBuilder panel: @escaping () -> some View,
  ) -> some View {
    modifier(DialogOverlay(
      isPresented: isPresented,
      opensByItself: false,
      onEscape: onEscape,
      onReturn: onReturn,
    ) { _ in
      DialogScreen(scrim: AlertStyle.windowScrim, inputGuard: nil, onEscape: onEscape, panel: panel)
    })
  }

  public func lensDialog(
    isPresented: Binding<Bool>,
    opensByItself: Bool,
    onEscape: @escaping () -> Void,
    onReturn: @escaping () -> Void,
    @ViewBuilder panel: @escaping () -> some View,
  ) -> some View {
    modifier(DialogOverlay(
      isPresented: isPresented,
      opensByItself: opensByItself,
      onEscape: onEscape,
      onReturn: onReturn,
    ) { inputGuard in
      DialogScreen(scrim: AlertStyle.windowScrim, inputGuard: inputGuard, onEscape: onEscape, panel: panel)
    })
  }

  public func lensDialogPanel(width: CGFloat) -> some View {
    modifier(DialogPanelChrome(width: width))
  }
}

private struct DialogPanelChrome: ViewModifier {
  @Environment(\.colorScheme) private var colorScheme
  let width: CGFloat

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: AlertStyle.cornerRadius, style: .continuous)
    content
      .frame(width: width, alignment: .leading)
      .background(LensInk.panel(colorScheme), in: shape)
      .clipShape(shape)
      .overlay { shape.strokeBorder(LensInk.color(0.1, scheme: colorScheme), lineWidth: 1) }
      .padding(32)
  }
}

extension EnvironmentValues {
  @Entry var dialogButtonsFillWidth = false
}

public struct LensDialogButtonStyle: ButtonStyle {
  public let role: AlertAction.Role
  public let shortcut: AlertAction.Shortcut

  public init(role: AlertAction.Role, shortcut: AlertAction.Shortcut = .none) {
    self.role = role
    self.shortcut = shortcut
  }

  // SwiftUI: a shortcut set in `makeBody` lands on the label, and Return never presses the button.
  public func makeBody(configuration: Configuration) -> some View {
    DialogButtonBody(style: self, configuration: configuration)
  }
}

extension View {
  public func lensDialogButton(role: AlertAction.Role, shortcut: AlertAction.Shortcut = .none) -> some View {
    buttonStyle(LensDialogButtonStyle(role: role, shortcut: shortcut))
      .keyboardShortcut(shortcut.keyboardShortcut)
  }
}

private struct DialogButtonBody: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dialogButtonsFillWidth) private var fillsWidth
  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  let style: LensDialogButtonStyle
  let configuration: ButtonStyleConfiguration

  var body: some View {
    let colors = AlertPalette(scheme: colorScheme).button(style.role, hovered: isHovered)
    HStack(spacing: AlertStyle.titleToKeycap) {
      configuration.label
        .font(AlertStyle.buttonFont)
        .lineLimit(1)
        .truncationMode(.middle)
      AlertKeycap(shortcut: style.shortcut, color: colors.hint)
    }
    .foregroundStyle(colors.foreground)
    .padding(.horizontal, AlertStyle.buttonHorizontalPadding)
    .frame(maxWidth: fillsWidth ? .infinity : nil)
    .frame(height: AlertStyle.buttonHeight)
    .background(colors.background, in: AlertStyle.buttonShape)
    .overlay {
      if configuration.isPressed {
        AlertStyle.buttonShape.fill(LensInk.pressedOverlay(onInkFill: style.role == .primary, scheme: colorScheme))
      }
    }
    .opacity(isEnabled ? 1 : 0.42)
    .contentShape(AlertStyle.buttonShape)
    .allowsWindowActivationEvents(false)
    .onHover { isHovered = $0 }
  }
}

public struct LensFieldStyle: TextFieldStyle {
  public var font: Font

  public init(font: Font = .system(size: 13)) {
    self.font = font
  }

  public func _body(configuration: TextField<Self._Label>) -> some View {
    FieldBody(font: font) { configuration }
  }
}

private struct FieldBody<Field: View>: View {
  @Environment(\.colorScheme) private var colorScheme
  @FocusState private var isFocused: Bool
  let font: Font
  @ViewBuilder let field: () -> Field

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    field()
      .textFieldStyle(.plain)
      .font(font)
      .focused($isFocused)
      .padding(.horizontal, 10)
      .frame(minHeight: 30)
      .background(LensInk.panel(colorScheme), in: shape)
      .overlay {
        shape.strokeBorder(LensInk.color(isFocused ? 0.32 : 0.12, scheme: colorScheme), lineWidth: 1)
      }
      .contentShape(shape)
      .onTapGesture { isFocused = true }
  }
}

extension TextFieldStyle where Self == LensFieldStyle {
  public static var lensField: LensFieldStyle {
    LensFieldStyle()
  }

  public static func lensField(font: Font) -> LensFieldStyle {
    LensFieldStyle(font: font)
  }
}
