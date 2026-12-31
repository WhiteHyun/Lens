import CustomDump
import Foundation
import LensDatabase
import LensFoundation
import SQLiteData
import Testing
import WorkspaceStoreClient

struct UncheckedRowWritesTests {
  private let database: any DatabaseWriter
  private let orders: UUID = .init()
  private let unchecked: UncheckedRows = .init(
    parameters: [UncheckedRows.Pair(position: 0, text: "page=1")],
    headers: [UncheckedRows.Header(position: 1, name: "X-Debug", value: "1")],
    fields: [UncheckedRows.Pair(position: 2, text: "note=a+b")],
  )

  init() throws {
    database = try LensDatabase.makeTemporary()
    try database.write { [orders] db in
      try CollectionStore.createCollection(id: orders, name: "Orders", parentID: nil, inSpace: Space.defaultID, db: db)
    }
  }

  private func request(id: UUID = UUID(), unchecked: UncheckedRows = .init()) -> RepeatableRequest {
    RepeatableRequest(
      id: id,
      source: .new,
      name: "Search",
      method: "GET",
      urlString: "https://api.example.com/orders",
      headers: [OrderedRequestHeader(name: "Accept", value: "*/*")],
      unchecked: unchecked,
    )
  }

  @discardableResult
  private func write(_ write: WorkspaceWrite) throws -> WorkspaceWriteResult {
    try database.write { db in try WorkspaceWrites.apply(write, db: db) }
  }

  private func save(_ request: RepeatableRequest) throws -> UUID {
    let id = UUID()
    try write(.saveRequest(SaveRequestWrite(
      request: request,
      name: request.name,
      destination: .existing(orders),
      spaceID: Space.defaultID,
      requestID: id,
      newCollectionID: UUID(),
      createdAt: 0,
      wasWritten: false,
    )))
    return id
  }

  private func saved(_ id: UUID) throws -> RepeatableRequest {
    try #require(try database.read { db in
      try SavedRequest.find(id).fetchOne(db).map { try RepeatableRequest.saved($0, db: db) }
    })
  }

  private func rows() throws -> [SavedRequestUncheckedRecord] {
    try database.read { db in try SavedRequestUncheckedRecord.fetchAll(db) }
  }

  private func overwrite(_ id: UUID, with text: String) throws {
    try database.write { db in
      try SavedRequestUncheckedRecord
        .upsert { SavedRequestUncheckedRecord(id: id, rowsData: Data(text.utf8)) }
        .execute(db)
    }
  }

  @Test
  func `a request is saved with its unchecked rows and read back with them`() throws {
    let id = try save(request(unchecked: unchecked))

    let read = try saved(id)
    expectNoDifference(read.unchecked, unchecked)
    #expect(read.urlString == "https://api.example.com/orders")
    expectNoDifference(read.headers.map(\.name), ["Accept"])
    let inSpace = try database.read { db in try RequestUncheckedStore.rows(inSpace: Space.defaultID, db: db) }
    expectNoDifference(inSpace, [id: unchecked])
  }

  @Test
  func `a request with nothing unchecked has no row, and checking the last one takes it away`() throws {
    let bare = try save(request())
    #expect(try rows().isEmpty)
    #expect(try saved(bare).unchecked.isEmpty)

    let id = try save(request(unchecked: unchecked))
    var edited = try saved(id)
    edited.unchecked = .init()
    try write(.updateSavedRequest(id: id, request: edited, spaceID: Space.defaultID))
    #expect(try rows().isEmpty)
  }

  @Test
  func `an edit of the request writes the rows it has by now`() throws {
    let id = try save(request(unchecked: unchecked))
    var edited = try saved(id)
    edited.unchecked.headers = []
    edited.urlString = "https://api.example.com/orders?sort=asc"
    try write(.updateSavedRequest(id: id, request: edited, spaceID: Space.defaultID))

    try expectNoDifference(saved(id), edited)
  }

  @Test
  func `rows that say the same aren't written again`() throws {
    let id = try save(request(unchecked: UncheckedRows(parameters: unchecked.parameters)))
    try overwrite(id, with: #"{"parameters":[{"text":"page=1","position":0}],"headers":[],"fields":[]}"#)
    let written = try rows()

    try write(.updateSavedRequest(id: id, request: saved(id), spaceID: Space.defaultID))

    try expectNoDifference(rows(), written)
  }

  @Test
  func `rows this build can't read are nothing unchecked, and stay where they are`() throws {
    let id = try save(request(unchecked: unchecked))
    try overwrite(id, with: #"{"columns":3}"#)
    let written = try rows()

    var edited = try saved(id)
    #expect(edited.unchecked.isEmpty)
    let inSpace = try database.read { db in try RequestUncheckedStore.rows(inSpace: Space.defaultID, db: db) }
    #expect(inSpace.isEmpty)
    edited.name = "Search orders"
    try write(.updateSavedRequest(id: id, request: edited, spaceID: Space.defaultID))
    try expectNoDifference(rows(), written)

    edited.unchecked = unchecked
    try write(.updateSavedRequest(id: id, request: edited, spaceID: Space.defaultID))
    try expectNoDifference(saved(id).unchecked, unchecked)
  }

  @Test
  func `an agent's save leaves the rows, and a new request of its has none`() throws {
    func put(_ id: UUID) throws {
      try write(.putSavedRequest(SavedRequestPut(
        id: id,
        collectionID: orders,
        name: "Search",
        method: "POST",
        url: "https://api.example.com/v2/orders",
        headersData: JSONEncoder().encode([OrderedRequestHeader]()),
        body: Data("a=1".utf8),
        spaceID: Space.defaultID,
        auth: nil,
      )))
    }
    let id = try save(request(unchecked: unchecked))
    try put(id)
    try expectNoDifference(saved(id).unchecked, unchecked)
    #expect(try saved(id).urlString == "https://api.example.com/v2/orders")

    let new = UUID()
    try put(new)
    #expect(try saved(new).unchecked.isEmpty)
  }

  @Test
  func `dropped requests aren't undone once a row was unchecked in them`() throws {
    let dropped = request(unchecked: unchecked)
    try write(.saveDroppedRequests([dropped], collectionID: orders, spaceID: Space.defaultID))
    try expectNoDifference(saved(dropped.id).unchecked, unchecked)

    var edited = try saved(dropped.id)
    edited.unchecked.fields = []
    try write(.updateSavedRequest(id: dropped.id, request: edited, spaceID: Space.defaultID))
    #expect(throws: WorkspaceWriteError.self) {
      try write(.undoDroppedRequests([dropped], collectionID: orders, spaceID: Space.defaultID))
    }

    edited.unchecked = unchecked
    try write(.updateSavedRequest(id: dropped.id, request: edited, spaceID: Space.defaultID))
    try write(.undoDroppedRequests([dropped], collectionID: orders, spaceID: Space.defaultID))
    #expect(try rows().isEmpty)
  }

  @Test
  func `renaming a request leaves its rows and deleting it takes them along`() throws {
    let id = try save(request(unchecked: unchecked))
    try write(.renameSavedRequest(id: id, name: "Search orders", spaceID: Space.defaultID))
    try expectNoDifference(saved(id).unchecked, unchecked)

    try write(.deleteSavedRequest(id: id, spaceID: Space.defaultID))
    #expect(try rows().isEmpty)
  }
}
