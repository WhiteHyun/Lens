import AlertUI
import AppKit
import SwiftUI
import WorkspaceChromeUI

extension EnvironmentValues {
  @Entry public var isRequestInView: Bool = true

  @Entry fileprivate var aroundEditors: EnvironmentValues?
}

struct KeptRequestEditors<Editor: View>: View {
  let kept: [UUID]
  let shown: UUID?
  @ViewBuilder let editor: (UUID) -> Editor

  var body: some View {
    KeptEditorsPlace(kept: kept, shown: shown, editor: editor)
      // SwiftUI: an NSView context's environment notes what is read for all its copies together, so a value is passed.
      .transformEnvironment(\.self) { environment in
        environment.aroundEditors = nil
        environment.aroundEditors = environment
      }
  }
}

private struct KeptEditorsPlace<Editor: View>: NSViewRepresentable {
  let kept: [UUID]
  let shown: UUID?
  let editor: (UUID) -> Editor

  func makeNSView(context _: Context) -> KeptEditorsView<Editor> {
    KeptEditorsView()
  }

  func updateNSView(_ view: KeptEditorsView<Editor>, context: Context) {
    guard let environment = context.environment.aroundEditors else { return }
    view.show(shown, among: kept, in: environment, editor: editor)
  }
}

final class KeptEditorsView<Editor: View>: NSView {
  private(set) var hosts: [UUID: KeptEditorHost<Editor>] = [:]
  private var shown: UUID?

  override var isFlipped: Bool {
    true
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    let hit = super.hitTest(point)
    return hit === self ? nil : hit
  }

  func show(
    _ id: UUID?,
    among kept: [UUID],
    in environment: EnvironmentValues,
    editor: @escaping (UUID) -> Editor,
  ) {
    for (closed, host) in hosts where closed != id && !kept.contains(closed) {
      host.removeFromSuperview()
      hosts[closed] = nil
    }
    if let shown, shown != id {
      hosts[shown]?.leave()
    }
    shown = id
    guard let id else { return }
    let root = KeptEditorRoot(editor: { editor(id) }, isInView: true, environment: environment)
    if let host = hosts[id] {
      host.show(root)
    } else {
      let host = KeptEditorHost(rootView: root)
      host.sizingOptions = []
      host.safeAreaRegions = []
      host.frame = bounds
      hosts[id] = host
      addSubview(host)
    }
    needsLayout = true
  }

  override func layout() {
    super.layout()
    if let shown {
      hosts[shown]?.frame = bounds
    }
  }
}

struct KeptEditorRoot<Editor: View>: View {
  let editor: () -> Editor
  var isInView: Bool
  let environment: EnvironmentValues

  var body: some View {
    editor()
      .disabled(!isInView)
      .environment(\.isRequestInView, isInView)
      .environment(\.self, environment)
  }
}

final class KeptEditorHost<Editor: View>: NSHostingView<KeptEditorRoot<Editor>>, NSMenuItemValidation {
  private let typing: UndoManager = .init()
  private var keyboard: KeyboardPlace?

  func leave() {
    if hasKeyboard {
      keyboard = window.flatMap { KeyboardPlace(in: $0) }
    }
    endHover()
    isHidden = true
    rootView.isInView = false
  }

  func show(_ root: KeptEditorRoot<Editor>) {
    withTransaction(\.disablesAnimations, isHidden) {
      rootView = root
    }
    guard isHidden || keyboard != nil else { return }
    isHidden = false
    needsLayout = true
  }

  override func layout() {
    super.layout()
    guard
      !isHidden, rootView.environment.isEnabled,
      let keyboard, let window, !LensDialogPresence.takesKeys(in: window)
    else { return }
    self.keyboard = nil
    Task.immediate { [weak self] in await self?.giveBack(keyboard) }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    let center = NotificationCenter.default
    let change = LensDialogPresence.didChangeNotification
    center.removeObserver(self, name: change, object: nil)
    if window != nil {
      center.addObserver(self, selector: #selector(dialogChanged), name: change, object: nil)
    }
  }

  @objc
  private func dialogChanged() {
    if keyboard != nil {
      needsLayout = true
    }
  }

  private var hasKeyboard: Bool {
    (window?.firstResponder as? NSView)?.isDescendant(of: self) == true
  }

  private func giveBack(_ keyboard: KeyboardPlace) async {
    guard let window, KeyboardPlace(in: window) == nil else { return }
    await keyboard.giveBack { [weak self] in self?.isHidden == false }
  }

  private func endHover() {
    guard
      let window,
      let outside = NSEvent.mouseEvent(
        with: .mouseMoved,
        location: NSPoint(x: -10000, y: -10000),
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 0,
        pressure: 0,
      )
    else { return }
    mouseMoved(with: outside)
  }

  override var undoManager: UndoManager? {
    typing
  }

  @objc
  func undo(_ sender: Any?) {
    if answersForTyping, typing.canUndo {
      typing.undo()
    } else {
      nextResponder?.tryToPerform(#selector(undo(_:)), with: sender)
    }
  }

  @objc
  func redo(_ sender: Any?) {
    if answersForTyping, typing.canRedo {
      typing.redo()
    } else {
      nextResponder?.tryToPerform(#selector(redo(_:)), with: sender)
    }
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(undo(_:)) where answersForTyping && typing.canUndo:
      item.title = typing.undoMenuItemTitle
      return true

    case #selector(redo(_:)) where answersForTyping && typing.canRedo:
      item.title = typing.redoMenuItemTitle
      return true

    case #selector(undo(_:)), #selector(redo(_:)):
      return window?.validateMenuItem(item) ?? false

    default:
      return validateUserInterfaceItem(item)
    }
  }

  private var answersForTyping: Bool {
    guard let text = window?.firstResponder as? NSTextView else { return true }
    return text.undoManager === typing
  }
}
