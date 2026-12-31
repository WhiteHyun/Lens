import Foundation
import LensFoundation
import ProxyEngine
import SQLiteData

extension RepeatableRequest {
  public init(
    savedRequest: SavedRequest,
    captures: [VariableCapture] = [],
    auth: RequestAuth? = nil,
    unchecked: UncheckedRows = .init(),
  ) throws {
    try self.init(
      id: savedRequest.id,
      source: .saved(savedRequest.id),
      name: savedRequest.name,
      method: savedRequest.method,
      urlString: savedRequest.urlString,
      headers: JSONDecoder().decode([OrderedRequestHeader].self, from: savedRequest.headersData),
      body: savedRequest.bodyData,
      captures: captures,
      auth: auth,
      unchecked: unchecked,
    )
  }

  public static func saved(_ savedRequest: SavedRequest, db: Database) throws -> RepeatableRequest {
    try RepeatableRequest(
      savedRequest: savedRequest,
      captures: RequestVariableStore.captures(forRequest: savedRequest.id, db: db),
      auth: RequestAuthStore.auth(forRequest: savedRequest.id, db: db),
      unchecked: RequestUncheckedStore.rows(forRequest: savedRequest.id, db: db),
    )
  }

  public static func saved(_ id: UUID, in spaceID: UUID, db: Database) throws -> RepeatableRequest? {
    guard
      let stored = try SavedRequest.find(id).fetchOne(db),
      let collection = try SavedRequestCollection.find(stored.collectionId).fetchOne(db),
      collection.spaceId == spaceID
    else { return nil }
    return try saved(stored, db: db)
  }
}
