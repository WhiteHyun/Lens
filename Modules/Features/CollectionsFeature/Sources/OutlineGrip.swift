import AlertUI
import AppKit
import LensFoundation
import MotionUI
import SwiftUI

// SwiftUI: a list keeps the mouse from press to release, so no gesture on a row sees a drag.
struct OutlineGrip: NSViewRepresentable {
  let controller: OutlineDragController
  let outline: OutlineDragController.Outline
  let moved: (CollectionTree.Item, CollectionsOutline.Move) -> Void
  let opened: (UUID) -> Void

  func makeNSView(context _: Context) -> GripView {
    GripView(controller: controller)
  }

  func updateNSView(_: GripView, context: Context) {
    controller.outline = outline
    controller.moved = moved
    controller.opened = opened
    controller.reduceMotion = context.environment.accessibilityReduceMotion
  }

  static func dismantleNSView(_ view: GripView, coordinator _: ()) {
    view.stop()
  }
}

final class GripView: NSView {
  private static let escapeKeyCode: UInt16 = 53

  let controller: OutlineDragController
  private var edgeScroll: EdgeScroll = .init()
  private var link: CADisplayLink?
  private var monitor: Any?
  private var scrolls: (any NSObjectProtocol)?

  init(controller: OutlineDragController) {
    self.controller = controller
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  isolated deinit {
    stopFollowing()
  }

  override var isFlipped: Bool {
    true
  }

  override var mouseDownCanMoveWindow: Bool {
    false
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      stop()
    }
  }

  func stop() {
    stopFollowing()
    controller.finish()
  }

  override func hitTest(_: NSPoint) -> NSView? {
    guard let event = NSApp.currentEvent, event.window === window else { return nil }
    switch event.type {
    case .leftMouseDown: return row(under: event) == nil ? nil : self
    case .scrollWheel: return controller.isDragging ? self : nil
    default: return nil
    }
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    event.flatMap(viewInList(under:))?.acceptsFirstMouse(for: event) ?? false
  }

  override func mouseDown(with event: NSEvent) {
    guard let table = controller.table, let row = row(under: event) else { return super.mouseDown(with: event) }
    let item = controller.outline.rows[row].item
    measure()
    click(table, with: event)
    if event.clickCount == 1 {
      controller.rowPressed(item, at: convert(event.locationInWindow, from: nil))
    }
  }

  override func mouseDragged(with event: NSEvent) {
    if !controller.isDragging, let window, LensDialogPresence.isPresenting(in: window) {
      return controller.pointerReleased()
    }
    if !controller.isDragging {
      measure()
    }
    controller.pointerMoved(to: convert(event.locationInWindow, from: nil))
    if controller.isFollowing {
      follow()
    }
  }

  override func mouseUp(with _: NSEvent) {
    controller.pointerReleased()
    stopFollowing()
  }

  override func scrollWheel(with event: NSEvent) {
    controller.table?.enclosingScrollView?.scrollWheel(with: event)
  }

  private func click(_ table: NSTableView, with press: NSEvent) {
    let release = NSEvent.mouseEvent(
      with: .leftMouseUp,
      location: press.locationInWindow,
      modifierFlags: press.modifierFlags,
      timestamp: press.timestamp,
      windowNumber: press.windowNumber,
      context: nil,
      eventNumber: press.eventNumber,
      clickCount: press.clickCount,
      pressure: 0,
    )
    guard let release else { return }
    NSApp.postEvent(release, atStart: true)
    table.mouseDown(with: press)
    let next = window?.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .eventTracking, dequeue: false)
    if next?.timestamp == press.timestamp {
      _ = window?.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .eventTracking, dequeue: true)
    }
  }

  private func row(under event: NSEvent) -> Int? {
    guard
      let table = controller.table, table.window === window, !event.modifierFlags.contains(.control),
      let view = viewInList(under: event), !isControl(view, in: table)
    else { return nil }
    let row = table.row(at: table.convert(event.locationInWindow, from: nil))
    guard controller.outline.rows.indices.contains(row), let rowView = table.rowView(atRow: row, makeIfNecessary: false) else {
      return nil
    }
    return OutlineButtonMark.isMarked(event.locationInWindow, in: rowView) ? nil : row
  }

  private func viewInList(under event: NSEvent) -> NSView? {
    guard
      let table = controller.table, let superview = table.superview,
      table.visibleRect.contains(table.convert(event.locationInWindow, from: nil))
    else { return nil }
    return table.hitTest(superview.convert(event.locationInWindow, from: nil))
  }

  private func isControl(_ view: NSView, in table: NSTableView) -> Bool {
    var next: NSView? = view
    while let view = next, view !== table {
      if view is NSControl || view is NSText {
        return true
      }
      next = view.superview
    }
    return false
  }

  private func measure() {
    guard let table = controller.table, table.numberOfRows > 0 else { return }
    let first = table.convert(table.rect(ofRow: 0), to: self)
    controller.listMoved(origin: first.minY, height: bounds.height)
  }

  private func follow() {
    guard link == nil, let scrollView = controller.table?.enclosingScrollView else { return }
    edgeScroll = EdgeScroll()
    let link = displayLink(target: self, selector: #selector(frameWillShow))
    link.add(to: .main, forMode: .common)
    self.link = link
    scrollView.contentView.postsBoundsChangedNotifications = true
    scrolls = NotificationCenter.default.addObserver(
      forName: NSView.boundsDidChangeNotification,
      object: scrollView.contentView,
      queue: .main,
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.measure() }
    }
    monitor = NSEvent.addLocalMonitorForEvents(
      matching: [.keyDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] event in
      guard let self, controller.isFollowing else { return event }
      if event.type == .keyDown, event.keyCode == Self.escapeKeyCode {
        controller.dragCancelled()
        stopFollowing()
      }
      return nil
    }
  }

  private func stopFollowing() {
    link?.invalidate()
    link = nil
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
    if let scrolls {
      NotificationCenter.default.removeObserver(scrolls)
    }
    scrolls = nil
  }

  @objc
  private func frameWillShow(_ link: CADisplayLink) {
    guard controller.isFollowing, let scrollView = controller.table?.enclosingScrollView else { return stopFollowing() }
    let step = edgeScroll.step(pointer: controller.pointer.y, length: bounds.height, at: link.timestamp)
    guard step != 0 else { return }
    let clip = scrollView.contentView
    let frames = (link.targetTimestamp - link.timestamp) * 60
    let bounds = clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: step * frames))
    clip.scroll(to: bounds.origin)
    scrollView.reflectScrolledClipView(clip)
  }
}

struct OutlineButtonMark: NSViewRepresentable {
  final class MarkView: NSView {
    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }
  }

  func makeNSView(context _: Context) -> MarkView {
    MarkView()
  }

  func updateNSView(_: MarkView, context _: Context) {
  }

  static func isMarked(_ point: NSPoint, in view: NSView) -> Bool {
    if let mark = view as? MarkView {
      return mark.bounds.contains(mark.convert(point, from: nil))
    }
    return view.subviews.contains { isMarked(point, in: $0) }
  }
}
