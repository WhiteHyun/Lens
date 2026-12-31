import AppKit
import SwiftUI

struct WindowTrafficLights: NSViewRepresentable {
  let window: NSWindow?

  func makeNSView(context _: Context) -> WindowStandardButtonsView {
    WindowStandardButtonsView(window: window)
  }

  func updateNSView(_ nsView: WindowStandardButtonsView, context _: Context) {
    nsView.bind(to: window)
  }

  func sizeThatFits(
    _: ProposedViewSize,
    nsView: WindowStandardButtonsView,
    context _: Context,
  ) -> CGSize? {
    nsView.intrinsicContentSize
  }
}

@MainActor
final class WindowStandardButtonsView: NSView {
  private static let buttonTypes: [NSWindow.ButtonType] = [
    .closeButton,
    .miniaturizeButton,
    .zoomButton,
  ]

  private static let fallbackStyleMask: NSWindow.StyleMask = [
    .titled,
    .closable,
    .miniaturizable,
    .resizable,
    .fullSizeContentView,
  ]

  private weak var controlledWindow: NSWindow?
  private let stackView: WindowButtonStackView = .init()
  private var buttons: [(type: NSWindow.ButtonType, button: NSButton)] = []
  private var builtStyleMask: NSWindow.StyleMask?

  init(window: NSWindow?) {
    super.init(frame: .zero)
    configureStackView()
    bind(to: window)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var intrinsicContentSize: NSSize {
    stackView.fittingSize
  }

  func bind(to window: NSWindow?) {
    controlledWindow = window

    let styleMask = window?.styleMask ?? Self.fallbackStyleMask
    if builtStyleMask != styleMask {
      rebuildButtons(for: styleMask)
    }

    synchronizeButtonStates()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()

    if controlledWindow == nil {
      bind(to: window)
    } else {
      redrawButtons()
    }
  }

  private func configureStackView() {
    stackView.alignment = .centerY
    stackView.orientation = .horizontal
    stackView.spacing = 9
    stackView.translatesAutoresizingMaskIntoConstraints = false

    addSubview(stackView)
    NSLayoutConstraint.activate([
      stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
      stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
      stackView.topAnchor.constraint(equalTo: topAnchor),
      stackView.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }

  private func rebuildButtons(for styleMask: NSWindow.StyleMask) {
    for view in stackView.arrangedSubviews {
      stackView.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
    buttons.removeAll(keepingCapacity: true)

    for type in Self.buttonTypes {
      guard let button = NSWindow.standardWindowButton(type, for: styleMask) else {
        assertionFailure("Could not create standard window button: \(type.rawValue)")
        continue
      }

      button.refusesFirstResponder = true
      button.target = self
      button.action = action(for: type)
      if type == .zoomButton {
        Self.suppressZoomHoverMachinery(on: button)
      }
      stackView.addArrangedSubview(button)
      buttons.append((type, button))
    }

    builtStyleMask = styleMask
    invalidateIntrinsicContentSize()
  }

  private func action(for type: NSWindow.ButtonType) -> Selector? {
    switch type {
    case .closeButton:
      #selector(closeWindow(_:))
    case .miniaturizeButton:
      #selector(miniaturizeWindow(_:))
    case .zoomButton:
      #selector(zoomOrToggleFullScreen(_:))
    default:
      nil
    }
  }

  private func synchronizeButtonStates() {
    for (type, button) in buttons {
      button.isEnabled = controlledWindow?.standardWindowButton(type)?.isEnabled ?? true
    }
    redrawButtons()
  }

  private func redrawButtons() {
    for item in buttons {
      item.button.needsDisplay = true
    }
  }

  @objc
  private func closeWindow(_ sender: Any?) {
    controlledWindow?.performClose(sender)
  }

  @objc
  private func miniaturizeWindow(_ sender: Any?) {
    controlledWindow?.performMiniaturize(sender)
  }

  @objc
  private func zoomOrToggleFullScreen(_ sender: Any?) {
    guard let controlledWindow else { return }
    let modifiers = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
    if modifiers.contains(.option), !controlledWindow.styleMask.contains(.fullScreen) {
      controlledWindow.performZoom(sender)
    } else {
      controlledWindow.toggleFullScreen(sender)
    }
  }

  // AppKit: the zoom button's tiling hover never completes outside the title bar and freezes all tracking (macOS 26).
  private static func suppressZoomHoverMachinery(on button: NSButton) {
    guard let cell = button.cell else { return }
    let baseClass: AnyClass = object_getClass(cell)!
    let subclassName = "LensHoverSuppressing_\(NSStringFromClass(baseClass))"

    var subclass: AnyClass? = NSClassFromString(subclassName)
    if subclass == nil {
      let wantsHoverTracking = NSSelectorFromString("wantsHoverTracking")
      guard
        class_getInstanceMethod(baseClass, wantsHoverTracking) != nil,
        let created = objc_allocateClassPair(baseClass, subclassName, 0)
      else { return }
      let returnsFalse: @convention(block) (AnyObject) -> Bool = { _ in false }
      class_addMethod(
        created,
        wantsHoverTracking,
        imp_implementationWithBlock(returnsFalse),
        "B@:",
      )
      objc_registerClassPair(created)
      subclass = created
    }

    if let subclass {
      object_setClass(cell, subclass)
    }
  }
}

@MainActor
private final class WindowButtonStackView: NSStackView {
  private var isMouseInside = false
  private var mouseTrackingArea: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()

    if let mouseTrackingArea {
      removeTrackingArea(mouseTrackingArea)
    }

    let mouseTrackingArea = NSTrackingArea(
      rect: .zero,
      options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
      owner: self,
      userInfo: nil,
    )
    addTrackingArea(mouseTrackingArea)
    self.mouseTrackingArea = mouseTrackingArea
    synchronizeWithPointer()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    synchronizeWithPointer()
  }

  override func mouseEntered(with event: NSEvent) {
    super.mouseEntered(with: event)
    setMouseInside(true)
  }

  override func mouseExited(with event: NSEvent) {
    super.mouseExited(with: event)
    setMouseInside(false)
  }

  @objc(_mouseInGroup:)
  private func mouseInGroup(_: Any?) -> Bool {
    isMouseInside
  }

  private func synchronizeWithPointer() {
    guard let window else {
      setMouseInside(false)
      return
    }
    let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
    setMouseInside(bounds.contains(point))
  }

  private func setMouseInside(_ isMouseInside: Bool) {
    guard self.isMouseInside != isMouseInside else { return }
    self.isMouseInside = isMouseInside

    for case let button as NSButton in arrangedSubviews {
      button.needsLayout = true
      button.needsDisplay = true
    }
  }
}

#if DEBUG
#Preview {
  WindowTrafficLights(window: nil)
    .padding()
}
#endif
