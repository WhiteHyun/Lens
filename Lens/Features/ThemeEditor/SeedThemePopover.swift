import AppKit
import SwiftUI

struct SeedThemePopoverAnchor: View {
  let state: SeedThemeState
  let isPresented: Bool
  let onClose: () -> Void

  var body: some View {
    SeedThemeNativePopover(state: state, isPresented: isPresented, isDark: state.isDark, onClose: onClose)
  }
}

private struct SeedThemeNativePopover: NSViewRepresentable {
  let state: SeedThemeState
  let isPresented: Bool
  let isDark: Bool
  let onClose: () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(state: state)
  }

  func makeNSView(context: Context) -> AnchorView {
    let view = AnchorView()
    view.didAttach = { [weak coordinator = context.coordinator] in coordinator?.synchronize() }
    context.coordinator.anchor = view
    return view
  }

  func updateNSView(_: AnchorView, context: Context) {
    context.coordinator.wantsPresentation = isPresented
    context.coordinator.onClose = onClose
    context.coordinator.popover.appearance = NSAppearance(named: isDark ? .vibrantDark : .vibrantLight)
    DispatchQueue.main.async { [weak coordinator = context.coordinator] in coordinator?.synchronize() }
  }

  static func dismantleNSView(_: AnchorView, coordinator: Coordinator) {
    coordinator.wantsPresentation = false
    coordinator.popover.close()
  }

  final class AnchorView: NSView {
    var didAttach: (() -> Void)?
    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil {
        didAttach?()
      }
    }
  }

  @MainActor
  final class Coordinator: NSObject, NSPopoverDelegate {
    let state: SeedThemeState
    let popover: NSPopover = .init()
    weak var anchor: AnchorView?
    weak var previousResponder: NSResponder?
    var wantsPresentation = false
    var onClose: () -> Void = {
    }

    init(state: SeedThemeState) {
      self.state = state
      super.init()
      let controller = ContentController(state: state)
      controller.preferredContentSize = SeedThemeEditorHostView.panelSize
      popover.contentViewController = controller
      popover.contentSize = controller.preferredContentSize
      popover.behavior = .transient
      popover.delegate = self
      if popover.responds(to: NSSelectorFromString("shouldHideAnchor")) {
        popover.setValue(true, forKeyPath: "shouldHideAnchor")
      }
    }

    func synchronize() {
      guard wantsPresentation else {
        if popover.isShown {
          popover.performClose(nil)
        }
        return
      }
      guard
        !popover.isShown, let anchor, let window = anchor.window,
        anchor.bounds.width > 0, anchor.bounds.height > 0
      else { return }
      previousResponder = window.firstResponder === window ? nil : window.firstResponder
      let pointer = anchor.convert(window.mouseLocationOutsideOfEventStream, from: nil)
      let rect = SeedThemePopoverPlacement.anchor(
        hostSize: anchor.bounds.size,
        headerWidth: anchor.bounds.width,
        pointerY: pointer.y,
        usesTrailingOrigin: false,
      )
      popover.show(relativeTo: rect, of: anchor, preferredEdge: .maxX)
    }

    func popoverWillClose(_: Notification) {
      (popover.contentViewController?.view as? SeedThemeEditorHostView)?.finishPointerTracking()
    }

    func popoverDidClose(_: Notification) {
      wantsPresentation = false
      state.closeEditor()
      onClose()
      if let window = anchor?.window, window.isKeyWindow, let previousResponder {
        window.makeFirstResponder(previousResponder)
      }
    }
  }

  @MainActor
  private final class ContentController: NSViewController {
    let state: SeedThemeState
    init(state: SeedThemeState) {
      self.state = state
      super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
      fatalError("init(coder:) is unavailable")
    }

    override func loadView() {
      view = SeedThemeEditorHostView(state: state, usesNativeChrome: true)
    }
  }
}
