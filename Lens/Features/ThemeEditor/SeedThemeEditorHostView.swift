import AppKit
import SwiftUI

final class SeedThemeEditorHostView: NSView, NSUserInterfaceValidations {
  static let panelSize: NSSize = .init(width: 356, height: 508)

  private weak var state: SeedThemeState?
  private let content: NSHostingView<SeedThemeScaledPanel>

  var scale: CGFloat {
    didSet {
      guard scale != oldValue else { return }
      content.rootView.scale = scale
      setFrameSize(Self.panelSize(scale: scale))
    }
  }

  static func panelSize(scale: CGFloat) -> NSSize {
    NSSize(width: panelSize.width * scale, height: panelSize.height * scale)
  }

  init(state: SeedThemeState, usesNativeChrome: Bool, scale: CGFloat = 1) {
    self.state = state
    self.scale = scale
    content = NSHostingView(
      rootView: SeedThemeScaledPanel(state: state, usesNativeChrome: usesNativeChrome, scale: scale)
    )
    super.init(frame: NSRect(origin: .zero, size: Self.panelSize(scale: scale)))
    content.safeAreaRegions = []
    content.translatesAutoresizingMaskIntoConstraints = false
    addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: leadingAnchor),
      content.trailingAnchor.constraint(equalTo: trailingAnchor),
      content.topAnchor.constraint(equalTo: topAnchor),
      content.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is unavailable")
  }

  override var isFlipped: Bool {
    true
  }

  func finishPointerTracking() {
    finishPointers(in: self)
    state?.endGesture()
  }

  private func finishPointers(in view: NSView) {
    (view as? SeedThemePointerView)?.finishTracking()
    for child in view.subviews {
      finishPointers(in: child)
    }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    guard
      event.charactersIgnoringModifiers?.lowercased() == "z",
      flags == .command || flags == [.command, .shift], let state
    else {
      return super.performKeyEquivalent(with: event)
    }
    if flags.contains(.shift) {
      state.redo()
    } else {
      state.undo()
    }
    return true
  }

  @objc
  func undo(_: Any?) {
    state?.undo()
  }

  @objc
  func redo(_: Any?) {
    state?.redo()
  }

  func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
    guard let action = item.action else { return false }
    return switch NSStringFromSelector(action) {
    case "undo:": state?.canUndo == true
    case "redo:": state?.canRedo == true
    default: true
    }
  }
}

private struct SeedThemeScaledPanel: View {
  let state: SeedThemeState
  let usesNativeChrome: Bool
  var scale: CGFloat

  var body: some View {
    let panel = SeedThemeEditorPanel(state: state, usesNativeChrome: usesNativeChrome)
      .environment(\.isEnabled, true)
    if scale == 1 {
      panel
    } else {
      let size = SeedThemeEditorHostView.panelSize(scale: scale)
      panel
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
  }
}

struct SeedThemeInlineEditor: NSViewRepresentable {
  let state: SeedThemeState
  let isDark: Bool
  var scale: CGFloat = 1

  func makeNSView(context _: Context) -> SeedThemeEditorHostView {
    SeedThemeEditorHostView(state: state, usesNativeChrome: false, scale: scale)
  }

  func updateNSView(_ view: SeedThemeEditorHostView, context _: Context) {
    let name: NSAppearance.Name = isDark ? .darkAqua : .aqua
    if view.appearance?.name != name {
      view.appearance = NSAppearance(named: name)
    }
    view.scale = scale
  }

  func sizeThatFits(_: ProposedViewSize, nsView _: SeedThemeEditorHostView, context _: Context) -> CGSize? {
    SeedThemeEditorHostView.panelSize(scale: scale)
  }

  static func dismantleNSView(_ view: SeedThemeEditorHostView, coordinator _: ()) {
    view.finishPointerTracking()
  }
}
