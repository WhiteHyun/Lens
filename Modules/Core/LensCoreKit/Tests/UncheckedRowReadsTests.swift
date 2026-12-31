import CustomDump
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPServer
import SQLiteData
import Testing
import WorkspaceStoreClient

@MainActor
struct UncheckedRowReadsTests {
  private let database: any DatabaseWriter
  private let collectionID: UUID = .init()
  private let requestID: UUID = .init()
  private let unchecked: UncheckedRows = .init(
    parameters: [UncheckedRows.Pair(position: 1, text: "q=a%20b+c")],
    headers: [UncheckedRows.Header(position: 0, name: "X-Debug", value: "1")],
    fields: [UncheckedRows.Pair(position: 0, text: "full+name=a+b")],
  )

  init() throws {
    database = try LensDatabase.makeTemporary()
    try database.write { [collectionID, requestID, unchecked] db in
      try CollectionStore.createCollection(
        id: collectionID,
        name: "Orders",
        parentID: nil,
        inSpace: Space.defaultID,
        db: db,
      )
      _ = try WorkspaceWrites.apply(
        .saveRequest(SaveRequestWrite(
          request: RepeatableRequest(
            id: requestID,
            source: .new,
            name: "Search",
            method: "POST",
            urlString: "https://api.example.com/orders?page=1",
            headers: [],
            body: Data("sort=asc".utf8),
            unchecked: unchecked,
          ),
          name: "Search",
          destination: .existing(collectionID),
          spaceID: Space.defaultID,
          requestID: requestID,
          newCollectionID: UUID(),
          createdAt: 0,
          wasWritten: false,
        )),
        db: db,
      )
    }
  }

  private var writes: CollectionWrites {
    CollectionWrites(spaceID: Space.defaultID, store: .writing(to: database), database: database)
  }

  private func read() async throws -> SavedRequestRecord {
    let collections = try await database.read { db in
      try RequestLibraryReads.collections(inSpace: Space.defaultID, db: db)
    }
    return try #require(collections.first?.requests.first)
  }

  @Test
  func `an agent reads the unchecked rows as their fields show them`() async throws {
    let request = try await read()

    expectNoDifference(request.unchecked, UncheckedRequestRows(
      query: [OrderedHeader(name: "q", value: "a b+c")],
      headers: [OrderedHeader(name: "X-Debug", value: "1")],
      form: [OrderedHeader(name: "full name", value: "a b")],
    ))
    #expect(request.url == "https://api.example.com/orders?page=1")
    expectNoDifference(request.headers, [])
    #expect(request.body == Data("sort=asc".utf8))
  }

  @Test
  func `an agent's save leaves them as they are, whatever it changes`() async throws {
    var request = try await read()
    request.name = "Search orders"
    request.url = "https://api.example.com/orders"
    request.headers = [OrderedHeader(name: "Accept", value: "*/*")]
    request.body = nil
    request.unchecked = .init()
    _ = try await writes.saveRequest(request)

    let stored = try await database.read { [requestID] db in
      try RequestUncheckedStore.rows(forRequest: requestID, db: db)
    }
    expectNoDifference(stored, unchecked)
    let after = try await read()
    #expect(after.name == "Search orders")
    #expect(after.url == "https://api.example.com/orders")
  }

  @Test
  func `an agent's send is filled in without them`() async throws {
    let request = try await read()

    let filled = await SavedRequestVariables.fill(
      request,
      inSpace: Space.defaultID,
      environment: nil,
      database: database,
    )

    #expect(filled.url == request.url)
    expectNoDifference(filled.headers, [])
    #expect(filled.body == request.body)
  }
}
