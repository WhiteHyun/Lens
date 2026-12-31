import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SpaceAccessClient
import SQLiteData
import WorkspaceStoreClient

@Reducer
public struct SaveRequestFeature {
  @ObservableState
  public struct State: Equatable {
    public var spaceId: UUID = Space.defaultID
    public var access: SpaceAccess = .personal
    public var collections: [SavedRequestCollection] = []
    public var selectedCollectionID: UUID?
    public var chosenCollectionID: UUID?
    public var lastUsedCollectionID: UUID?
    public var awaitingDisclosure: PendingSave?
    @Presents public var alert: AlertState<Alert>?
    public var lastSaved: Saved?
    var refusedSaves: [UUID: WrittenIDs] = [:]

    public init() {
    }

    public var destinationID: UUID? {
      [chosenCollectionID, selectedCollectionID, lastUsedCollectionID]
        .compactMap(\.self)
        .first { id in collections.contains { $0.id == id } }
    }

    public var destinationName: String {
      destinationID.flatMap(collectionName) ?? String(localized: "Untitled Collection")
    }

    public func collectionName(_ id: UUID) -> String? {
      collections.first { $0.id == id }?.name
    }

    public var menuTitles: [UUID: String] {
      let hierarchy = FolderHierarchy(collections.map { ($0.id, $0.parentCollectionId) })
      var titles = [UUID: String]()
      for collection in collections {
        var depth = 0
        var current = hierarchy.parent(of: collection.id)
        while let id = current {
          depth += 1
          current = hierarchy.parent(of: id)
        }
        titles[collection.id] = String(repeating: "   ", count: depth) + collection.name
      }
      return titles
    }
  }

  public enum Origin: Equatable, Sendable {
    case requestWindow
    case collections
    case traffic
    case trafficSelection
  }

  public struct PendingSave: Equatable, Sendable {
    public var requests: [RepeatableRequest]
    public var origin: Origin
    public var tabDestination: UUID?

    public init(request: RepeatableRequest, origin: Origin) {
      requests = [request]
      self.origin = origin
    }

    public init(selection: [RepeatableRequest]) {
      requests = selection
      origin = .trafficSelection
    }
  }

  public struct Saved: Equatable, Sendable {
    public let sourceRequestID: UUID
    public let requestID: UUID
    public let requestName: String
    public let collectionID: UUID
    public let collectionName: String
    public let origin: Origin

    public init(
      sourceRequestID: UUID,
      requestID: UUID,
      requestName: String,
      collectionID: UUID,
      collectionName: String,
      origin: Origin,
    ) {
      self.sourceRequestID = sourceRequestID
      self.requestID = requestID
      self.requestName = requestName
      self.collectionID = collectionID
      self.collectionName = collectionName
      self.origin = origin
    }
  }

  public struct WrittenIDs: Equatable, Sendable {
    public let requestID: UUID
    public let newCollectionID: UUID
    public let createdAt: Double
  }

  public enum Alert: Equatable, Sendable {
    case sharedSaveConfirmed
  }

  public enum Action: Equatable {
    case alert(PresentationAction<Alert>)
    case task
    case collectionsLoaded([SavedRequestCollection])
    case collectionsFailed(String)
    case activeSpaceChanged(UUID)
    case workspaceAccessChanged(SpaceAccess)
    case selectedCollectionChanged(UUID?)
    case destinationChosen(UUID)
    case newCollectionMenuItemTapped
    case saveRequested(RepeatableRequest, origin: Origin, tabDestination: UUID? = nil)
    case selectionSaveRequested([RepeatableRequest])
    case saveWritten(Saved, WorkspaceMutationCommit, WrittenIDs)
    case selectionWritten(collectionID: UUID, WorkspaceMutationCommit)
    case saveFailed(String, origin: Origin)
    case delegate(Delegate)

    @CasePathable
    public enum Delegate: Equatable {
      case finished(Origin, didSave: Bool)
      case newCollectionRequested
      case collectionCreated(UUID)
    }
  }

  enum CancelID {
    case collections
  }

  @Dependency(\.defaultAppStorage) var defaults
  @Dependency(\.date.now) var now
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.spaceAccess) var spaceAccess
  @Dependency(\.uuid) var uuid
  @Dependency(WorkspaceStoreClient.self) var workspaceStore

  public init() {
  }

  public var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .alert(.presented(.sharedSaveConfirmed)):
        guard let pending = state.awaitingDisclosure else { return .none }
        state.awaitingDisclosure = nil
        if let refusal = refuseSave(pending, &state) {
          return refusal
        }
        return persist(pending, &state)

      case .alert(.dismiss):
        guard let pending = state.awaitingDisclosure else { return .none }
        state.awaitingDisclosure = nil
        return .send(.delegate(.finished(pending.origin, didSave: false)))

      case .alert:
        return .none

      case .task:
        state.lastUsedCollectionID = loadLastUsed(state.spaceId)
        let request = SaveRequestCollectionsRequest(spaceId: state.spaceId)
        return .run { [database] send in
          let collections = Fetch(wrappedValue: [], request, database: database)
          do {
            try await collections.load()
          } catch {
            await send(.collectionsFailed(error.localizedDescription))
            return
          }
          for await value in collections.latestValues {
            await send(.collectionsLoaded(value))
          }
        }
        .cancellable(id: CancelID.collections, cancelInFlight: true)

      case let .collectionsLoaded(collections):
        state.collections = collections
        return .none

      case let .collectionsFailed(message):
        state.alert = .saveFailed(message)
        return .none

      case let .activeSpaceChanged(spaceId):
        guard spaceId != state.spaceId else { return .none }
        state.spaceId = spaceId
        state.collections = []
        state.selectedCollectionID = nil
        state.chosenCollectionID = nil
        state.lastUsedCollectionID = nil
        state.refusedSaves = [:]
        return .merge(.cancel(id: CancelID.collections), dropPendingSave(&state))

      case let .workspaceAccessChanged(access):
        state.access = access
        guard !access.canPersistWorkspaceChanges else { return .none }
        return dropPendingSave(&state)

      case let .selectedCollectionChanged(id):
        guard id != state.selectedCollectionID else { return .none }
        state.selectedCollectionID = id
        if id != nil {
          state.chosenCollectionID = nil
        }
        return .none

      case let .destinationChosen(id):
        state.chosenCollectionID = id
        return .none

      case .newCollectionMenuItemTapped:
        if let refusal = refuseChange(&state) {
          return refusal
        }
        state.chosenCollectionID = nil
        return .send(.delegate(.newCollectionRequested))

      case let .selectionSaveRequested(requests):
        let sendable = requests.filter { $0.url != nil }
        guard !sendable.isEmpty else {
          state.alert = .saveFailed(CollectionsError.invalidRequest.localizedDescription)
          return .send(.delegate(.finished(.trafficSelection, didSave: false)))
        }
        return requestSave(PendingSave(selection: sendable), &state)

      case let .saveRequested(request, origin, destination):
        var pending = PendingSave(request: request, origin: origin)
        pending.tabDestination = destination
        return requestSave(pending, &state)

      case let .selectionWritten(collectionID, commit):
        if let message = commit.message {
          state.alert = .saveFailed(message)
        }
        if case .rejected = commit {
          return .send(.delegate(.finished(.trafficSelection, didSave: false)))
        }
        listCollection(collectionID, named: String(localized: "Untitled Collection"), &state)
        state.lastUsedCollectionID = collectionID
        defaults.set(collectionID.uuidString, forKey: lastUsedKey(state.spaceId))
        return .send(.delegate(.collectionCreated(collectionID)))

      case let .saveWritten(saved, commit, ids):
        if let message = commit.message {
          state.alert = .saveFailed(message)
        }
        if case .rejected = commit {
          state.refusedSaves[saved.sourceRequestID] = ids
          return .send(.delegate(.finished(saved.origin, didSave: false)))
        }
        state.refusedSaves[saved.sourceRequestID] = nil
        listCollection(saved.collectionID, named: saved.collectionName, &state)
        state.lastUsedCollectionID = saved.collectionID
        state.lastSaved = saved
        defaults.set(saved.collectionID.uuidString, forKey: lastUsedKey(state.spaceId))
        return .send(.delegate(.finished(saved.origin, didSave: true)))

      case let .saveFailed(message, origin):
        state.alert = .saveFailed(message)
        return .send(.delegate(.finished(origin, didSave: false)))

      case .delegate:
        return .none
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  private func requestSave(_ pending: PendingSave, _ state: inout State) -> Effect<Action> {
    let origin = pending.origin
    if let refusal = refuseSave(pending, &state) {
      return refusal
    }
    if state.access.isShared {
      guard state.awaitingDisclosure == nil else {
        return .send(.delegate(.finished(origin, didSave: false)))
      }
      state.awaitingDisclosure = pending
      state.alert = .sharedSaveDisclosure
      return .none
    }
    return persist(pending, &state)
  }

  private func refuseSave(_ pending: PendingSave, _ state: inout State) -> Effect<Action>? {
    let finished = Effect<Action>.send(.delegate(.finished(pending.origin, didSave: false)))
    let fromEditor = pending.origin == .collections || pending.origin == .requestWindow
    guard
      pending.requests.allSatisfy({
        $0.url != nil || (fromEditor && !RequestVariables.names(in: $0.urlString).isEmpty)
      })
    else {
      state.alert = .saveFailed(CollectionsError.invalidRequest.localizedDescription)
      return finished
    }
    if let refusal = refuseChange(&state) {
      return .merge(refusal, finished)
    }
    return nil
  }

  private func refuseChange(_ state: inout State) -> Effect<Action>? {
    guard !state.access.canPersistWorkspaceChanges else { return nil }
    state.alert = .saveFailed(WorkspaceMutationError(access: state.access).localizedDescription)
    let spaceId = state.spaceId
    return .run { [spaceAccess] _ in await spaceAccess.requestRefresh(spaceId) }
  }

  private func persist(_ pending: PendingSave, _ state: inout State) -> Effect<Action> {
    if pending.origin == .trafficSelection {
      return persistSelection(pending.requests, &state)
    }
    guard let request = pending.requests.first else { return .none }
    let name = savedName(of: request)
    let destinationID = pending.origin == .collections ? pending.tabDestination : state.destinationID
    if let destinationID, !state.collections.contains(where: { $0.id == destinationID }) {
      state.alert = .saveFailed(CollectionsError.collectionUnavailable.localizedDescription)
      return .send(.delegate(.finished(pending.origin, didSave: false)))
    }
    let untitled = String(localized: "Untitled Collection")
    let retry = state.refusedSaves[request.id]
    let ids = retry ?? WrittenIDs(
      requestID: uuid(),
      newCollectionID: uuid(),
      createdAt: now.timeIntervalSinceReferenceDate,
    )
    let save = SaveRequestWrite(
      request: request,
      name: name,
      destination: destinationID.map { .existing($0) } ?? .new(name: untitled),
      spaceID: state.spaceId,
      requestID: ids.requestID,
      newCollectionID: ids.newCollectionID,
      createdAt: ids.createdAt,
      wasWritten: retry != nil,
    )
    let collectionName = destinationID.flatMap(state.collectionName) ?? untitled
    let origin = pending.origin
    return .run { [workspaceStore, spaceAccess] send in
      do {
        guard case let .savedInCollection(collectionID) = try await workspaceStore.write(.saveRequest(save)) else {
          throw CollectionsError.collectionUnavailable
        }
        let commit = await spaceAccess.commit(in: save.spaceID)
        let saved = Saved(
          sourceRequestID: request.id,
          requestID: save.requestID,
          requestName: name,
          collectionID: collectionID,
          collectionName: collectionName,
          origin: origin,
        )
        await send(.saveWritten(saved, commit, ids))
      } catch {
        await send(.saveFailed(spaceAccess.failureMessage(for: error, in: save.spaceID), origin: origin))
      }
    }
  }

  private func persistSelection(_ requests: [RepeatableRequest], _ state: inout State) -> Effect<Action> {
    let spaceId = state.spaceId
    let collectionID = uuid()
    let createdAt = now.timeIntervalSinceReferenceDate
    let untitled = String(localized: "Untitled Collection")
    let saves = requests.enumerated().map { index, request in
      SaveRequestWrite(
        request: request,
        name: savedName(of: request),
        destination: index == 0 ? .new(name: untitled) : .existing(collectionID),
        spaceID: spaceId,
        requestID: uuid(),
        newCollectionID: collectionID,
        createdAt: createdAt,
        wasWritten: false,
      )
    }
    return .run { [workspaceStore, spaceAccess] send in
      var madeCollection = false
      do {
        for save in saves {
          _ = try await workspaceStore.write(.saveRequest(save))
          madeCollection = true
        }
        await send(.selectionWritten(collectionID: collectionID, spaceAccess.commit(in: spaceId)))
      } catch {
        if madeCollection {
          _ = try? await workspaceStore.write(.deleteCollection(id: collectionID, spaceID: spaceId))
        }
        await send(.saveFailed(spaceAccess.failureMessage(for: error, in: spaceId), origin: .trafficSelection))
      }
    }
  }

  private func savedName(of request: RepeatableRequest) -> String {
    let trimmed = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? RepeatableRequest.defaultName(method: request.method, urlString: request.urlString) : trimmed
  }

  private func listCollection(_ id: UUID, named name: String, _ state: inout State) {
    guard !state.collections.contains(where: { $0.id == id }) else { return }
    state.collections.append(SavedRequestCollection(
      id: id,
      spaceId: state.spaceId,
      name: name,
      sortOrder: .max,
      createdAtTimeInterval: 0,
    ))
  }

  private func dropPendingSave(_ state: inout State) -> Effect<Action> {
    guard let pending = state.awaitingDisclosure else { return .none }
    state.awaitingDisclosure = nil
    state.alert = nil
    return .send(.delegate(.finished(pending.origin, didSave: false)))
  }

  private func lastUsedKey(_ spaceId: UUID) -> String {
    "saveRequest.lastCollection.\(spaceId.uuidString)"
  }

  private func loadLastUsed(_ spaceId: UUID) -> UUID? {
    defaults.string(forKey: lastUsedKey(spaceId)).flatMap(UUID.init(uuidString:))
  }
}

extension AlertState where Action == SaveRequestFeature.Alert {
  static var sharedSaveDisclosure: Self {
    AlertState {
      TextState("Save & Share Request?")
    } actions: {
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
      ButtonState(action: .sharedSaveConfirmed) {
        TextState("Save & Share")
      }
    } message: {
      TextState(
        "People with access to this Space can read and copy the URL, headers—including Authorization and Cookie—and request body."
      )
    }
  }

  static func saveFailed(_ message: String) -> Self {
    AlertState {
      TextState("Save Failed")
    } message: {
      TextState(message)
    }
  }
}

public struct SaveRequestCollectionsRequest: FetchKeyRequest {
  public let spaceId: UUID

  public init(spaceId: UUID) {
    self.spaceId = spaceId
  }

  public func fetch(_ db: Database) throws -> [SavedRequestCollection] {
    let collections = try SavedRequestCollection.where { $0.spaceId.eq(spaceId) }.fetchAll(db)
    let byID = Dictionary(collections.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let tree = try CollectionStore.tree(forSpace: spaceId, db: db)
    func ordered(_ parent: UUID?) -> [SavedRequestCollection] {
      tree.items(in: parent).flatMap { item -> [SavedRequestCollection] in
        guard case let .collection(id) = item, let collection = byID[id] else { return [] }
        return [collection] + ordered(id)
      }
    }
    return ordered(nil)
  }
}
