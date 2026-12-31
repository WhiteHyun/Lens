import AppKit
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SwiftUI
import Testing
@testable import CollectionsFeature

@MainActor
struct CollectionsListSelectionTests {
  @Test
  func `the list shows a selection made in code, and a row selected in the list reaches the store`() async throws {
    let api = SavedRequestCollection(
      id: UUID(1),
      spaceId: Space.defaultID,
      name: "API",
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    let requests = [(2, "Orders"), (3, "Users")].map { number, name in
      SavedRequestSummary(
        id: UUID(number),
        collectionId: api.id,
        name: name,
        method: "GET",
        urlString: "https://example.com/\(number)",
        sortOrder: number,
        createdAtTimeInterval: 0,
        headersData: Data("[]".utf8),
      )
    }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: requests)
    state.expandedCollectionIDs = [api.id]
    let store = Store(initialState: state) {
      Reduce<CollectionsFeature.State, CollectionsFeature.Action> { state, action in
        if case let .selectionChanged(selection) = action {
          state.selection = selection
        }
        return .none
      }
    }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 256, height: 600),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: CollectionsSidebar(store: store))
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }
    try await Self.wait { window.contentView.flatMap(Self.table)?.numberOfRows == 3 }
    let table = try #require(window.contentView.flatMap(Self.table))
    #expect(table.numberOfRows == 3)
    #expect(table.selectionHighlightStyle == .none)

    store.send(.selectionChanged(.request(UUID(3))))
    try await Self.wait { Array(table.selectedRowIndexes) == [2] }
    #expect(Array(table.selectedRowIndexes) == [2])

    table.selectRowIndexes([1], byExtendingSelection: false)
    try await Self.wait { store.selection == .request(UUID(2)) }
    #expect(store.selection == .request(UUID(2)))
  }

  @Test
  func `a row that a tab selects comes into view just far enough, and one clicked stays put`() async throws {
    let store = Store(initialState: Self.library(ofRequests: 60)) {
      CollectionsFeature()
    }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 256, height: 300),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: CollectionsSidebar(store: store))
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }
    try await Self.wait { window.contentView.flatMap(Self.table)?.numberOfRows == 61 }
    let table = try #require(window.contentView.flatMap(Self.table))
    #expect(table.visibleRect.maxY < table.rect(ofRow: 40).minY)
    let left = table.visibleRect.minX

    store.send(.selectionRestored(.request(UUID(140))))
    try await Self.wait { table.visibleRect.maxY >= table.rect(ofRow: 40).maxY }
    #expect(table.visibleRect.maxY == table.rect(ofRow: 40).maxY)
    #expect(table.visibleRect.minX == left)

    let place = table.visibleRect
    store.send(.selectionRestored(.request(UUID(138))))
    try await Task.sleep(for: .milliseconds(200))
    #expect(table.visibleRect == place)

    store.send(.disclosureButtonTapped(UUID(1)))
    try await Self.wait { table.numberOfRows == 1 }
    store.send(.selectionRestored(.request(UUID(102))))
    try await Task.sleep(for: .milliseconds(200))
    #expect(table.numberOfRows == 1)
  }

  @Test
  func `a collection shown from elsewhere comes into view, also out of a search`() async throws {
    var state = Self.library(ofRequests: 60)
    state.library.collections.append(SavedRequestCollection(
      id: UUID(2),
      spaceId: Space.defaultID,
      name: "Backoffice",
      sortOrder: 1,
      createdAtTimeInterval: 0,
    ))
    state.searchText = "Request 7"
    let store = Store(initialState: state) {
      CollectionsFeature()
    }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 256, height: 300),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: CollectionsSidebar(store: store))
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }
    try await Self.wait { window.contentView.flatMap(Self.table)?.numberOfRows == 2 }
    let table = try #require(window.contentView.flatMap(Self.table))

    store.send(.revealCollection(UUID(2)))
    try await Self.wait {
      table.numberOfRows == 62 && table.visibleRect.maxY >= table.rect(ofRow: 61).maxY
        && Array(table.selectedRowIndexes) == [61]
    }
    #expect(table.numberOfRows == 62)
    #expect(table.visibleRect.maxY >= table.rect(ofRow: 61).maxY)
    #expect(Array(table.selectedRowIndexes) == [61])
  }

  private static func library(ofRequests count: Int) -> CollectionsFeature.State {
    var state = CollectionsFeature.State()
    state.library = .init(
      collections: [
        SavedRequestCollection(
          id: UUID(1),
          spaceId: Space.defaultID,
          name: "API",
          sortOrder: 0,
          createdAtTimeInterval: 0,
        )
      ],
      requests: (1 ... count).map { number in
        SavedRequestSummary(
          id: UUID(100 + number),
          collectionId: UUID(1),
          name: "Request \(number)",
          method: "GET",
          urlString: "https://example.com/\(number)",
          sortOrder: number,
          createdAtTimeInterval: 0,
          headersData: Data("[]".utf8),
        )
      },
    )
    state.expandedCollectionIDs = [UUID(1)]
    return state
  }

  private static func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 400 where !condition() {
      try await Task.sleep(for: .milliseconds(50))
    }
  }

  private static func table(in view: NSView) -> NSTableView? {
    if let table = view as? NSTableView {
      return table
    }
    for child in view.subviews {
      if let table = table(in: child) {
        return table
      }
    }
    return nil
  }
}
