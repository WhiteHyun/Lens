import AppKit
import DesignTokens
import LensFoundation
import SwiftUI

enum VariableCompletionPlacement {
  static let screenMargin: CGFloat = 8

  static func frame(size: CGSize, anchor: CGRect, gap: CGFloat, screen: CGRect) -> CGRect {
    let textInset = VariableCompletionList.inset + AppLayout.Padding.sm
    let x = min(max(anchor.minX - textInset, screen.minX + screenMargin), screen.maxX - screenMargin - size.width)
    var y = anchor.minY - gap - size.height
    if y < screen.minY + screenMargin {
      y = anchor.maxY + gap
    }
    return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
  }
}

public final class VariableCompletionController {
  public var variables: TemplateVariables? {
    didSet {
      if variables != oldValue, isShowing {
        update(opening: false)
      }
    }
  }

  public var environment: EnvironmentValues?
  public weak var anchorView: NSView?
  public var gap: CGFloat = 4

  let model: VariableCompletionModel = .init()
  private weak var textView: NSTextView?
  private var panel: NSPanel?
  private var listView: CompletionListView?
  private(set) var context: VariableCompletion.Context?
  private var dismissed: VariableCompletion.Context?
  private var isPicking = false
  private var resignObserver: (any NSObjectProtocol)?

  public init() {
  }

  public var isShowing: Bool {
    context != nil
  }

  var panelFrame: CGRect? {
    isShowing ? panel?.frame : nil
  }

  public func textDidChange(in textView: NSTextView) {
    self.textView = textView
    update(opening: true)
  }

  public func selectionDidChange(in textView: NSTextView) {
    guard isShowing, self.textView === textView else { return }
    update(opening: false)
  }

  public func dismiss() {
    context = nil
    if let resignObserver {
      NotificationCenter.default.removeObserver(resignObserver)
      self.resignObserver = nil
    }
    guard let panel, panel.isVisible || panel.parent != nil else { return }
    panel.parent?.removeChildWindow(panel)
    panel.orderOut(nil)
  }

  private func update(opening: Bool) {
    guard !isPicking else { return }
    guard
      let textView, let variables, let storage = textView.textStorage,
      !textView.hasMarkedText(), textView.window?.firstResponder === textView
    else {
      dismiss()
      return
    }
    let selection = textView.selectedRange()
    guard
      selection.length == 0,
      let context = VariableCompletion.context(in: storage.mutableString, cursor: selection.location)
    else {
      dismissed = nil
      dismiss()
      return
    }
    guard context != dismissed else { return }
    dismissed = nil
    guard opening || isShowing else { return }
    let matches = VariableCompletion.matches(for: context.typed, among: variables.candidates)
    guard !matches.isEmpty else {
      dismiss()
      return
    }
    self.context = context
    model.show(matches)
    show(for: context, in: textView)
  }

  public func handle(_ command: Selector) -> Bool {
    guard isShowing else { return false }
    switch command {
    case #selector(NSResponder.moveUp(_:)):
      model.moveSelection(by: -1)

    case #selector(NSResponder.moveDown(_:)):
      model.moveSelection(by: 1)

    case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
      if let selected = model.selected {
        pick(selected)
      }

    case #selector(NSResponder.cancelOperation(_:)):
      dismissed = context
      dismiss()

    default:
      return false
    }
    return true
  }

  func pick(_ candidate: VariableCandidate) {
    guard let textView, let context, let storage = textView.textStorage else { return }
    let insertion = VariableCompletion.insertion(of: candidate.name, for: context, in: storage.mutableString)
    isPicking = true
    defer {
      isPicking = false
      dismiss()
    }
    textView.breakUndoCoalescing()
    guard textView.shouldChangeText(in: insertion.range, replacementString: insertion.text) else { return }
    textView.replaceCharacters(in: insertion.range, with: insertion.text)
    textView.didChangeText()
    textView.setSelectedRange(NSRange(location: insertion.cursor, length: 0))
    textView.breakUndoCoalescing()
  }

  private func show(for context: VariableCompletion.Context, in textView: NSTextView) {
    guard let window = textView.window else { return }
    let braces = textView.firstRect(
      forCharacterRange: NSRange(location: context.openLocation, length: 2),
      actualRange: nil,
    )
    var anchor = braces
    if let anchorView, let anchorWindow = anchorView.window {
      let frame = anchorWindow.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
      anchor = CGRect(x: braces.minX, y: frame.minY, width: braces.width, height: frame.height)
    }
    let size = VariableCompletionList.size(forCount: model.items.count)
    let panel = panel ?? makePanel()
    panel.appearance = window.effectiveAppearance
    if panel.parent == nil {
      listView?.environment = environment
    }
    let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? anchor.insetBy(dx: -2000, dy: -2000)
    panel.setFrame(
      VariableCompletionPlacement.frame(size: size, anchor: anchor, gap: gap, screen: screen),
      display: true,
    )
    if panel.parent !== window {
      panel.parent?.removeChildWindow(panel)
      window.addChildWindow(panel, ordered: .above)
    }
    if resignObserver == nil {
      resignObserver = NotificationCenter.default.addObserver(
        forName: NSWindow.didResignKeyNotification,
        object: window,
        queue: .main,
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.dismiss() }
      }
    }
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: true,
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.ignoresMouseEvents = false
    panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
    let listView = CompletionListView(model: model) { [weak self] candidate in
      self?.pick(candidate)
    }
    panel.contentView = listView
    self.listView = listView
    self.panel = panel
    return panel
  }
}

final class CompletionListView: NSView {
  private let model: VariableCompletionModel
  private let onPick: (VariableCandidate) -> Void
  private let host: NSHostingView<AnyView>

  var environment: EnvironmentValues? {
    didSet { host.rootView = Self.rootView(model: model, environment: environment) }
  }

  private var scrollRemainder: CGFloat = 0

  init(model: VariableCompletionModel, onPick: @escaping (VariableCandidate) -> Void) {
    self.model = model
    self.onPick = onPick
    host = NSHostingView(rootView: Self.rootView(model: model, environment: nil))
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerRadius = VariableCompletionList.cornerRadius
    layer?.cornerCurve = .continuous
    layer?.masksToBounds = true

    let material = NSVisualEffectView()
    material.material = .menu
    material.blendingMode = .behindWindow
    material.state = .active
    material.autoresizingMask = [.width, .height]
    addSubview(material)

    // AppKit: throws when a hosting view that sizes its window keeps asking for constraint passes.
    host.sizingOptions = []
    host.autoresizingMask = [.width, .height]
    addSubview(host)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private static func rootView(model: VariableCompletionModel, environment: EnvironmentValues?) -> AnyView {
    let list = VariableCompletionList(model: model).frame(maxHeight: .infinity, alignment: .top)
    if let environment {
      return AnyView(list.environment(\.self, environment))
    }
    return AnyView(list)
  }

  func candidate(at point: NSPoint) -> VariableCandidate? {
    let row = VariableCompletionList.row(
      atDistanceFromTop: bounds.maxY - point.y,
      firstVisible: model.firstVisible,
      count: model.items.count,
    )
    return row.map { model.items[$0] }
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    super.hitTest(point) == nil ? nil : self
  }

  override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
    true
  }

  override func mouseDown(with _: NSEvent) {
  }

  override func mouseUp(with event: NSEvent) {
    if let candidate = candidate(at: convert(event.locationInWindow, from: nil)) {
      onPick(candidate)
    }
  }

  override func scrollWheel(with event: NSEvent) {
    model.scroll(by: rows(forScroll: event.scrollingDeltaY, isPrecise: event.hasPreciseScrollingDeltas))
  }

  func rows(forScroll delta: CGFloat, isPrecise: Bool) -> Int {
    guard delta != 0 else { return 0 }
    guard isPrecise else { return delta > 0 ? -1 : 1 }
    scrollRemainder -= delta
    let rows = (scrollRemainder / VariableCompletionList.rowHeight).rounded(.towardZero)
    scrollRemainder -= rows * VariableCompletionList.rowHeight
    return Int(rows)
  }
}
