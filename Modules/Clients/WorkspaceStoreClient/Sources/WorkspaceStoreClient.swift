import Dependencies
import DependenciesMacros
import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData

public enum WorkspaceWrite: Sendable, Codable {
  case importRequests(RequestLibraryImport, spaceID: UUID)
  case createCollection(id: UUID, name: String, parentID: UUID?, spaceID: UUID, createdAt: Double)
  case renameCollection(id: UUID, name: String, spaceID: UUID)
  case moveCollectionItem(CollectionTree.Item, toCollection: UUID?, index: Int?, spaceID: UUID)
  case deleteCollection(id: UUID, spaceID: UUID)
  case removeRequests(CollectionTree.Item, spaceID: UUID)
  case restoreRequests(RemovedRequests)
  case setCollectionHeaders(id: UUID, headers: [OrderedRequestHeader], spaceID: UUID)
  case setCollectionRefresh(id: UUID, requestID: UUID?, spaceID: UUID)
  case setCollectionLogin(id: UUID, requestID: UUID?, spaceID: UUID)
  case setCollectionAuth(id: UUID, auth: RequestAuth?, spaceID: UUID)

  case saveRequest(SaveRequestWrite)
  case saveDroppedRequests([RepeatableRequest], collectionID: UUID, spaceID: UUID)
  case undoDroppedRequests([RepeatableRequest], collectionID: UUID, spaceID: UUID)
  case renameSavedRequest(id: UUID, name: String, spaceID: UUID)
  case updateSavedRequest(id: UUID, request: RepeatableRequest, spaceID: UUID)
  case putSavedRequest(SavedRequestPut)
  case deleteSavedRequest(id: UUID, spaceID: UUID)

  case setRequestVariable(RequestVariableWrite)
  case deleteRequestVariable(id: UUID)
  case storeCapturedVariables(CapturedVariablesWrite)

  case saveTrafficVariable(TrafficVariableSave)
  case updateVariableFromTraffic(TrafficVariableUpdateWrite)
  case setTrafficSourceOn(id: UUID, isOn: Bool)
  case removeTrafficSource(name: String, spaceID: UUID, environmentID: UUID?)

  case saveEnvironment(id: UUID, name: String, spaceID: UUID)
  case deleteEnvironment(id: UUID, spaceID: UUID)
  case selectEnvironment(id: UUID?, spaceID: UUID)
  case setEnvironmentAsks(Bool, id: UUID, spaceID: UUID)

  case setCaptureRunPinned(id: UUID, isPinned: Bool)
  case setCaptureRunArchived(id: UUID, archivedAt: Date?)
  case renameCaptureRun(id: UUID, name: String)
  case deleteCaptureRun(id: UUID)
  case removeCaptureRun(id: UUID)
  case restoreCaptureRun(id: UUID)
}

public enum WorkspaceWriteResult: Sendable, Equatable, Codable {
  case done
  case collectionRemoved(CollectionStore.Removed)
  case requestsRemoved(RemovedRequests)
  case captureRun(found: Bool)
  case savedInCollection(UUID)
  case requestDeleted(SavedRequest)
  case environmentSaved(RequestEnvironmentRecord)
  case environmentDeleted(RequestEnvironmentRecord)
}

public enum WorkspaceWriteError: LocalizedError, Equatable, Codable, Sendable {
  case unknownCollection(UUID)
  case unknownRequest(UUID)
  case droppedRequestsChanged

  public var errorDescription: String? {
    switch self {
    case .droppedRequestsChanged:
      String(localized: "The saved requests have changed.")
    case .unknownCollection, .unknownRequest:
      CollectionsError.collectionUnavailable.errorDescription
    }
  }
}

public struct RequestLibraryImport: Sendable, Codable, Equatable {
  public struct Folder: Sendable, Codable, Equatable {
    public let id: UUID
    public let name: String
    public let parent: UUID?
    public var requests: [RepeatableRequest]
    public let reuseExisting: Bool?
    public init(
      id: UUID,
      name: String,
      parent: UUID?,
      requests: [RepeatableRequest] = [],
      reuseExisting: Bool = false,
    ) {
      self.reuseExisting = reuseExisting ? true : nil
      self.id = id
      self.name = name
      self.parent = parent
      self.requests = requests
    }
  }

  public var folders: [Folder] = []
  public var environmentName: String?
  public var values: [String: String] = [:]
  public init() {
  }
}

public struct SaveRequestWrite: Sendable, Equatable, Codable {
  public enum Destination: Sendable, Equatable, Codable {
    case existing(UUID)
    case new(name: String)
  }

  public let request: RepeatableRequest
  public let name: String
  public let destination: Destination
  public let spaceID: UUID
  public let requestID: UUID
  public let newCollectionID: UUID
  public let createdAt: Double
  public let wasWritten: Bool

  public init(
    request: RepeatableRequest,
    name: String,
    destination: Destination,
    spaceID: UUID,
    requestID: UUID,
    newCollectionID: UUID,
    createdAt: Double,
    wasWritten: Bool,
  ) {
    self.request = request
    self.name = name
    self.destination = destination
    self.spaceID = spaceID
    self.requestID = requestID
    self.newCollectionID = newCollectionID
    self.createdAt = createdAt
    self.wasWritten = wasWritten
  }
}

public struct RequestVariableWrite: Sendable, Equatable, Codable {
  public let id: UUID
  public let spaceID: UUID
  public let name: String
  public let value: String
  public let isSecret: Bool
  public let updatedAt: Double
  public let environmentID: UUID?

  public init(
    id: UUID,
    spaceID: UUID,
    name: String,
    value: String,
    isSecret: Bool,
    updatedAt: Double,
    environmentID: UUID? = nil,
  ) {
    self.id = id
    self.spaceID = spaceID
    self.name = name
    self.value = value
    self.isSecret = isSecret
    self.updatedAt = updatedAt
    self.environmentID = environmentID
  }
}

public struct TrafficVariableSave: Sendable, Equatable, Codable {
  public let spaceID: UUID
  public let name: String
  public let value: String
  public let host: String
  public let source: TrafficVariableSource?
  public let referenceTime: Double
  public let newID: UUID
  public let environmentID: UUID?

  public init(
    spaceID: UUID,
    name: String,
    value: String,
    host: String,
    source: TrafficVariableSource? = nil,
    referenceTime: Double,
    newID: UUID,
    environmentID: UUID? = nil,
  ) {
    self.spaceID = spaceID
    self.name = name
    self.value = value
    self.host = host
    self.source = source
    self.referenceTime = referenceTime
    self.newID = newID
    self.environmentID = environmentID
  }
}

public struct TrafficVariableUpdateWrite: Sendable, Equatable, Codable {
  public let sourceID: UUID
  public let value: String
  public let completedAt: Double
  public let newID: UUID

  public init(sourceID: UUID, value: String, completedAt: Double, newID: UUID) {
    self.sourceID = sourceID
    self.value = value
    self.completedAt = completedAt
    self.newID = newID
  }
}

public struct CapturedVariablesWrite: Sendable, Equatable, Codable {
  public let values: [String: String]
  public let requestName: String
  public let spaceID: UUID
  public let environmentID: UUID?
  public let capturedAt: Double
  public let newIDs: [String: UUID]

  public init(
    values: [String: String],
    requestName: String,
    spaceID: UUID,
    environmentID: UUID?,
    capturedAt: Double,
    newIDs: [String: UUID],
  ) {
    self.values = values
    self.requestName = requestName
    self.spaceID = spaceID
    self.environmentID = environmentID
    self.capturedAt = capturedAt
    self.newIDs = newIDs
  }
}

public struct SavedRequestPut: Sendable, Equatable, Codable {
  public let id: UUID
  public let collectionID: UUID
  public let name: String
  public let method: String
  public let url: String
  public let headersData: Data
  public let body: Data?
  public let spaceID: UUID
  public let auth: RequestAuth?
  public let captures: [VariableCapture]?

  public init(
    id: UUID,
    collectionID: UUID,
    name: String,
    method: String,
    url: String,
    headersData: Data,
    body: Data?,
    spaceID: UUID,
    auth: RequestAuth? = nil,
    captures: [VariableCapture]? = nil,
  ) {
    self.id = id
    self.collectionID = collectionID
    self.name = name
    self.method = method
    self.url = url
    self.headersData = headersData
    self.body = body
    self.spaceID = spaceID
    self.auth = auth
    self.captures = captures
  }
}

@DependencyClient
public struct WorkspaceStoreClient: Sendable {
  public var write: @Sendable (_ change: WorkspaceWrite) async throws -> WorkspaceWriteResult
}

extension WorkspaceStoreClient: DependencyKey {
  public static var liveValue: Self {
    Self { change in
      @Dependency(\.defaultDatabase) var database
      return try await writing(to: database).write(change)
    }
  }

  public static func writing(to database: any DatabaseWriter) -> Self {
    Self { change in
      try await database.write { db in try WorkspaceWrites.apply(change, db: db) }
    }
  }

  public static var testValue: Self {
    liveValue
  }
}

public enum WorkspaceWrites {
  private static func validateDestinations(_ plan: RequestLibraryImport, in space: UUID, db: Database) throws {
    guard plan.folders.contains(where: { $0.reuseExisting == true }) else { return }
    let headers = try CollectionHeaderStore.headers(inSpace: space, db: db)
    let auths = try RequestAuthStore.collectionAuths(inSpace: space, db: db)
    let refresh = try CollectionRefreshStore.settings(inSpace: space, db: db)
    var checked = Set<UUID>()
    for folder in plan.folders where folder.reuseExisting == true {
      guard
        let saved = try collection(folder.id, inSpace: space, db: db),
        saved.name == folder.name, saved.parentCollectionId == folder.parent,
        folder.parent.map({ checked.contains($0) }) ?? true,
        headers[folder.id]?.isEmpty != false, auths[folder.id] == nil, refresh[folder.id] == nil
      else { throw WorkspaceWriteError.unknownCollection(folder.id) }
      checked.insert(folder.id)
    }
  }

  public static func apply(_ change: WorkspaceWrite, db: Database) throws -> WorkspaceWriteResult {
    switch change {
    case let .importRequests(plan, spaceID):
      let now = Date().timeIntervalSinceReferenceDate
      try validateDestinations(plan, in: spaceID, db: db)
      for folder in plan.folders {
        if folder.reuseExisting != true {
          _ = try apply(.createCollection(
            id: folder.id,
            name: folder.name,
            parentID: folder.parent,
            spaceID: spaceID,
            createdAt: now,
          ), db: db)
        }
        for request in folder.requests {
          _ = try saveRequest(SaveRequestWrite(
            request: request,
            name: request.name,
            destination: .existing(folder.id),
            spaceID: spaceID,
            requestID: request.id,
            newCollectionID: folder.id,
            createdAt: now,
            wasWritten: false,
          ), db: db)
        }
      }
      if let name = plan.environmentName {
        let environment = UUID()
        _ = try apply(.saveEnvironment(id: environment, name: name, spaceID: spaceID), db: db)
        for (key, value) in plan.values {
          _ = try apply(.setRequestVariable(RequestVariableWrite(
            id: UUID(),
            spaceID: spaceID,
            name: key,
            value: value,
            isSecret: true,
            updatedAt: now,
            environmentID: environment,
          )), db: db)
        }
      }
      return .done

    case let .createCollection(id, name, parentID, spaceID, createdAt):
      if let parentID, try collection(parentID, inSpace: spaceID, db: db) == nil {
        throw WorkspaceWriteError.unknownCollection(parentID)
      }
      try CollectionStore.createCollection(
        id: id,
        name: name,
        parentID: parentID,
        inSpace: spaceID,
        createdAt: createdAt,
        db: db,
      )
      return .done

    case let .renameCollection(id, name, spaceID):
      guard try collection(id, inSpace: spaceID, db: db) != nil else {
        throw WorkspaceWriteError.unknownCollection(id)
      }
      try SavedRequestCollection.find(id).update { $0.name = name }.execute(db)
      return .done

    case let .moveCollectionItem(item, collectionID, index, spaceID):
      let tree = try CollectionStore.tree(forSpace: spaceID, db: db)
      let end = tree.items(in: collectionID).filter { $0 != item }.count
      try CollectionStore.move(item, toCollection: collectionID, at: index ?? end, inSpace: spaceID, db: db)
      return .done

    case let .deleteCollection(id, spaceID):
      return try .collectionRemoved(CollectionStore.deleteCollection(id: id, inSpace: spaceID, db: db))

    case let .removeRequests(item, spaceID):
      return try .requestsRemoved(CollectionStore.remove(item, inSpace: spaceID, db: db))

    case let .restoreRequests(removed):
      try CollectionStore.restore(removed, db: db)
      return .done

    case let .setCollectionHeaders(id, headers, spaceID):
      guard try collection(id, inSpace: spaceID, db: db) != nil else {
        throw WorkspaceWriteError.unknownCollection(id)
      }
      try CollectionHeaderStore.setHeaders(headers, forCollection: id, db: db)
      return .done

    case let .setCollectionAuth(id, auth, spaceID):
      guard try collection(id, inSpace: spaceID, db: db) != nil else {
        throw WorkspaceWriteError.unknownCollection(id)
      }
      try RequestAuthStore.setAuth(auth, forCollection: id, db: db)
      return .done

    case let .setCollectionRefresh(id, requestID, spaceID):
      guard try collection(id, inSpace: spaceID, db: db) != nil else {
        throw WorkspaceWriteError.unknownCollection(id)
      }
      try requireRequest(requestID, inSpace: spaceID, db: db)
      try CollectionRefreshStore.setRequest(requestID, forCollection: id, db: db)
      return .done

    case let .setCollectionLogin(id, requestID, spaceID):
      guard try collection(id, inSpace: spaceID, db: db) != nil else {
        throw WorkspaceWriteError.unknownCollection(id)
      }
      try requireRequest(requestID, inSpace: spaceID, db: db)
      try CollectionRefreshStore.setLogin(requestID, forCollection: id, db: db)
      return .done

    case let .saveDroppedRequests(requests, folder, space):
      let now = Date().timeIntervalSinceReferenceDate
      for request in requests {
        _ = try saveRequest(SaveRequestWrite(
          request: request,
          name: request.name,
          destination: .existing(folder),
          spaceID: space,
          requestID: request.id,
          newCollectionID: folder,
          createdAt: now,
          wasWritten: false,
        ), db: db)
      }
      return .done

    case let .undoDroppedRequests(requests, folder, space):
      let refresh = try CollectionRefreshStore.settings(inSpace: space, db: db)
      for request in requests {
        guard
          let row = try SavedRequest.find(request.id).fetchOne(db),
          row.collectionId == folder, row.name == request.name, row.method == request.method,
          row.urlString == request.urlString, row.bodyData == request.body,
          try JSONDecoder().decode([OrderedRequestHeader].self, from: row.headersData) == request.headers,
          try RequestAuthStore.auth(forRequest: request.id, db: db) == request.auth,
          try RequestUncheckedStore.rows(forRequest: request.id, db: db) == request.unchecked,
          try RequestVariableStore.captures(forRequest: request.id, db: db) == request.captures,
          refresh[folder]?.names(request.id) != true
        else { throw WorkspaceWriteError.droppedRequestsChanged }
        _ = try apply(.deleteSavedRequest(id: request.id, spaceID: space), db: db)
      }
      return .done

    case let .saveRequest(save):
      return try .savedInCollection(saveRequest(save, db: db))

    case let .renameSavedRequest(id, name, spaceID):
      guard
        let collectionID = try SavedRequest.find(id).select({ $0.collectionId }).fetchOne(db),
        try collection(collectionID, inSpace: spaceID, db: db) != nil
      else { throw WorkspaceWriteError.unknownRequest(id) }
      try SavedRequest.find(id).update { $0.name = name }.execute(db)
      return .done

    case let .updateSavedRequest(id, request, spaceID):
      let headersData = try JSONEncoder().encode(request.headers)
      guard
        var savedRequest = try SavedRequest.find(id).fetchOne(db),
        try collection(savedRequest.collectionId, inSpace: spaceID, db: db) != nil
      else { throw WorkspaceWriteError.unknownRequest(id) }
      savedRequest.name = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
      savedRequest.method = request.method
      savedRequest.urlString = request.urlString
      savedRequest.headersData = headersData
      savedRequest.bodyData = request.body
      try SavedRequest.upsert { savedRequest }.execute(db)
      try RequestVariableStore.setCaptures(request.captures, forRequest: id, db: db)
      try RequestAuthStore.setAuth(request.auth, forRequest: id, db: db)
      try RequestUncheckedStore.setRows(request.unchecked, forRequest: id, db: db)
      return .done

    case let .putSavedRequest(put):
      try putSavedRequest(put, db: db)
      return .done

    case let .deleteSavedRequest(id, spaceID):
      guard
        let row = try SavedRequest.find(id).fetchOne(db),
        try collection(row.collectionId, inSpace: spaceID, db: db) != nil
      else { throw WorkspaceWriteError.unknownRequest(id) }
      try CollectionRefreshStore.forget(requests: [id], db: db)
      try SavedRequest.find(id).delete().execute(db)
      return .requestDeleted(row)

    case let .setRequestVariable(variable):
      try RequestVariableStore.set(
        id: variable.id,
        name: variable.name,
        value: variable.value,
        isSecret: variable.isSecret,
        inSpace: variable.spaceID,
        environment: variable.environmentID,
        at: variable.updatedAt,
        db: db,
      )
      return .done

    case let .deleteRequestVariable(id):
      try RequestVariableStore.delete(id: id, db: db)
      return .done

    case let .storeCapturedVariables(captured):
      try RequestVariableStore.storeCaptured(
        captured.values,
        from: captured.requestName,
        inSpace: captured.spaceID,
        environment: captured.environmentID,
        at: captured.capturedAt,
        newID: { name in captured.newIDs[name] ?? UUID() },
        db: db,
      )
      return .done

    case let .saveTrafficVariable(save):
      try TrafficVariableSourceStore.save(
        name: save.name,
        value: save.value,
        fromHost: save.host,
        source: save.source,
        inSpace: save.spaceID,
        environment: save.environmentID,
        at: save.referenceTime,
        newID: save.newID,
        db: db,
      )
      return .done

    case let .updateVariableFromTraffic(update):
      try TrafficVariableSourceStore.update(
        source: update.sourceID,
        value: update.value,
        completedAt: update.completedAt,
        newID: update.newID,
        db: db,
      )
      return .done

    case let .setTrafficSourceOn(id, isOn):
      try TrafficVariableSourceStore.setOn(isOn, source: id, db: db)
      return .done

    case let .removeTrafficSource(name, spaceID, environmentID):
      try TrafficVariableSourceStore.remove(name: name, inSpace: spaceID, environment: environmentID, db: db)
      return .done

    case let .saveEnvironment(id, name, spaceID):
      return try .environmentSaved(RequestEnvironmentStore.save(id: id, name: name, inSpace: spaceID, db: db))

    case let .deleteEnvironment(id, spaceID):
      return try .environmentDeleted(RequestEnvironmentStore.delete(id: id, inSpace: spaceID, db: db))

    case let .selectEnvironment(id, spaceID):
      try RequestEnvironmentStore.select(id, inSpace: spaceID, db: db)
      return .done

    case let .setEnvironmentAsks(asks, id, spaceID):
      try RequestEnvironmentStore.setAsks(asks, id: id, inSpace: spaceID, db: db)
      return .done

    case let .setCaptureRunPinned(id, isPinned):
      try CaptureRunStore.setPinned(id: id, isPinned: isPinned, db: db)
      return .done

    case let .setCaptureRunArchived(id, archivedAt):
      return try .captureRun(found: CaptureRunStore.setArchived(id: id, archivedAt: archivedAt, db: db))

    case let .renameCaptureRun(id, name):
      try CaptureRunStore.rename(id: id, name: name, db: db)
      return .done

    case let .deleteCaptureRun(id):
      try CaptureRunStore.deleteRun(id: id, db: db)
      return .done

    case let .removeCaptureRun(id):
      return try .captureRun(found: DeletedCaptureRuns.remove(id, db: db))

    case let .restoreCaptureRun(id):
      return try .captureRun(found: DeletedCaptureRuns.restore(id, db: db))
    }
  }

  public static func collection(_ id: UUID, inSpace spaceID: UUID, db: Database) throws -> SavedRequestCollection? {
    try SavedRequestCollection.find(id).fetchOne(db).flatMap { $0.spaceId == spaceID ? $0 : nil }
  }

  private static func requireRequest(_ id: UUID?, inSpace spaceID: UUID, db: Database) throws {
    guard let id else { return }
    guard
      let row = try SavedRequest.find(id).fetchOne(db),
      try collection(row.collectionId, inSpace: spaceID, db: db) != nil
    else { throw WorkspaceWriteError.unknownRequest(id) }
  }

  private static func saveRequest(_ save: SaveRequestWrite, db: Database) throws -> UUID {
    let headersData = try JSONEncoder().encode(save.request.headers)
    let collectionID: UUID
    switch save.destination {
    case let .existing(id):
      guard try collection(id, inSpace: save.spaceID, db: db) != nil else {
        throw WorkspaceWriteError.unknownCollection(id)
      }
      collectionID = id

    case let .new(name):
      collectionID = save.newCollectionID
      let existing = try save.wasWritten ? SavedRequestCollection.find(collectionID).fetchOne(db) : nil
      let collection = try SavedRequestCollection(
        id: collectionID,
        spaceId: save.spaceID,
        parentCollectionId: existing?.parentCollectionId,
        name: name,
        sortOrder: existing?.sortOrder ?? CollectionStore.nextCollectionSortOrder(spaceId: save.spaceID, db: db),
        createdAtTimeInterval: existing?.createdAtTimeInterval ?? save.createdAt,
      )
      if save.wasWritten {
        try SavedRequestCollection.upsert { collection }.execute(db)
      } else {
        try SavedRequestCollection.insert { collection }.execute(db)
      }
    }

    let savedRequest = try SavedRequest(
      id: save.requestID,
      collectionId: collectionID,
      name: save.name,
      method: save.request.method,
      urlString: save.request.urlString,
      headersData: headersData,
      bodyData: save.request.body,
      sortOrder: CollectionStore.nextRequestSortOrder(collectionId: collectionID, db: db),
      createdAtTimeInterval: save.createdAt,
    )
    if save.wasWritten {
      try SavedRequest.upsert { savedRequest }.execute(db)
    } else {
      try SavedRequest.insert { savedRequest }.execute(db)
    }
    try RequestVariableStore.setCaptures(save.request.captures, forRequest: save.requestID, db: db)
    try RequestAuthStore.setAuth(save.request.auth, forRequest: save.requestID, db: db)
    try RequestUncheckedStore.setRows(save.request.unchecked, forRequest: save.requestID, db: db)
    if save.wasWritten, collectionID != save.newCollectionID {
      let tree = try CollectionStore.tree(forSpace: save.spaceID, db: db)
      if tree.collection(save.newCollectionID) != nil, tree.items(in: save.newCollectionID).isEmpty {
        try CollectionStore.deleteCollection(id: save.newCollectionID, inSpace: save.spaceID, db: db)
      }
    }
    return collectionID
  }

  private static func putSavedRequest(_ put: SavedRequestPut, db: Database) throws {
    guard try collection(put.collectionID, inSpace: put.spaceID, db: db) != nil else {
      throw WorkspaceWriteError.unknownCollection(put.collectionID)
    }
    let existing = try SavedRequest.find(put.id).fetchOne(db)
    if let existing, try collection(existing.collectionId, inSpace: put.spaceID, db: db) == nil {
      throw WorkspaceWriteError.unknownRequest(put.id)
    }
    let sortOrder = try existing.flatMap { $0.collectionId == put.collectionID ? $0.sortOrder : nil }
      ?? CollectionStore.nextRequestSortOrder(collectionId: put.collectionID, db: db)
    let row = SavedRequest(
      id: put.id,
      collectionId: put.collectionID,
      name: put.name,
      method: put.method,
      urlString: put.url,
      headersData: put.headersData,
      bodyData: put.body,
      sortOrder: sortOrder,
      createdAtTimeInterval: existing?.createdAtTimeInterval ?? Date.now.timeIntervalSinceReferenceDate,
    )
    try SavedRequest.upsert { row }.execute(db)
    try RequestAuthStore.setAuth(put.auth, forRequest: put.id, db: db)
    if let captures = put.captures {
      try RequestVariableStore.setCaptures(captures, forRequest: put.id, db: db)
    }
  }
}
