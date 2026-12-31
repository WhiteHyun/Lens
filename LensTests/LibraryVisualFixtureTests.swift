#if os(macOS)
import AppFeature
import AppKit
import CollectionsFeature
import ComposableArchitecture
import Dependencies
import LensDatabase
import LensFoundation
import LensPersistence
import SQLiteData
import StructuredQueries
import SwiftUI
import XCTest
@testable import Lens

final class LibraryVisualFixtureTests: XCTestCase {
  @MainActor
  func testCollectionsInteractiveFixture() async throws {
    guard ProcessInfo.processInfo.environment["LENS_LIBRARY_INTERACTIVE_QA"] == "1" else {
      throw XCTSkip("Set LENS_LIBRARY_INTERACTIVE_QA=1 to open the isolated Collections fixture.")
    }

    let database = try LensDatabase.makeTemporary()
    try await withDependencies {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSince1970: 1_789_776_000)
    } operation: {
      let persistence = PersistenceManager(database: database)
      persistence.ensureDefaultSpace()
      let accounts = SavedRequestCollection(
        id: UUID(),
        spaceId: Space.defaultID,
        name: "Accounts",
        sortOrder: 0,
        createdAtTimeInterval: 0,
      )
      let checkout = SavedRequestCollection(
        id: UUID(),
        spaceId: Space.defaultID,
        name: "Checkout",
        sortOrder: 1,
        createdAtTimeInterval: 0,
      )
      let headers = try JSONEncoder().encode([OrderedRequestHeader(name: "Accept", value: "application/json")])
      let requests = [
        SavedRequest(
          id: UUID(),
          collectionId: accounts.id,
          name: "List accounts",
          method: "GET",
          urlString: "https://example.com/accounts",
          headersData: headers,
          bodyData: nil,
          sortOrder: 0,
          createdAtTimeInterval: 0,
        ),
        SavedRequest(
          id: UUID(),
          collectionId: checkout.id,
          name: "Create checkout",
          method: "POST",
          urlString: "https://example.com/checkout",
          headersData: headers,
          bodyData: Data(#"{"items": ["demo"]}"#.utf8),
          sortOrder: 0,
          createdAtTimeInterval: 1,
        ),
      ]
      try await database.write { db in
        try SavedRequestCollection.insert { [accounts, checkout] }.execute(db)
        try SavedRequest.insert { requests }.execute(db)
      }

      let appState = AppState(
        persistence: persistence,
        systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
      )
      appState.selectedSidebarSection = .collections
      let view = HStack(spacing: 0) {
        CollectionsSidebarScreen(
          importFile: {
          },
          spaceMenu: { EmptyView() },
        )
        .frame(width: SidebarWidth.standard)
        CollectionsScreen(importFile: {
        })
      }
      .environment(appState)
      .task { await appState.appStore.send(.collections(.task)).finish() }
      let hostingView = NSHostingView(rootView: view)
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 940, height: 700),
        styleMask: [.titled, .closable, .resizable],
        backing: .buffered,
        defer: false,
      )
      window.title = "Lens Library QA"
      window.isReleasedWhenClosed = false
      window.minSize = NSSize(width: 480, height: 480)
      window.contentView = hostingView
      window.center()
      window.makeKeyAndOrderFront(nil)
      defer { window.orderOut(nil) }
      try await Task.sleep(for: .seconds(1))
      try capture(hostingView, name: "collections-initial")
      let deadline = Date().addingTimeInterval(120)
      while window.isVisible, Date() < deadline {
        try await Task.sleep(for: .seconds(1))
      }
      try capture(hostingView, name: "collections-after-interaction")
    }
  }

  @MainActor
  private func capture(_ view: NSView, name: String) throws {
    let directory = URL(fileURLWithPath: "/tmp/lens-library-fixtures", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    view.layoutSubtreeIfNeeded()
    let representation = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: representation)
    let data = try XCTUnwrap(representation.representation(using: .png, properties: [:]))
    try data.write(to: directory.appendingPathComponent("\(name).png"))
  }
}
#endif
