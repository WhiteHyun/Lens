import AppKit
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SQLiteData
import SwiftUI
import Testing
import VariableFieldUI
@testable import CollectionsFeature

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SharedHeaderRowsTests {
  @Test
  func `headers are typed with only Return between them, also while the list is written`() async throws {
    let hosted = try await Hosted()
    try hosted.putCaretInFirstField()
    hosted.type("Accept")
    hosted.pressReturn()
    hosted.type("*/*")
    hosted.pressReturn()
    #expect(hosted.texts == ["Accept", "*/*", "", ""])
    #expect(hosted.caret == 2)

    let written = [OrderedRequestHeader(name: "Accept", value: "*/*")]
    hosted.store.send(.headersEditSettled)
    try await hosted.until("the header is written") { hosted.store.library.headers[hosted.collection.id] == written }
    #expect(hosted.caret == 2)
    hosted.type("X-Tenant")
    hosted.pressReturn()
    hosted.type("a")
    #expect(hosted.store.headerRows.map { "\($0.name)=\($0.value)" } == ["Accept=*/*", "X-Tenant=a"])
    #expect(hosted.caret == 3)
  }
}

private struct Harness: View {
  let store: StoreOf<CollectionsFeature>
  @State private var rows: FieldRows<HeaderField> = .init()

  var body: some View {
    SharedHeaderRows(store: store, rows: rows)
      .modifier(SharedHeaderRowsSource(store: store, rows: rows))
      .frame(width: 480, height: 320, alignment: .top)
      .task { await store.send(.task).finish() }
  }
}

@MainActor
private final class Hosted {
  let store: StoreOf<CollectionsFeature>
  let collection: SavedRequestCollection = .init(
    id: UUID(1),
    spaceId: Space.defaultID,
    name: "API",
    sortOrder: 0,
    createdAtTimeInterval: 0,
  )
  private let window: NSWindow

  init() async throws {
    _ = NSApplication.shared
    let database = try LensDatabase.makeTemporary()
    let api = collection
    try await database.write { db in try SavedRequestCollection.insert { api }.execute(db) }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api])
    state.selection = .collection(api.id)
    state.headersCollectionID = api.id
    state.headerRows = [HeaderField(id: UUID(2))]
    store = Store(initialState: state) {
      CollectionsFeature()
    } withDependencies: {
      $0.continuousClock = ContinuousClock()
      $0.defaultDatabase = database
      $0.uuid = .incrementing
    }
    window = NSWindow(
      contentRect: NSRect(x: -10000, y: -10000, width: 480, height: 320),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Harness(store: store))
    window.orderFrontRegardless()
    try await until("the row is there") { texts.count == 2 }
  }

  isolated deinit {
    window.orderOut(nil)
  }

  private var fields: [NSTextField] {
    var views = [window.contentView].compactMap(\.self)
    var fields = [NSTextField]()
    while let view = views.popLast() {
      if let field = view as? NSTextField, field.isEditable {
        fields.append(field)
      }
      views += view.subviews
    }
    return fields.sorted { first, second in
      let first = first.convert(first.bounds, to: nil)
      let second = second.convert(second.bounds, to: nil)
      return first.midY == second.midY ? first.minX < second.minX : first.midY > second.midY
    }
  }

  var texts: [String] {
    fields.map(\.stringValue)
  }

  var caret: Int? {
    fields.firstIndex { $0.currentEditor() != nil && $0.currentEditor() === window.firstResponder }
  }

  func putCaretInFirstField() throws {
    let first = try #require(fields.first)
    #expect(window.makeFirstResponder(first))
  }

  func type(_ text: String) {
    (window.firstResponder as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
  }

  func pressReturn() {
    (window.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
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
