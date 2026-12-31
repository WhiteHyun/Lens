import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import Testing

struct LensDatabaseTests {
  @Test
  func `a new database starts with the Default Space`() throws {
    let database = try LensDatabase.makeTemporary()
    let spaces = try database.read { db in try SpaceRecord.all.fetchAll(db) }
    #expect(spaces.map(\.id) == [Space.defaultID])
    #expect(spaces.first?.name == "Default")
  }

  @Test
  func `a saved request round-trips through its collection`() throws {
    let database = try LensDatabase.makeTemporary()
    let collection = SavedRequestCollection(
      id: UUID(),
      spaceId: Space.defaultID,
      name: "Checkout",
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    let request = SavedRequest(
      id: UUID(),
      collectionId: collection.id,
      name: "Create order",
      method: "POST",
      urlString: "https://example.com/orders",
      headersData: Data(),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    try database.write { db in
      try SavedRequestCollection.insert { collection }.execute(db)
      try SavedRequest.insert { request }.execute(db)
    }
    let saved = try database.read { db in
      try SavedRequest.where { $0.collectionId.eq(collection.id) }.fetchAll(db)
    }
    #expect(saved == [request])
  }

  @Test
  func `a saved request opens with its duplicate headers in order and its binary body`() throws {
    let headers = [
      OrderedRequestHeader(name: "Cookie", value: "first=1"),
      OrderedRequestHeader(name: "Cookie", value: "second=2"),
      OrderedRequestHeader(name: "Authorization", value: "Bearer token"),
    ]
    let body = Data([0x00, 0xFF, 0x10, 0x80])
    let savedRequest = try SavedRequest(
      id: UUID(),
      collectionId: UUID(),
      name: "Binary upload",
      method: "POST",
      urlString: "https://api.example.com/upload",
      headersData: JSONEncoder().encode(headers),
      bodyData: body,
      sortOrder: 0,
      createdAtTimeInterval: 115,
    )

    let request = try RepeatableRequest(savedRequest: savedRequest)

    #expect(request.headers == headers)
    #expect(request.body == body)
    #expect(request.source == .saved(savedRequest.id))
  }

  @Test
  func `the sync metadata table is absent before sync runs`() throws {
    let database = try LensDatabase.makeTemporary()
    #expect(try database.read { db in try LensDatabase.syncMetadataTableExists(in: db) } == false)
  }

  @Test
  func `a Map Local rule keeps its match limit, and has none unless given one`() throws {
    let database = try LensDatabase.makeTemporary()
    let always = MapLocalRule(name: "Always", matchPattern: "*/a", responseSource: .inlineBody, responseBody: "{}")
    let once = MapLocalRule(
      name: "Once",
      matchPattern: "*/b",
      responseSource: .inlineBody,
      responseBody: "{}",
      matchLimit: 1,
    )
    try database.write { db in
      for (offset, rule) in [always, once].enumerated() {
        try MapLocalRuleRecord.insert { MapLocalRuleRecord(from: rule, sortOrder: offset) }.execute(db)
      }
    }

    let saved = try database.read { db in try MapLocalRuleRecord.order(by: \.sortOrder).fetchAll(db) }
    #expect(saved.map(\.matchLimit) == [nil, 1])
    #expect(saved.map { $0.toMapLocalRule() } == [always, once])
  }

  @Test
  func `a match limit out of range from elsewhere is brought into range`() {
    var record = MapLocalRuleRecord(from: MapLocalRule(name: "Rule"), sortOrder: 0)

    record.matchLimit = 0
    #expect(record.toMapLocalRule().matchLimit == 1)
    record.matchLimit = 5000
    #expect(record.toMapLocalRule().matchLimit == 999)
    record.matchLimit = nil
    #expect(record.toMapLocalRule().matchLimit == nil)

    let written = MapLocalRuleRecord(from: MapLocalRule(name: "Rule", matchLimit: 0), sortOrder: 0)
    #expect(written.matchLimit == 1)
  }

  @Test
  func `a Map Local record saved before match limits still reads`() throws {
    let record = MapLocalRuleRecord(from: MapLocalRule(name: "Rule", matchLimit: 2), sortOrder: 0)
    let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
    #expect(json["matchLimit"] as? Int == 2)

    let before = try JSONSerialization.data(withJSONObject: json.filter { $0.key != "matchLimit" })
    #expect(try JSONDecoder().decode(MapLocalRuleRecord.self, from: before).matchLimit == nil)
  }
}
