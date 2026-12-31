import AppKit
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SpaceAccessClient
import SQLiteData
import SwiftUI
import Testing
@testable import RequestWindowFeature

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SavedRequestSubtitleTests {
  private let users: UUID = .init(41)

  @Test
  func `a saved request says which collections it is in, and a press shows the last one`() async throws {
    let library = Library()
    let store = try Self.makeStore()
    store.send(.open(Self.saved))
    let page = Page(RequestWindowView(
      store: store,
      pathOfRequest: { $0 == UUID(1) ? library.path : nil },
    ) { _ in
      EmptyView()
    } saveLocation: {
      EmptyView()
    } showCollection: {
      library.shown.append($0)
    })
    try await page.until("it says that it is saved") { page.words.contains("Saved request") }
    #expect(page.path == nil)

    library.path = CollectionPath(collectionID: users, names: ["Backoffice", "Users"])
    try await page.until("its path shows") { page.path?.words == "Backoffice › Users" }
    #expect(!page.words.contains("Saved request"))
    #expect(page.unsaved == nil)

    library.path = CollectionPath(collectionID: users, names: ["People"])
    try await page.until("its path follows") { page.path?.words == "People" }

    store.send(.editor(.binding(.set(\.urlString, "https://example.com/changed"))))
    try await page.until("its edits are said") { page.unsaved?.words == "Unsaved changes" }
    #expect(page.path?.words == "People")

    page.pressPath()
    #expect(library.shown == [users])
  }

  @Test
  func `a new request has no path`() async throws {
    let store = try Self.makeStore()
    store.send(.open(RepeatableRequest(id: UUID(1), source: .new, name: "", method: "GET", urlString: "https://")))
    let page = Page(RequestWindowView(
      store: store,
      pathOfRequest: { CollectionPath(collectionID: $0, names: ["Backoffice"]) },
    ) { _ in
      EmptyView()
    } saveLocation: {
      EmptyView()
    })
    try await page.until("it says that it is new") { page.words.contains("New Request") }
    #expect(page.path == nil)
  }

  @Test
  func `in a narrow place the path is cut, and the edits are read whole`() async throws {
    let subtitle = SavedRequestSubtitle(
      path: CollectionPath(collectionID: users, names: ["Backoffice for Partners", "Accounts and Users"]),
      hasUnsavedChanges: true,
      showCollection: { _ in },
    )
    let wide = Page(subtitle.frame(width: 600, alignment: .leading))
    let narrow = Page(subtitle.frame(width: 160, alignment: .leading))
    try await wide.until("the wide one is there") { wide.path != nil && wide.unsaved != nil }
    try await narrow.until("the narrow one is there") { narrow.path != nil && narrow.unsaved != nil }

    let whole = try #require(wide.path?.frame.width)
    let cut = try #require(narrow.path?.frame.width)
    #expect(cut < whole)
    let wideEdits = try #require(wide.unsaved?.frame.width)
    let narrowEdits = try #require(narrow.unsaved?.frame.width)
    #expect(abs(narrowEdits - wideEdits) < 1)
    #expect(narrow.path?.words == "Backoffice for Partners › Accounts and Users")
  }

  private static var saved: RepeatableRequest {
    RepeatableRequest(
      id: UUID(1),
      source: .saved(UUID(1)),
      name: "List users",
      method: "GET",
      urlString: "https://example.com/users",
    )
  }

  private static func makeStore() throws -> StoreOf<RequestWindowFeature> {
    let database = try DatabaseQueue()
    return Store(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.spaceAccess = .personal
      $0.uuid = .incrementing
    }
  }
}

@MainActor
@Observable
private final class Library {
  var path: CollectionPath?
  @ObservationIgnored var shown: [UUID] = []
}

@MainActor
private final class Page {
  struct Part {
    let words: String
    let frame: NSRect
  }

  private let window: NSWindow

  init(_ content: some View) {
    _ = NSApplication.shared
    window = NSWindow(
      contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 480),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: content)
    window.orderFrontRegardless()
  }

  isolated deinit {
    window.orderOut(nil)
  }

  var path: Part? {
    part("requestCollectionPath")
  }

  var unsaved: Part? {
    part("requestUnsavedChanges")
  }

  var words: [String] {
    elements.filter { !($0 is NSView) && !($0 is NSCell) }.map { Self.text(of: $0) }
  }

  func pressPath() {
    let path = elements.first { Self.value("accessibilityIdentifier", of: $0) as? String == "requestCollectionPath" }
    _ = (path as AnyObject?)?.accessibilityPerformPress?()
  }

  private func part(_ identifier: String) -> Part? {
    let element = elements.first { Self.value("accessibilityIdentifier", of: $0) as? String == identifier }
    guard let element else { return nil }
    return Part(words: Self.text(of: element), frame: (element as AnyObject).accessibilityFrame?() ?? .zero)
  }

  private static func text(of element: NSObject) -> String {
    let texts = ["accessibilityLabel", "accessibilityValue"].compactMap { value($0, of: element) as? String }
    return texts.first { !$0.isEmpty } ?? ""
  }

  private static func value(_ name: String, of element: NSObject) -> Any? {
    element.responds(to: NSSelectorFromString(name)) ? element.value(forKey: name) : nil
  }

  private var elements: [NSObject] {
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    window.contentView?.layoutSubtreeIfNeeded()
    var found = [NSObject]()
    func collect(_ element: NSObject) {
      found.append(element)
      (Self.value("accessibilityChildren", of: element) as? [NSObject])?.forEach(collect)
    }
    window.contentView.map(collect)
    return found
  }

  func until(_ what: Comment, _ isReached: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(20)
    while !isReached() {
      guard ContinuousClock.now < end else {
        Issue.record(what)
        return
      }
      try await Task.sleep(for: .milliseconds(10))
      window.contentView?.layoutSubtreeIfNeeded()
    }
  }
}
