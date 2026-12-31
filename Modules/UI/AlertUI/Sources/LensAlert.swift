import AppKit
import DesignTokens
import LensFoundation
import MotionUI
import SwiftUI

extension EnvironmentValues {
  @Entry public var lensAppColorScheme: ColorScheme?
}

public struct AlertAction: Identifiable {
  public enum Role {
    case secondary
    case primary
    case destructive
  }

  public enum Shortcut {
    case none
    case cancel
    case `return`
    case commandReturn
  }

  public let id: UUID = .init()
  public var title: String
  public var role: Role
  public var shortcut: Shortcut = .none
  public var action: () -> Void = {
  }

  public init(
    title: LocalizedStringResource,
    role: Role,
    shortcut: Shortcut = .none,
    action: @escaping () -> Void = {
    },
  ) {
    self.init(verbatimTitle: catalogText(title), role: role, shortcut: shortcut, action: action)
  }

  public init(verbatimTitle title: String, role: Role, shortcut: Shortcut = .none, action: @escaping () -> Void = {
  }) {
    self.title = title
    self.role = role
    self.shortcut = shortcut
    self.action = action
  }
}

public struct AlertContent {
  public var title: String
  public var message: String
  public var input: AlertInput?
  public var actions: [AlertAction]
  public var opensByItself: Bool

  public init(
    title: String,
    message: String,
    input: AlertInput? = nil,
    actions: [AlertAction],
    opensByItself: Bool = false,
  ) {
    self.title = title
    self.message = message
    self.input = input
    self.actions = actions
    self.opensByItself = opensByItself
  }
}

public struct AlertInput {
  public var placeholder: String
  public var text: Binding<String>
}

private struct AlertModifier: ViewModifier {
  @Binding var isPresented: Bool
  var content: () -> AlertContent

  func body(content view: Content) -> some View {
    view.modifier(DialogOverlay(
      isPresented: $isPresented,
      opensByItself: isPresented && content().opensByItself,
      onEscape: escape,
      onReturn: returnPressed,
    ) { inputGuard in
      AlertScreen(content: content(), scrim: AlertStyle.windowScrim, inputGuard: inputGuard) { isPresented = false }
    })
  }

  private func escape() {
    content().actions.first { $0.shortcut == .cancel }?.action()
    isPresented = false
  }

  private func returnPressed() {
    guard let button = content().actions.first(where: { $0.shortcut == .return }) else { return }
    button.action()
    isPresented = false
  }
}

struct DialogOverlay<Screen: View>: ViewModifier {
  @Environment(\.self) private var environment
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.lensAppColorScheme) private var lensAppColorScheme
  @State private var inputGuard: DialogGuard = .init()

  @Binding var isPresented: Bool
  var opensByItself: Bool
  var onEscape: () -> Void
  var onReturn: (() -> Void)?
  @ViewBuilder var screen: (DialogGuard?) -> Screen

  func body(content view: Content) -> some View {
    view.background {
      WindowDialogLayer(dialog: isPresented ? presentedDialog : nil, onEscape: onEscape, onReturn: onReturn)
    }
  }

  // SwiftUI: a layer outside the tree doesn't inherit the environment, and a copy carries its own color scheme.
  private var presentedDialog: WindowDialog {
    let inputGuard = opensByItself ? inputGuard : nil
    return WindowDialog(
      screen: AnyView(
        screen(inputGuard)
          .environment(\.colorScheme, lensAppColorScheme ?? colorScheme)
          .environment(\.isEnabled, true)
          .environment(\.self, environment)
      ),
      inputGuard: inputGuard,
    )
  }
}

private struct WindowDialog {
  let screen: AnyView
  let inputGuard: DialogGuard?
}

private struct WindowDialogLayer: NSViewRepresentable {
  let dialog: WindowDialog?
  let onEscape: () -> Void
  let onReturn: (() -> Void)?

  func makeNSView(context _: Context) -> AnchorView {
    AnchorView()
  }

  func updateNSView(_ anchor: AnchorView, context: Context) {
    anchor.onEscape = onEscape
    anchor.onReturn = onReturn
    anchor.guardClock = context.environment.dialogGuardClock
    anchor.show(dialog)
  }

  static func dismantleNSView(_ anchor: AnchorView, coordinator _: ()) {
    anchor.show(nil)
  }

  @MainActor
  final class AnchorView: NSView {
    private var pending: WindowDialog?
    private var host: DialogHostingView?
    private var inputGuard: DialogGuard?
    private var keyMonitor: Any?
    private var frameObserver: (any NSObjectProtocol)?
    private weak var followedContentView: NSView?
    private var contentPostedFrameChanges = false
    var onEscape: () -> Void = {
    }

    var onReturn: (() -> Void)?

    var guardClock: any Clock<Duration> = ContinuousClock()

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window == nil {
        removeHost(animated: false)
      } else if let pending {
        show(pending)
      }
    }

    func show(_ dialog: WindowDialog?) {
      pending = dialog
      guard let dialog else {
        removeHost(animated: true)
        return
      }
      if let host {
        if host.window === window {
          host.rootView = dialog.screen
          return
        }
        removeHost(animated: false)
      }
      guard let window, let contentView = window.contentView else { return }
      let host = DialogHostingView(rootView: dialog.screen)
      host.alphaValue = 0
      if let frameView = contentView.superview {
        host.sizingOptions = []
        host.frame = contentView.frame
        host.autoresizingMask = [.width, .height]
        let below = frameView.subviews.last { $0 is DialogHostingView } ?? contentView
        frameView.addSubview(host, positioned: .above, relativeTo: below)
        followedContentView = contentView
        contentPostedFrameChanges = contentView.postsFrameChangedNotifications
        contentView.postsFrameChangedNotifications = true
        frameObserver = NotificationCenter.default.addObserver(
          forName: NSView.frameDidChangeNotification,
          object: contentView,
          queue: .main,
        ) { [weak host, weak contentView] _ in
          MainActor.assumeIsolated {
            guard let host, let contentView else { return }
            host.frame = contentView.frame
          }
        }
      } else {
        host.frame = contentView.bounds
        host.autoresizingMask = [.width, .height]
        contentView.addSubview(host)
      }
      self.host = host
      inputGuard = dialog.inputGuard
      inputGuard?.begin(on: guardClock)
      LensDialogPresence.post(for: window)
      host.previousFocus = WindowFocus(in: window)
      window.makeFirstResponder(host)
      keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak host] event in
        guard let self, let host, event.window === host.window, host.isOnTop else { return event }
        if inputGuard?.holdsBack(event) == true {
          return nil
        }
        if DialogKey(event) == .return, host.isComposingText {
          return event
        }
        if let onReturn, DialogKey(event) == .return {
          if !event.isARepeat, event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]) {
            onReturn()
          }
          return nil
        }
        if host.performKeyEquivalent(with: event) {
          return nil
        }
        switch DialogKey(event) {
        case .escape:
          onEscape()
          return nil

        case .return, nil:
          return event
        }
      }
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.16
        host.animator().alphaValue = 1
      }
    }

    private func removeHost(animated: Bool) {
      guard let host else { return }
      self.host = nil
      host.isClosing = true
      inputGuard?.end()
      inputGuard = nil
      if let keyMonitor {
        NSEvent.removeMonitor(keyMonitor)
        self.keyMonitor = nil
      }
      if let frameObserver {
        NotificationCenter.default.removeObserver(frameObserver)
        self.frameObserver = nil
        followedContentView?.postsFrameChangedNotifications = contentPostedFrameChanges
        followedContentView = nil
      }
      let window = host.window
      if let window, window.firstResponder === host || host.containsResponder(window.firstResponder) {
        host.previousFocus?.restore(in: window)
      } else {
        host.handOverFocus()
      }
      guard animated else {
        host.removeFromSuperview()
        LensDialogPresence.post(for: window)
        return
      }
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.16
        host.animator().alphaValue = 0
      } completionHandler: {
        MainActor.assumeIsolated {
          host.removeFromSuperview()
          LensDialogPresence.post(for: window)
        }
      }
    }
  }

  final class DialogHostingView: NSHostingView<AnyView> {
    var previousFocus: WindowFocus?
    var isClosing = false

    override var acceptsFirstResponder: Bool {
      true
    }

    var isOnTop: Bool {
      superview?.subviews.last { ($0 as? DialogHostingView)?.isClosing == false } === self
    }

    func handOverFocus() {
      for case let dialog as DialogHostingView in superview?.subviews ?? []
        where dialog.previousFocus?.isIn(self) == true {
        dialog.previousFocus = previousFocus
      }
    }

    var isComposingText: Bool {
      (window?.firstResponder as? NSTextView)?.hasMarkedText() == true
    }

    func containsResponder(_ responder: NSResponder?) -> Bool {
      guard let view = responder as? NSView else { return false }
      return view.isDescendant(of: self)
    }
  }
}

@MainActor
struct WindowFocus {
  private weak var responder: NSResponder?
  private var selection: NSRange?

  init(in window: NSWindow) {
    responder = window.firstResponder
    if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSView {
      responder = field
      selection = editor.selectedRange()
    }
  }

  func isIn(_ view: NSView) -> Bool {
    (responder as? NSView)?.isDescendant(of: view) == true
  }

  func restore(in window: NSWindow) {
    if let view = responder as? NSView, view.window !== window || view.isHiddenOrHasHiddenAncestor {
      window.makeFirstResponder(nil)
      return
    }
    window.makeFirstResponder(responder)
    if
      let selection, let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
      NSMaxRange(selection) <= editor.string.utf16.count {
      editor.setSelectedRange(selection)
    }
  }
}

public enum LensDialogPresence {
  public static let didChangeNotification = Notification.Name("com.whitehyun.Lens.dialogPresenceDidChange")

  public static func isPresenting(in window: NSWindow) -> Bool {
    if NSApp.windows.contains(where: { $0 is AlertPanel.PanelWindow && $0.isVisible }) {
      return true
    }
    return !dialogs(in: window).isEmpty
  }

  public static func takesKeys(in window: NSWindow) -> Bool {
    dialogs(in: window).contains { !$0.isClosing }
  }

  private static func dialogs(in window: NSWindow) -> [WindowDialogLayer.DialogHostingView] {
    guard let contentView = window.contentView else { return [] }
    let views = (contentView.superview?.subviews ?? []) + contentView.subviews
    return views.compactMap { $0 as? WindowDialogLayer.DialogHostingView }
  }

  fileprivate static func post(for window: NSWindow?) {
    NotificationCenter.default.post(name: didChangeNotification, object: window)
  }
}

@MainActor
public final class AlertPanel {
  private let guardClock: any Clock<Duration>
  private var window: NSWindow?

  public init() {
    guardClock = ContinuousClock()
  }

  init(guardClock: any Clock<Duration>) {
    self.guardClock = guardClock
  }

  public func present(_ content: AlertContent) {
    let inputGuard = content.opensByItself ? DialogGuard() : nil
    presentScreen(
      AlertScreen(content: content, scrim: AlertStyle.panelScrim, inputGuard: inputGuard) { [weak self] in
        self?.dismiss()
      },
      inputGuard: inputGuard,
      onEscape: { [weak self] in
        content.actions.first { $0.shortcut == .cancel }?.action()
        self?.dismiss()
      },
    )
  }

  public func presentDialog(
    opensByItself: Bool = false,
    onEscape: @escaping () -> Void,
    @ViewBuilder panel: @escaping () -> some View,
  ) {
    let inputGuard = opensByItself ? DialogGuard() : nil
    presentScreen(
      DialogScreen(scrim: AlertStyle.panelScrim, inputGuard: inputGuard, onEscape: onEscape, panel: panel),
      inputGuard: inputGuard,
      onEscape: onEscape,
    )
  }

  private func presentScreen(_ content: some View, inputGuard: DialogGuard?, onEscape: @escaping () -> Void) {
    dismiss()
    guard let screen = NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
    let window = PanelWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.inputGuard = inputGuard
    window.onEscape = onEscape
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.level = .modalPanel
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.isReleasedWhenClosed = false
    let scheme: ColorScheme = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    window.contentView = NSHostingView(
      rootView: content.environment(\.colorScheme, scheme)
    )
    inputGuard?.begin(on: guardClock)
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
    self.window = window
    LensDialogPresence.post(for: nil)
  }

  public func dismiss() {
    guard let window else { return }
    window.orderOut(nil)
    self.window = nil
    LensDialogPresence.post(for: nil)
  }

  fileprivate final class PanelWindow: NSWindow {
    var inputGuard: DialogGuard?
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool {
      true
    }

    override func sendEvent(_ event: NSEvent) {
      if event.type == .keyDown, inputGuard?.holdsBack(event) == true {
        return
      }
      if event.isCommandPeriod, let onEscape {
        onEscape()
        return
      }
      super.sendEvent(event)
    }
  }
}

private struct AlertScreen: View {
  @Environment(\.colorScheme) private var colorScheme
  @FocusState private var inputFocused: Bool

  let content: AlertContent
  let scrim: (ColorScheme) -> Color
  let inputGuard: DialogGuard?
  let dismiss: () -> Void

  var body: some View {
    DialogScreen(scrim: scrim, inputGuard: inputGuard, onEscape: performEscape) { card }
      .task {
        if content.input != nil {
          inputFocused = true
        }
      }
  }

  private var card: some View {
    let palette = AlertPalette(scheme: colorScheme)
    return VStack(alignment: .leading, spacing: 0) {
      Text(content.title)
        .font(AlertStyle.titleFont)
        .foregroundStyle(palette.title)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)

      Text(content.message)
        .font(AlertStyle.messageFont)
        .foregroundStyle(palette.message)
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, AlertStyle.titleToMessage)

      if let input = content.input {
        TextField(input.placeholder, text: input.text)
          .textFieldStyle(.roundedBorder)
          .focused($inputFocused)
          .onSubmit(inputSubmitted)
          .font(AlertStyle.messageFont)
          .padding(.top, AlertStyle.messageToInput)
      }

      buttons
        .padding(.top, AlertStyle.contentToButtons)
    }
    .padding(.top, AlertStyle.topPadding)
    .padding(.horizontal, AlertStyle.horizontalPadding)
    .padding(.bottom, AlertStyle.bottomPadding)
    .lensDialogPanel(width: AlertStyle.width)
  }

  private var buttons: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: AlertStyle.buttonSpacing) {
        Spacer(minLength: 0)
        ForEach(content.actions) { button($0) }
      }
      VStack(spacing: AlertStyle.buttonSpacing) {
        ForEach(content.actions.reversed()) { button($0) }
      }
      .environment(\.dialogButtonsFillWidth, true)
    }
  }

  private func button(_ action: AlertAction) -> some View {
    Button(action.title) { perform(action) }
      .lensDialogButton(role: action.role, shortcut: action.shortcut)
  }

  private func perform(_ action: AlertAction) {
    action.action()
    dismiss()
  }

  private func inputSubmitted() {
    if let button = content.actions.first(where: { $0.shortcut == .return }) {
      perform(button)
    }
  }

  private func performEscape() {
    if let cancel = content.actions.first(where: { $0.shortcut == .cancel }) {
      perform(cancel)
    } else {
      dismiss()
    }
  }
}

extension AlertAction.Shortcut {
  var keyboardShortcut: KeyboardShortcut? {
    switch self {
    case .none: nil
    case .cancel: .cancelAction
    case .return: .defaultAction
    case .commandReturn: KeyboardShortcut(.return, modifiers: .command)
    }
  }
}

struct AlertKeycap: View {
  let shortcut: AlertAction.Shortcut
  let color: Color

  var body: some View {
    switch shortcut {
    case .none:
      EmptyView()

    case .cancel:
      Text(verbatim: "ESC")
        .font(.system(size: 8, weight: .bold, design: .rounded))
        .foregroundStyle(color)
        .frame(width: AlertStyle.escapeKeyWidth, height: AlertStyle.keyHeight)
        .overlay {
          RoundedRectangle(cornerRadius: AlertStyle.keyCornerRadius)
            .inset(by: 0.5)
            .stroke(color.opacity(AlertStyle.keyOutlineOpacity), lineWidth: 1)
        }
        .padding(.leading, AlertStyle.keyLeadingInset)

    case .return:
      Image(systemName: "return")
        .font(.system(size: 10, weight: .bold))
        .foregroundStyle(color)
        .frame(width: AlertStyle.returnKeyWidth, height: AlertStyle.keyHeight)
        .padding(.leading, AlertStyle.keyLeadingInset)

    case .commandReturn:
      HStack(spacing: 1) {
        Image(systemName: "command")
        Image(systemName: "return")
      }
      .font(.system(size: 10, weight: .bold))
      .foregroundStyle(color)
      .frame(height: AlertStyle.keyHeight)
      .padding(.leading, AlertStyle.keyLeadingInset)
    }
  }
}

struct AlertPalette {
  struct ButtonColors {
    var background: Color
    var foreground: Color
    var hint: Color
  }

  let scheme: ColorScheme

  var panel: Color {
    scheme == .dark ? AlertStyle.darkPanel : .white
  }

  var border: Color {
    ink(0.1)
  }

  var title: Color {
    ink()
  }

  var message: Color {
    ink(scheme == .dark ? 0.8 : 1)
  }

  func button(_ role: AlertAction.Role, hovered: Bool) -> ButtonColors {
    switch role {
    case .secondary:
      ButtonColors(
        background: LensInk.quietFill(hovered: hovered, scheme: scheme),
        foreground: ink(),
        hint: ink(0.5),
      )

    case .primary:
      ButtonColors(
        background: LensInk.primaryFill(hovered: hovered, scheme: scheme),
        foreground: panel,
        hint: panel.opacity(0.65),
      )

    case .destructive:
      ButtonColors(
        background: AlertStyle.destructive.opacity(hovered ? 0.88 : 1),
        foreground: .white,
        hint: .white.opacity(0.65),
      )
    }
  }

  private func ink(_ opacity: Double = 1) -> Color {
    (scheme == .dark ? Color.white : Color.black).opacity(opacity)
  }
}

enum AlertStyle {
  static let width: CGFloat = 426
  static let cornerRadius: CGFloat = 18
  static let horizontalPadding: CGFloat = 24
  static let topPadding: CGFloat = 30
  static let bottomPadding: CGFloat = 25
  static let titleToMessage: CGFloat = 12
  static let messageToInput: CGFloat = 18
  static let contentToButtons: CGFloat = 24

  static let titleFont: Font = .system(size: 18, weight: .semibold)
  static let messageFont: Font = .system(size: 13)
  static let buttonFont: Font = .system(size: 13)

  static let buttonSpacing: CGFloat = 8
  static let buttonHeight: CGFloat = 33
  static let buttonHorizontalPadding: CGFloat = 14
  static let buttonShape: RoundedRectangle = .init(cornerRadius: 8, style: .continuous)

  static let titleToKeycap: CGFloat = 4
  static let keyLeadingInset: CGFloat = 6
  static let keyHeight: CGFloat = 16
  static let escapeKeyWidth: CGFloat = 26
  static let returnKeyWidth: CGFloat = 14
  static let keyCornerRadius: CGFloat = 4
  static let keyOutlineOpacity: Double = 0.16

  static let darkPanel: Color = LensInk.panel(.dark)
  static let destructive: Color = LensInk.destructive

  static func windowScrim(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.16)
  }

  static func panelScrim(_: ColorScheme) -> Color {
    Color.black.opacity(0.4)
  }
}

extension View {
  public func lensAlert(isPresented: Binding<Bool>, content: @escaping () -> AlertContent) -> some View {
    modifier(AlertModifier(isPresented: isPresented, content: content))
  }

  public func lensAlert(
    isPresented: Binding<Bool>,
    verbatimTitle title: String,
    message: @escaping () -> String,
    actions: @escaping () -> [AlertAction],
  ) -> some View {
    modifier(AlertModifier(isPresented: isPresented) {
      AlertContent(title: title, message: message(), actions: actions())
    })
  }

  public func lensAlert(
    isPresented: Binding<Bool>,
    verbatimTitle title: @escaping () -> String,
    message: @escaping () -> String,
    primaryTitle: String = String(localized: "OK"),
    primaryRole: AlertAction.Role = .primary,
    cancelTitle: String? = nil,
    onPrimary: @escaping () -> Void = {
    },
    onCancel: @escaping () -> Void = {
    },
  ) -> some View {
    modifier(AlertModifier(isPresented: isPresented) {
      var actions = [AlertAction]()
      if let cancelTitle {
        actions.append(.init(verbatimTitle: cancelTitle, role: .secondary, shortcut: .cancel, action: onCancel))
      }
      let shortcut: AlertAction.Shortcut = primaryRole == .destructive ? .none : .return
      actions.append(.init(verbatimTitle: primaryTitle, role: primaryRole, shortcut: shortcut, action: onPrimary))
      return AlertContent(title: title(), message: message(), actions: actions)
    })
  }

  public func lensAlert(
    isPresented: Binding<Bool>,
    verbatimTitle title: String,
    message: @escaping () -> String,
    primaryTitle: String = String(localized: "OK"),
    primaryRole: AlertAction.Role = .primary,
    cancelTitle: String? = nil,
    onPrimary: @escaping () -> Void = {
    },
    onCancel: @escaping () -> Void = {
    },
  ) -> some View {
    lensAlert(
      isPresented: isPresented,
      verbatimTitle: { title },
      message: message,
      primaryTitle: primaryTitle,
      primaryRole: primaryRole,
      cancelTitle: cancelTitle,
      onPrimary: onPrimary,
      onCancel: onCancel,
    )
  }
}

extension View {
  public func lensAlert(
    isPresented: Binding<Bool>,
    title: LocalizedStringResource,
    verbatimMessage message: @escaping () -> String,
    primaryTitle: LocalizedStringResource = "OK",
    primaryRole: AlertAction.Role = .primary,
    cancelTitle: LocalizedStringResource? = nil,
    onPrimary: @escaping () -> Void = {
    },
    onCancel: @escaping () -> Void = {
    },
  ) -> some View {
    lensAlert(
      isPresented: isPresented,
      verbatimTitle: { catalogText(title) },
      message: message,
      primaryTitle: catalogText(primaryTitle),
      primaryRole: primaryRole,
      cancelTitle: cancelTitle.map { catalogText($0) },
      onPrimary: onPrimary,
      onCancel: onCancel,
    )
  }

  public func lensAlert(
    isPresented: Binding<Bool>,
    title: LocalizedStringResource,
    message: @escaping () -> LocalizedStringResource,
    actions: @escaping () -> [AlertAction],
  ) -> some View {
    lensAlert(
      isPresented: isPresented,
      verbatimTitle: catalogText(title),
      message: { catalogText(message()) },
      actions: actions,
    )
  }

  public func lensAlert(
    isPresented: Binding<Bool>,
    title: @escaping () -> LocalizedStringResource,
    message: @escaping () -> LocalizedStringResource,
    primaryTitle: LocalizedStringResource = "OK",
    primaryRole: AlertAction.Role = .primary,
    cancelTitle: LocalizedStringResource? = nil,
    onPrimary: @escaping () -> Void = {
    },
    onCancel: @escaping () -> Void = {
    },
  ) -> some View {
    lensAlert(
      isPresented: isPresented,
      verbatimTitle: { catalogText(title()) },
      message: { catalogText(message()) },
      primaryTitle: catalogText(primaryTitle),
      primaryRole: primaryRole,
      cancelTitle: cancelTitle.map { catalogText($0) },
      onPrimary: onPrimary,
      onCancel: onCancel,
    )
  }

  public func lensAlert(
    isPresented: Binding<Bool>,
    title: LocalizedStringResource,
    message: @escaping () -> LocalizedStringResource,
    primaryTitle: LocalizedStringResource = "OK",
    primaryRole: AlertAction.Role = .primary,
    cancelTitle: LocalizedStringResource? = nil,
    onPrimary: @escaping () -> Void = {
    },
    onCancel: @escaping () -> Void = {
    },
  ) -> some View {
    lensAlert(
      isPresented: isPresented,
      title: { title },
      message: message,
      primaryTitle: primaryTitle,
      primaryRole: primaryRole,
      cancelTitle: cancelTitle,
      onPrimary: onPrimary,
      onCancel: onCancel,
    )
  }

  public func lensInputAlert(
    isPresented: Binding<Bool>,
    title: @escaping () -> LocalizedStringResource,
    message: @escaping () -> LocalizedStringResource,
    text: Binding<String>,
    placeholder: LocalizedStringResource,
    primaryTitle: LocalizedStringResource,
    onPrimary: @escaping () -> Void,
    onCancel: @escaping () -> Void,
  ) -> some View {
    modifier(AlertModifier(isPresented: isPresented) {
      AlertContent(
        title: catalogText(title()),
        message: catalogText(message()),
        input: AlertInput(placeholder: catalogText(placeholder), text: text),
        actions: [
          .init(title: "Cancel", role: .secondary, shortcut: .cancel, action: onCancel),
          .init(title: primaryTitle, role: .primary, shortcut: .return, action: onPrimary),
        ],
      )
    })
  }
}
