import AlertUI
import AppKit
import ComposableArchitecture
import DesignTokens
import LensFoundation
import SwiftUI

extension View {
  public func requestSwitcher(
    _ store: StoreOf<RequestWindowFeature>,
    isAvailable: @escaping () -> Bool,
  ) -> some View {
    modifier(RequestSwitching(store: store, isAvailable: isAvailable))
  }
}

private struct RequestSwitching: ViewModifier {
  let store: StoreOf<RequestWindowFeature>
  let isAvailable: () -> Bool
  @State private var switcher: RequestSwitcher = .init()

  func body(content: Content) -> some View {
    content
      .background {
        RequestSwitchKeys(store: store, switcher: switcher, isAvailable: isAvailable)
      }
      .overlay {
        if switcher.isListShown {
          RequestSwitchList(store: store, switcher: switcher)
        }
      }
  }
}

struct RequestSwitchList: View {
  static let rowHeight: CGFloat = 36
  static let spacing: CGFloat = 2
  static let inset = AppLayout.Padding.sm

  let store: StoreOf<RequestWindowFeature>
  let switcher: RequestSwitcher
  @Environment(\.colorScheme) private var scheme

  static func row(at y: CGFloat) -> Int {
    Int(((y - inset) / (rowHeight + spacing)).rounded(.down))
  }

  var body: some View {
    let ids = store.switcherIDs
    VStack(spacing: Self.spacing) {
      ForEach(ids, id: \.self) { id in
        if let tab = store.tabs[id: id] {
          HStack(spacing: AppLayout.Padding.sm) {
            Text(tab.editor.method).font(.appMonoSmall).foregroundStyle(.secondary)
            Text(tab.title).lineLimit(1).truncationMode(.middle)
            Spacer()
            if tab.editor.needsConfirmation {
              Circle().frame(width: 5, height: 5).foregroundStyle(.secondary)
            }
          }
          .padding(.horizontal, AppLayout.Padding.md)
          .frame(height: Self.rowHeight)
          .background(
            LensInk.color(id == switcher.choice ? 0.08 : 0, scheme: scheme),
            in: RoundedRectangle(cornerRadius: 8),
          )
        }
      }
    }
    .font(.appHeadline)
    .padding(Self.inset)
    .frame(maxWidth: 340)
    .background(LensInk.panel(scheme), in: RoundedRectangle(cornerRadius: 12))
    .shadow(color: .black.opacity(0.2), radius: 18, y: 6)
    .overlay {
      RequestSwitchPress(ids: ids, switcher: switcher)
        .accessibilityHidden(true)
    }
    .accessibilityIdentifier("recentRequests")
    .onChange(of: switcher.choice, initial: true) { _, choice in announce(choice) }
  }

  private func announce(_ choice: UUID?) {
    guard let choice, let title = store.tabs[id: choice]?.title else { return }
    AccessibilityNotification.Announcement(title).post()
  }
}

private struct RequestSwitchPress: NSViewRepresentable {
  let ids: [UUID]
  let switcher: RequestSwitcher

  func makeNSView(context _: Context) -> RequestSwitchPressView {
    RequestSwitchPressView(switcher: switcher)
  }

  func updateNSView(_ view: RequestSwitchPressView, context _: Context) {
    view.ids = ids
  }
}

final class RequestSwitchPressView: NSView {
  var ids: [UUID] = []
  private let switcher: RequestSwitcher

  init(switcher: RequestSwitcher) {
    self.switcher = switcher
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isFlipped: Bool {
    true
  }

  override var mouseDownCanMoveWindow: Bool {
    false
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(
      rect: .zero,
      options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
      owner: self,
    ))
  }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .arrow)
  }

  override func mouseEntered(with event: NSEvent) {
    mouseMoved(with: event)
  }

  override func mouseMoved(with event: NSEvent) {
    switcher.pointerMoved(to: event.locationInWindow, over: request(under: event))
  }

  override func mouseDown(with event: NSEvent) {
    if let id = request(under: event) {
      switcher.rowPressed(id)
    }
  }

  override func rightMouseDown(with event: NSEvent) {
    mouseDown(with: event)
  }

  private func request(under event: NSEvent) -> UUID? {
    let row = RequestSwitchList.row(at: convert(event.locationInWindow, from: nil).y)
    return ids.indices.contains(row) ? ids[row] : nil
  }
}

private struct RequestSwitchKeys: NSViewRepresentable {
  let store: StoreOf<RequestWindowFeature>
  let switcher: RequestSwitcher
  let isAvailable: () -> Bool

  func makeNSView(context _: Context) -> RequestSwitchListener {
    RequestSwitchListener(switcher: switcher)
  }

  func updateNSView(_ view: RequestSwitchListener, context _: Context) {
    switcher.recent = { [store] in (store.switcherIDs, store.activeTabID) }
    switcher.select = { [store] in store.send(.selectTab($0)) }
    view.isAvailable = { [store] in isAvailable() && !store.isAsking }
  }

  static func dismantleNSView(_ view: RequestSwitchListener, coordinator _: ()) {
    view.stop()
  }
}

final class RequestSwitchListener: NSView {
  private enum Key {
    static let tab: UInt16 = 48
    static let escape: UInt16 = 53
    static let down: UInt16 = 125
    static let up: UInt16 = 126
  }

  var isAvailable: () -> Bool = { true }
  let switcher: RequestSwitcher
  private var monitor: Any?

  init(switcher: RequestSwitcher) {
    self.switcher = switcher
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  isolated deinit {
    stop()
  }

  override func hitTest(_: NSPoint) -> NSView? {
    nil
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    stop()
    guard let window else { return }
    monitor = NSEvent.addLocalMonitorForEvents(
      matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] event in
      self?.takes(event) == true ? nil : event
    }
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(windowResignedKey),
      name: NSWindow.didResignKeyNotification,
      object: window,
    )
  }

  func stop() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
    NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    switcher.cancel()
  }

  @objc
  private func windowResignedKey() {
    switcher.cancel()
  }

  func takes(_ event: NSEvent) -> Bool {
    guard let window, window.isKeyWindow, event.window == nil || event.window === window else { return false }
    guard window.attachedSheet == nil, !LensDialogPresence.isPresenting(in: window), isAvailable() else {
      switcher.cancel()
      return false
    }
    switch event.type {
    case .keyDown:
      return takesKey(event)

    case .flagsChanged:
      if !event.modifierFlags.contains(.control) {
        switcher.controlReleased()
      }
      return false

    default:
      if switcher.choice != nil, !isOnList(event, in: window) {
        switcher.cancel()
      }
      return false
    }
  }

  private func takesKey(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.control, .command, .shift, .option])
    if event.keyCode == Key.tab, flags == .control || flags == [.control, .shift] {
      guard switcher.choice != nil || NSEvent.pressedMouseButtons == 0 else { return false }
      return switcher.tabKeyPressed(flags.contains(.shift) ? -1 : 1)
    }
    guard switcher.choice != nil else { return false }
    if flags.contains(.command) {
      switcher.cancel()
      return false
    }
    switch event.keyCode {
    case Key.escape: switcher.cancel()
    case Key.down: switcher.arrowKeyPressed(.down)
    case Key.up: switcher.arrowKeyPressed(.up)
    default:
      if event.characters == "\u{0E}" {
        switcher.arrowKeyPressed(.down)
      } else if event.characters == "\u{10}" {
        switcher.arrowKeyPressed(.up)
      }
    }
    return true
  }

  private func isOnList(_ event: NSEvent, in window: NSWindow) -> Bool {
    window.contentView?.hitTest(event.locationInWindow) is RequestSwitchPressView
  }
}
