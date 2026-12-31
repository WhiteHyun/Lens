import AppKit
import ComposableArchitecture
import CustomDump
import Foundation
import LensDatabase
import LensFoundation
import SidebarUI
import SwiftUI
import Testing
@testable import CollectionsFeature

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct OutlineListDragTests {
  @Test
  func `a drag lays the rows out as the list does`() async throws {
    let host = try await Host(expanded: [1, 2, 9])

    let rects = (0 ..< host.table.numberOfRows).map { host.table.rect(ofRow: $0) }
    let places = OutlineLayout(host.store.outline.rows).places
    #expect(rects.count == 9)
    expectNoDifference(places.map(\.span.lowerBound), rects.map { $0.minY - rects[0].minY })
    expectNoDifference(places.map { $0.span.upperBound - $0.span.lowerBound }, rects.map(\.height))
  }

  @Test
  func `the grip takes a plain press on a row, and nothing else`() async throws {
    let host = try await Host(expanded: [1])
    let row = host.center(ofRow: 1)

    #expect(host.view(at: row, for: .leftMouseDown) === host.grip)
    #expect(host.view(at: row, for: .rightMouseDown) !== host.grip)
    #expect(host.view(at: row, for: .leftMouseDown, modifiers: .control) !== host.grip)
    #expect(host.view(at: CGPoint(x: row.x, y: 20), for: .leftMouseDown) !== host.grip)
    let header = host.center(ofRow: 0)
    #expect(host.marks(inRow: 0).count == 1)
    let chevron = try #require(host.marks(inRow: 0).first)
    #expect(host.view(at: chevron, for: .leftMouseDown) !== host.grip)
    #expect(host.view(at: CGPoint(x: chevron.x + 40, y: header.y), for: .leftMouseDown) === host.grip)
    try host.press(row: 0)
    host.release()
    try await Host.wait { host.marks(inRow: 0).count == 2 }
    let menu = try #require(host.marks(inRow: 0).last)
    #expect(menu.x > chevron.x + 40)
    #expect(host.view(at: menu, for: .leftMouseDown) !== host.grip)
    try host.press(row: 1)
    host.release()
    try await Host.wait { host.marks(inRow: 0).count == 1 }
    #expect(host.view(at: menu, for: .leftMouseDown) === host.grip)
  }

  @Test
  func `a press selects its row at once, and gives a little until it is let go`() async throws {
    let host = try await Host(expanded: [1])

    try host.press(row: 1)
    #expect(host.store.selection == .request(UUID(3)))
    #expect(host.controller.pressed == .request(UUID(3)))
    host.drag(by: 7)
    #expect(!host.controller.isDragging)
    host.release()
    #expect(host.controller.pressed == nil)
    #expect(host.moves.value.isEmpty)
  }

  @Test
  func `a row dragged down goes with the pointer, and lands where the gap was`() async throws {
    let host = try await Host(expanded: [1, 9])

    try host.press(row: 1)
    host.drag(by: 10)
    #expect(host.controller.isDragging)
    #expect(host.controller.pressed == nil)
    #expect(host.controller.heldTop == host.top(ofRow: 1) + 10)

    host.drag(by: host.top(ofRow: 5) - host.top(ofRow: 1))
    let drag = try #require(host.controller.drag)
    expectNoDifference(drag.target.move, .init(collectionID: UUID(9), index: 1))
    host.release()
    #expect(host.moves.value == [.init(item: .request(UUID(3)), move: .init(collectionID: UUID(9), index: 1))])
    #expect(host.controller.isSettling)

    try await Host.wait { !host.controller.isDragging }
    #expect(!host.controller.isDragging)
    #expect(host.store.outline.tree.items(in: UUID(9)) == [10, 3, 11].map { .request(UUID($0)) })
    let top = try host.top(ofRow: #require(host.store.outline.rows.firstIndex { $0.item == .request(UUID(3)) }))
    #expect(host.controller.heldTop == top)
  }

  @Test
  func `a row the press scrolled into view is held where it is now`() async throws {
    let host = try await Host(expanded: [1, 2, 9], height: 260)
    host.table.scroll(CGPoint(x: 0, y: 28))
    #expect(host.table.visibleRect.minY == 28)

    try host.press(row: 0)
    #expect(host.table.visibleRect.minY < 28)
    host.drag(by: 10)
    #expect(host.controller.origin == host.grip.convert(host.table.rect(ofRow: 0), from: host.table).minY)
    #expect(host.controller.heldTop == host.top(ofRow: 0) + 10)
    host.controller.dragCancelled()
  }

  @Test
  func `a quick drag that comes as one move goes where it was let go`() async throws {
    let host = try await Host(expanded: [1, 9])

    try host.press(row: 1)
    host.flick(by: host.top(ofRow: 5) - host.top(ofRow: 1) + 10)
    #expect(host.controller.isDragging)
    expectNoDifference(host.controller.drag?.target, host.controller.drag?.home)
    host.release()
    #expect(host.moves.value == [.init(item: .request(UUID(3)), move: .init(collectionID: UUID(9), index: 1))])
  }

  @Test
  func `the other buttons do nothing during a drag`() async throws {
    let host = try await Host(expanded: [1])

    try host.press(row: 1)
    host.drag(by: 20)
    host.send(.rightMouseDown)
    host.send(.otherMouseDown)
    #expect(host.window.received.isEmpty)
    #expect(host.controller.isFollowing)
    host.release()

    host.send(.rightMouseDown)
    #expect(host.window.received == [.rightMouseDown])
  }

  @Test
  func `a drag that is cancelled moves nothing`() async throws {
    let host = try await Host(expanded: [1, 9])

    try host.press(row: 1)
    host.drag(by: 200)
    #expect(host.controller.isDragging)
    host.controller.dragCancelled()
    expectNoDifference(host.controller.drag?.target, host.controller.drag?.home)
    host.release()

    try await Host.wait { !host.controller.isDragging }
    #expect(!host.controller.isDragging)
    #expect(host.moves.value.isEmpty)
  }

  @Test
  func `a closed collection opens while the drag waits on it`() async throws {
    let host = try await Host(expanded: [1])

    try host.press(row: 1)
    let middle = host.top(ofRow: 4) - SidebarMetrics.rowPitch + SidebarMetrics.rowHeight / 2
    host.drag(to: middle + 1)
    #expect(host.controller.drag?.closedReceiver == UUID(9))
    host.drag(to: middle + 8)

    try await Host.wait { host.controller.drag?.closedReceiver == nil }
    expectNoDifference(host.controller.drag?.target.move, .init(collectionID: UUID(9), index: 0))
    #expect(host.table.numberOfRows == 7)
    host.controller.dragCancelled()
    try await Host.wait { host.table.numberOfRows == 5 }
    #expect(host.table.numberOfRows == 5)
  }

  @Test
  func `rows can't be dragged while the list is filtered`() async throws {
    let host = try await Host(expanded: [1], search: "e")

    try host.press(row: 1)
    #expect(host.controller.pressed != nil)
    host.drag(by: 100)
    #expect(!host.controller.isDragging)
    host.release()
  }

  @Test
  func `nothing keeps the drags of a list that is gone`() async throws {
    weak var controller: OutlineDragController?
    try await {
      let host = try await Host(expanded: [1])
      controller = host.controller
      host.window.contentView = nil
    }()

    try await Host.wait { controller == nil }
    #expect(controller == nil)
  }
}

@MainActor
private final class Host {
  struct Moved: Equatable {
    var item: CollectionTree.Item
    var move: CollectionsOutline.Move
  }

  final class Window: NSWindow {
    private(set) var received = [NSEvent.EventType]()

    override func sendEvent(_ event: NSEvent) {
      received.append(event.type)
    }
  }

  let store: StoreOf<CollectionsFeature>
  let window: Window
  let table: NSTableView
  let grip: GripView
  let controller: OutlineDragController
  let moves: LockIsolated<[Moved]>
  private var press: CGPoint = .zero
  private var number = 0

  init(expanded: Set<Int>, search: String = "", height: CGFloat = 600) async throws {
    _ = NSApplication.shared
    let moves = LockIsolated([Moved]())
    var state = CollectionsFeature.State()
    state.library = .init(
      collections: [
        Self.collection(1, "API", order: 0),
        Self.collection(2, "Orders", in: 1, order: 1),
        Self.collection(9, "Health", order: 1),
      ],
      requests: [
        Self.request(3, "Users", in: 1, order: 0),
        Self.request(5, "Create order", in: 2, order: 0),
        Self.request(6, "Cancel order", in: 2, order: 1),
        Self.request(4, "Teams", in: 1, order: 2),
        Self.request(10, "Ping", in: 9, order: 0),
        Self.request(11, "Metrics", in: 9, order: 1),
      ],
    )
    state.expandedCollectionIDs = Set(expanded.map { UUID($0) })
    state.searchText = search
    store = Store(initialState: state) {
      Reduce<CollectionsFeature.State, CollectionsFeature.Action> { state, action in
        switch action {
        case let .selectionChanged(selection):
          state.selection = selection

        case let .moveRequested(item, move):
          moves.withValue { $0.append(Moved(item: item, move: move)) }
          Self.apply(move, to: item, in: &state)

        default:
          break
        }
        return .none
      }
    }
    self.moves = moves
    window = Window(
      contentRect: NSRect(x: 0, y: 0, width: 256, height: height),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let content = NSHostingView(rootView: CollectionsSidebar(store: store))
    window.contentView = content
    window.orderFrontRegardless()
    let rows = store.outline.rows.count
    try await Self.wait { Self.find(NSTableView.self, in: content)?.numberOfRows == rows }
    table = try #require(Self.find(NSTableView.self, in: content))
    grip = try #require(Self.find(GripView.self, in: content))
    controller = grip.controller
    controller.feedback = {
    }
    try await Self.wait { [controller] in controller.table != nil && controller.outline.rows.count == rows }
    content.layoutSubtreeIfNeeded()
  }

  isolated deinit {
    window.orderOut(nil)
  }

  func top(ofRow row: Int) -> CGFloat {
    let places = OutlineLayout(store.outline.rows).places
    return controller.origin + places[row].top
  }

  func center(ofRow row: Int) -> CGPoint {
    let rect = table.rect(ofRow: row)
    return table.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
  }

  func marks(inRow row: Int) -> [CGPoint] {
    func marks(in view: NSView) -> [NSView] {
      view is OutlineButtonMark.MarkView ? [view] : view.subviews.flatMap(marks)
    }
    window.contentView?.layoutSubtreeIfNeeded()
    guard let rowView = table.rowView(atRow: row, makeIfNecessary: false) else { return [] }
    return marks(in: rowView)
      .map { $0.convert(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil) }
      .sorted { $0.x < $1.x }
  }

  func press(row: Int) throws {
    press = center(ofRow: row)
    number += 1
    try grip.mouseDown(with: event(.leftMouseDown, at: press))
  }

  func drag(by distance: CGFloat) {
    flick(by: distance)
    if controller.isDragging {
      flick(by: distance)
    }
  }

  func flick(by distance: CGFloat) {
    guard let event = try? event(.leftMouseDragged, at: CGPoint(x: press.x, y: press.y - distance)) else { return }
    grip.mouseDragged(with: event)
  }

  func drag(to y: CGFloat) {
    drag(by: y - grip.convert(press, from: nil).y)
  }

  func release() {
    guard let event = try? event(.leftMouseUp, at: press) else { return }
    grip.mouseUp(with: event)
  }

  func send(_ type: NSEvent.EventType) {
    guard let event = try? event(type, at: press) else { return }
    NSApp.sendEvent(event)
  }

  func view(at point: CGPoint, for type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags = []) -> NSView? {
    guard let event = try? event(type, at: point, modifiers: modifiers) else { return nil }
    NSApp.postEvent(event, atStart: true)
    _ = NSApp.nextEvent(matching: .any, until: .now + 1, inMode: .default, dequeue: true)
    return window.contentView?.hitTest(point)
  }

  private func event(
    _ type: NSEvent.EventType,
    at point: CGPoint,
    modifiers: NSEvent.ModifierFlags = [],
  ) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(
      with: type,
      location: point,
      modifierFlags: modifiers,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: number,
      clickCount: 1,
      pressure: 1,
    ))
  }

  static func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 150 where !condition() {
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  static func find<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
    (view as? View) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
  }

  private nonisolated static func collection(
    _ id: Int,
    _ name: String,
    in parent: Int? = nil,
    order: Int,
  ) -> SavedRequestCollection {
    SavedRequestCollection(
      id: UUID(id),
      spaceId: Space.defaultID,
      parentCollectionId: parent.map { UUID($0) },
      name: name,
      sortOrder: order,
      createdAtTimeInterval: 0,
    )
  }

  private nonisolated static func request(_ id: Int, _ name: String, in collection: Int, order: Int) -> SavedRequestSummary {
    request(UUID(id), name, in: UUID(collection), order: order)
  }

  private nonisolated static func request(_ id: UUID, _ name: String, in collection: UUID, order: Int) -> SavedRequestSummary {
    SavedRequestSummary(
      id: id,
      collectionId: collection,
      name: name,
      method: "GET",
      urlString: "https://example.com/orders",
      sortOrder: order,
      createdAtTimeInterval: 0,
      headersData: Data("[]".utf8),
    )
  }

  private nonisolated static func apply(
    _ move: CollectionsOutline.Move,
    to item: CollectionTree.Item,
    in state: inout CollectionsFeature.State,
  ) {
    var siblings = state.outline.tree.items(in: move.collectionID).filter { $0 != item }
    siblings.insert(item, at: move.index)
    for (order, sibling) in siblings.enumerated() {
      switch sibling {
      case let .collection(id):
        guard let index = state.library.collections.firstIndex(where: { $0.id == id }) else { continue }
        state.library.collections[index].parentCollectionId = move.collectionID
        state.library.collections[index].sortOrder = order

      case let .request(id):
        guard
          let index = state.library.requests.firstIndex(where: { $0.id == id }),
          let collection = move.collectionID
        else { continue }
        let request = state.library.requests[index]
        state.library.requests[index] = Self.request(id, request.name, in: collection, order: order)
      }
    }
  }
}
