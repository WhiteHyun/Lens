import CollectionsFeature
import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import Testing
import WorkspaceStoreClient
@testable import Lens

struct CollectionImportSelectionTests {
  private func sample() throws -> CollectionImport {
    try CollectionImport(Data(#"""
      {"info":{"name":"Shop"},"variable":[{"key":"token","value":"local"}],"item":[
        {"name":"Orders","item":[{"name":"List","request":{"method":"GET","url":"https://qa.lens.test/orders"}},
          {"name":"List","request":{"method":"GET","url":"https://qa.lens.test/orders","body":{"mode":"raw","raw":"other"}}},
          {"name":"List","request":{"method":"POST","url":"https://qa.lens.test/orders"}},
          {"name":"List","request":{"method":"GET","url":"https://qa.lens.test/orders?page=2"}},
          {"name":"All","request":{"method":"GET","url":"https://qa.lens.test/orders"}}]},
        {"name":"Users","item":[{"name":"Nested","item":[
          {"name":"List","request":{"method":"GET","url":"https://qa.lens.test/orders"}}]}]},
        {"name":"Empty","item":[]}]}
      """#.utf8))
  }

  @Test
  func `defaults and partial tree`() throws {
    let file = try sample()
    var selection = CollectionImportSelection(file: file, library: .init())
    #expect(selection.groups.map(\.path) == [["Shop", "Orders"], ["Shop", "Users", "Nested"]])
    #expect(selection.selected.count == 5)
    #expect(selection.matches == [file.plan.folders[1].requests[1].id: .repeated])
    #expect(selection.plan().folders.count == 4)
    #expect(selection.plan().values == ["token": "local"])
    let only = try #require(selection.groups.last?.requests.first)
    selection.selected = [only.id]
    selection.includeEnvironment = false
    let plan = selection.plan()
    #expect(plan.folders.map(\.name) == ["Shop", "Users", "Nested"])
    #expect(plan.folders[2].parent == plan.folders[1].id)
    #expect(plan.folders[1].parent == plan.folders[0].id)
    #expect(plan.folders.flatMap(\.requests) == [only])
    #expect(plan.values.isEmpty)
    #expect(plan.environmentName == nil)
    selection.selected = []
    #expect(!selection.canImport)
    #expect(selection.plan().folders.isEmpty)
  }

  @Test
  func `reimport and explicit copy`() throws {
    let db = try LensDatabase.makeTemporary()
    let space = Space.defaultID
    let first = try CollectionImportSelection(file: sample(), library: .init()).plan()
    _ = try db.write { try WorkspaceWrites.apply(.importRequests(first, spaceID: space), db: $0) }
    let library = try db.read { try CollectionsRequest(spaceId: space).fetch($0) }
    let file = try sample()
    var selection = CollectionImportSelection(file: file, library: library)
    #expect(!selection.canImport)
    #expect(selection.plan().folders.isEmpty)
    #expect(selection.matches.count == 6)
    #expect(selection.matches.values.allSatisfy { $0 == .saved })
    #expect(selection.environment == "Shop (2)")
    let copy = file.plan.folders[1].requests[1]
    let original = first.folders[1].requests[0]
    selection.selected = [copy.id]
    selection.includeEnvironment = true
    let plan = selection.plan()
    #expect(plan.environmentName == "Shop (2)")
    #expect(plan.folders.map(\.id) == Array(first.folders.prefix(2)).map(\.id))
    _ = try db.write { try WorkspaceWrites.apply(.importRequests(plan, spaceID: space), db: $0) }
    try db.read { db in
      let updated = try CollectionsRequest(spaceId: space).fetch(db)
      #expect(updated.collections == library.collections)
      #expect(updated.requests.count == 6)
      for request in [original, copy] {
        let saved = try #require(try SavedRequest.find(request.id).fetchOne(db))
        #expect(try RepeatableRequest.saved(saved, db: db).body == request.body)
      }
      #expect(try RequestEnvironmentStore.selected(inSpace: space, db: db) == nil)
    }
  }

  @Test
  func `an import opens its top collection, and one into a collection already there the way to its requests`() throws {
    let database = try LensDatabase.makeTemporary()
    let space = Space.defaultID
    let first = try CollectionImportSelection(file: sample(), library: .init()).plan()
    #expect(first.shownFolder?.name == "Shop")
    #expect(first.requestCount == 5)
    #expect(first.openedFolderIDs == [first.folders[0].id])

    _ = try database.write { try WorkspaceWrites.apply(.importRequests(first, spaceID: space), db: $0) }
    let library = try database.read { try CollectionsRequest(spaceId: space).fetch($0) }
    let file = try sample()
    var selection = CollectionImportSelection(file: file, library: library)
    selection.selected = [file.plan.folders[1].requests[1].id]
    let second = selection.plan()
    #expect(second.shownFolder?.id == first.folders[0].id)
    #expect(second.requestCount == 1)
    #expect(second.openedFolderIDs == [first.folders[0].id, first.folders[1].id])
  }

  @Test
  func `settings changed during review`() throws {
    let database = try LensDatabase.makeTemporary()
    let space = Space.defaultID
    let first = try sample()
    let root = first.plan.folders[0].id
    _ = try database.write { try WorkspaceWrites.apply(.importRequests(first.plan, spaceID: space), db: $0) }
    let file = try sample()
    func preview() throws -> CollectionImportSelection {
      let library = try database.read { try CollectionsRequest(spaceId: space).fetch($0) }
      return CollectionImportSelection(file: file, library: library)
    }
    var original = try preview()
    original.selected = [file.plan.folders[1].requests[0].id]
    let stale = original.plan()
    _ = try database.write {
      try WorkspaceWrites.apply(
        .setCollectionHeaders(id: root, headers: [.init(name: "X-Team", value: "test")], spaceID: space),
        db: $0,
      )
    }
    var updated = try preview()
    #expect(!original.hasSameTargets(as: updated))
    #expect(updated.destinations.isEmpty)
    updated.selected = original.selected
    #expect(updated.plan().folders.first?.id == file.plan.folders.first?.id)
    #expect(throws: WorkspaceWriteError.self) {
      try database.write { try WorkspaceWrites.apply(.importRequests(stale, spaceID: space), db: $0) }
    }
    #expect(try database.read { try SavedRequest.find(file.plan.folders[1].requests[0].id).fetchOne($0) } == nil)
  }

  @Test
  func `ambiguous parents are never reused`() throws {
    let file = try sample()
    let roots = (0 ... 1).map {
      SavedRequestCollection(id: UUID(), spaceId: Space.defaultID, name: "Shop", sortOrder: $0, createdAtTimeInterval: 0)
    }
    let child = SavedRequestCollection(
      id: UUID(),
      spaceId: Space.defaultID,
      parentCollectionId: roots[0].id,
      name: "Orders",
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    let selection = CollectionImportSelection(file: file, library: .init(collections: roots + [child]))
    #expect(selection.destinations.isEmpty)
  }

  @Test
  func `environment only requires opt in on collision`() throws {
    let file = try CollectionImport(Data(#"{"name":"QA","values":[{"key":"key","value":"local"}]}"#.utf8))
    var selection = CollectionImportSelection(file: file, library: .init(environmentNames: ["ｑａ", "QA (2)"]))
    #expect(!selection.canImport)
    #expect(selection.plan().values.isEmpty)
    selection.includeEnvironment = true
    #expect(selection.canImport)
    #expect(selection.plan().shownFolder == nil)
    #expect(selection.plan().environmentName == "QA (3)")
    #expect(selection.plan().values == ["key": "local"])
  }

  @Test
  func `long environment name leaves room for suffix`() throws {
    let base = String(repeating: "a", count: RequestEnvironmentStore.maxNameLength)
    let file = try CollectionImport(Data(#"{"name":"  \#(base)long  ","values":[]}"#.utf8))
    let selection = CollectionImportSelection(file: file, library: .init(environmentNames: [base]))
    #expect(selection.isEnvironmentCopy)
    #expect(selection.environment == String(base.dropLast(4)) + " (2)")
    #expect(!selection.canImport)
  }
}
