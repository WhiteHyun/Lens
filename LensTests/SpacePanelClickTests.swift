import AppKit
import ComposableArchitecture
import CustomDump
import DesignTokens
import Foundation
import LensFoundation
import ManageSpacesFeature
import SpaceAccessClient
import SpaceManagementClient
import SpacesFeature
import SwiftUI
import Testing

@MainActor
struct SpacePanelClickTests {
  private let work: Space = .init(id: UUID(), name: "Work", sortOrder: 1)
  private let home: Space = .init(id: UUID(), name: "Home", sortOrder: 2)

  @Test
  func `a click on the name goes to the Space, as one on the rest of its panel`() async throws {
    let manager = try await HostedManager([.makeDefault(), work, home])

    try manager.clickName(inPanel: 1)
    try await manager.wait { manager.log.isClosed && !manager.log.opened.isEmpty }

    expectNoDifference(manager.log.opened, [work.id])
    #expect(manager.log.isClosed)
    #expect(manager.editing.renamingSpaceId == nil)
  }

  @Test
  func `the name being edited is saved when another Space is chosen`() async throws {
    let manager = try await HostedManager([.makeDefault(), work, home])
    manager.edit(work, name: "Research")

    try manager.clickName(inPanel: 2)
    try await manager.wait { !manager.log.opened.isEmpty && !manager.log.savedNames.isEmpty }

    expectNoDifference(manager.log.savedNames, ["Research"])
    expectNoDifference(manager.log.opened, [home.id])
    #expect(manager.editing.renamingSpaceId == nil)
  }

  @Test
  func `the dot has the color that stands for the Space, not the stored one`() async throws {
    let manager = try await HostedManager(
      [.makeDefault(), work, home],
      colorHex: { [work] in $0.id == work.id ? "#FF0000" : $0.colorHex },
    )

    #expect(try manager.showsRed(inPanel: 1))
    #expect(try !manager.showsRed(inPanel: 2))
  }
}

@MainActor
private final class HostedManager {
  @MainActor
  final class Log {
    var isClosed = false
    var opened: [UUID] = []
    var savedNames: [String] = []
  }

  private static let size: CGSize = .init(width: 1000, height: 600)

  let log: Log
  private let store: StoreOf<ManageSpaces>
  private let window: NSWindow

  init(_ spaces: [Space], colorHex: @escaping (Space) -> String = { $0.colorHex }) async throws {
    let log = Log()
    let statuses = Dictionary(uniqueKeysWithValues: spaces.map {
      ($0.id, SpaceSharingStatus(access: .personal, participantCount: 0))
    })
    let store = Store(initialState: ManageSpaces.State()) { ManageSpaces() } withDependencies: {
      $0.spaceManagement.sharing = { AsyncStream { $0.yield(SpaceSharingSnapshot(statuses: statuses)) } }
      $0.spaceManagement.summaries = { SpaceSummaries() }
      $0.spaceManagement.switchSpace = { log.opened.append($0) }
      $0.spaceManagement.updateSpace = { log.savedNames.append($0.name) }
    }
    let spaceStore = Store(initialState: SpaceFeature.State(spaces: spaces)) { SpaceFeature() }
    let page = ManageSpacesView(
      store: store,
      spaces: spaceStore,
      canEditTheme: { _ in true },
      colorHex: colorHex,
      onDismiss: { log.isClosed = true },
      onEditTheme: { _ in },
      onNewSpace: {
      },
      wash: { _ in Color.clear },
    )
    let window = NSWindow(
      contentRect: CGRect(origin: CGPoint(x: -20000, y: -38000), size: Self.size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: page.frame(width: Self.size.width, height: Self.size.height))
    window.orderFrontRegardless()

    self.log = log
    self.store = store
    self.window = window
    try await wait { !editing.sharing.isEmpty }
    try #require(!editing.sharing.isEmpty)
  }

  isolated deinit {
    window.close()
  }

  var editing: SpaceEditing.State {
    store.state.editing
  }

  func edit(_ space: Space, name: String) {
    store.send(.editing(.renameButtonTapped(space)))
    store.send(.editing(.binding(.set(\.nameDraft, name))))
  }

  func clickName(inPanel index: Int) throws {
    let place = CGPoint(x: 20 + CGFloat(index) * 290 + AppLayout.Padding.lg + 10 + AppLayout.Padding.sm + 6, y: 75)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(NSEvent.mouseEvent(
        with: type,
        location: NSPoint(x: place.x, y: Self.size.height - place.y),
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1,
      ))
      window.sendEvent(event)
    }
  }

  func showsRed(inPanel index: Int) throws -> Bool {
    let page = try #require(window.contentView)
    page.layoutSubtreeIfNeeded()
    let picture = try #require(page.bitmapImageRepForCachingDisplay(in: page.bounds))
    page.cacheDisplay(in: page.bounds, to: picture)
    let scale = CGFloat(picture.pixelsWide) / page.bounds.width
    let middle = 20 + CGFloat(index) * 290 + AppLayout.Padding.lg + 5
    return (Int(55 * scale) ..< Int(95 * scale)).contains { row in
      guard let pixel = picture.colorAt(x: Int(middle * scale), y: row)?.usingColorSpace(.sRGB) else { return false }
      return pixel.alphaComponent > 0.9 && pixel.redComponent > 0.8
        && pixel.greenComponent < 0.35 && pixel.blueComponent < 0.35
    }
  }

  func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 250 where !isDone() {
      try await Task.sleep(for: .milliseconds(20))
    }
  }
}
