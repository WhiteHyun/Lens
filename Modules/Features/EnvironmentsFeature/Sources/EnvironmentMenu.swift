import ComposableArchitecture
import Foundation
import LensDatabase
import SpaceAccessClient
import SQLiteData
import WorkspaceStoreClient

@Reducer
public struct EnvironmentMenu {
  @ObservableState
  public struct State: Equatable {
    public internal(set) var spaceId: UUID?
    public internal(set) var canEdit = true
    public internal(set) var environments: [Listed] = []
    public var selectedID: UUID?
    public var draft: NameDraft?
    public internal(set) var isManaging = false
    public internal(set) var deletingID: UUID?
    public internal(set) var failure: String?
    public internal(set) var isSaving = false

    public init(spaceId: UUID? = nil) {
      self.spaceId = spaceId
    }

    public mutating func showSpace(_ spaceId: UUID?) {
      guard spaceId != self.spaceId else { return }
      let canEdit = canEdit
      self = State(spaceId: spaceId)
      self.canEdit = canEdit
    }

    public mutating func allowEditing(_ canEdit: Bool) {
      self.canEdit = canEdit
      if !canEdit {
        closeDialog()
      }
    }

    public var selected: Listed? {
      environments.first { $0.id == selectedID }
    }

    public var asksBeforeSending: Bool {
      get { selected?.asks ?? false }
      set {
        guard let index = environments.firstIndex(where: { $0.id == selectedID }) else { return }
        environments[index].asks = newValue
      }
    }

    public var deleting: Listed? {
      environments.first { $0.id == deletingID }
    }

    public var isDialogPresented: Bool {
      get { isManaging || draft != nil }
      set {
        if !newValue {
          closeDialog()
        }
      }
    }

    public var nameProblem: NameProblem? {
      guard let draft else { return nil }
      let name = RequestEnvironmentStore.normalized(draft.name)
      if name.isEmpty {
        return .empty
      }
      if name.count > RequestEnvironmentStore.maxNameLength {
        return .tooLong
      }
      let isInUse = environments.contains { $0.id != draft.id && RequestEnvironmentStore.isSameName($0.name, name) }
      return isInUse ? .inUse : nil
    }

    mutating func closeDialog() {
      draft = nil
      isManaging = false
      deletingID = nil
      failure = nil
    }
  }

  public struct Listed: Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var valueCount: Int
    public var asks: Bool

    public init(id: UUID, name: String, valueCount: Int, asks: Bool = false) {
      self.id = id
      self.name = name
      self.valueCount = valueCount
      self.asks = asks
    }
  }

  public struct NameDraft: Equatable, Sendable {
    public let id: UUID
    public let isNew: Bool
    public var name: String
  }

  public enum NameProblem: Equatable, Sendable {
    case empty
    case tooLong
    case inUse
  }

  public struct Loaded: Equatable, Sendable {
    public var environments: [Listed] = []
    public var selectedID: UUID?

    public init(environments: [Listed] = [], selectedID: UUID? = nil) {
      self.environments = environments
      self.selectedID = selectedID
    }
  }

  public enum Write: Equatable, Sendable {
    case selected
    case created
    case saved
    case deleted
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case task
    case loaded(Loaded)
    case newEnvironmentButtonTapped
    case manageButtonTapped
    case renameButtonTapped(id: UUID)
    case saveNameButtonTapped
    case cancelNameButtonTapped
    case deleteButtonTapped(id: UUID)
    case deleteConfirmed
    case deleteCancelled
    case doneButtonTapped
    case escapePressed
    case writeFinished(Write, in: UUID, failure: String?)
  }

  @Dependency(WorkspaceStoreClient.self) var workspaceStore
  @Dependency(\.spaceAccess) var spaceAccess
  @Dependency(\.uuid) var uuid

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding(\.selectedID):
        guard let spaceId = state.spaceId else { return .none }
        return write(.selected, in: spaceId, [.selectEnvironment(id: state.selectedID, spaceID: spaceId)])

      case .binding(\.asksBeforeSending):
        guard let spaceId = state.spaceId, let id = state.selectedID else { return .none }
        return write(.selected, in: spaceId, [.setEnvironmentAsks(state.asksBeforeSending, id: id, spaceID: spaceId)])

      case .binding(\.draft):
        state.failure = nil
        return .none

      case .binding:
        return .none

      case .task:
        return observe(state.spaceId)

      case let .loaded(loaded):
        state.environments = loaded.environments
        state.selectedID = loaded.selectedID
        if let deletingID = state.deletingID, !loaded.environments.contains(where: { $0.id == deletingID }) {
          state.deletingID = nil
        }
        return .none

      case .newEnvironmentButtonTapped:
        guard state.canEdit else { return .none }
        state.failure = nil
        state.deletingID = nil
        state.draft = NameDraft(id: uuid(), isNew: true, name: "")
        return .none

      case .manageButtonTapped:
        guard state.canEdit else { return .none }
        state.closeDialog()
        state.isManaging = true
        return .none

      case let .renameButtonTapped(id):
        guard state.canEdit, let environment = state.environments.first(where: { $0.id == id }) else { return .none }
        state.failure = nil
        state.deletingID = nil
        state.draft = NameDraft(id: id, isNew: false, name: environment.name)
        return .none

      case .saveNameButtonTapped:
        guard
          let draft = state.draft, let spaceId = state.spaceId, state.canEdit, state.nameProblem == nil,
          !state.isSaving
        else { return .none }
        if !draft.isNew, state.environments.first(where: { $0.id == draft.id })?.name == draft.name {
          state.draft = nil
          return .none
        }
        state.isSaving = true
        let save = WorkspaceWrite.saveEnvironment(id: draft.id, name: draft.name, spaceID: spaceId)
        guard draft.isNew, !state.isManaging else { return write(.saved, in: spaceId, [save]) }
        return write(.created, in: spaceId, [save, .selectEnvironment(id: draft.id, spaceID: spaceId)])

      case .cancelNameButtonTapped:
        state.draft = nil
        state.failure = nil
        return .none

      case let .deleteButtonTapped(id):
        guard state.canEdit, state.environments.contains(where: { $0.id == id }) else { return .none }
        state.draft = nil
        state.failure = nil
        state.deletingID = id
        return .none

      case .deleteConfirmed:
        guard let id = state.deletingID, let spaceId = state.spaceId, state.canEdit, !state.isSaving else {
          return .none
        }
        state.isSaving = true
        return write(.deleted, in: spaceId, [.deleteEnvironment(id: id, spaceID: spaceId)])

      case .deleteCancelled:
        state.deletingID = nil
        return .none

      case .doneButtonTapped:
        state.closeDialog()
        return .none

      case .escapePressed:
        if state.deletingID != nil {
          state.deletingID = nil
        } else if state.isManaging, state.draft != nil {
          state.draft = nil
          state.failure = nil
        } else {
          state.closeDialog()
        }
        return .none

      case let .writeFinished(write, spaceId, failure):
        guard spaceId == state.spaceId else { return .none }
        switch write {
        case .selected:
          return failure == nil ? .none : reload(state.spaceId)

        case .created, .saved:
          state.isSaving = false
          state.failure = failure
          if failure == nil {
            state.draft = nil
          }
          return .none

        case .deleted:
          state.isSaving = false
          state.failure = failure
          if failure == nil {
            state.deletingID = nil
          }
          return .none
        }
      }
    }
  }

  private func write(_ write: Write, in spaceId: UUID, _ changes: [WorkspaceWrite]) -> Effect<Action> {
    .run { [workspaceStore, spaceAccess] send in
      do {
        for change in changes {
          _ = try await workspaceStore.write(change)
        }
        let failure = write == .selected ? nil : await spaceAccess.commit(in: spaceId).message
        await send(.writeFinished(write, in: spaceId, failure: failure))
      } catch {
        await send(.writeFinished(write, in: spaceId, failure: spaceAccess.failureMessage(for: error, in: spaceId)))
      }
    }
  }

  private func observe(_ spaceId: UUID?) -> Effect<Action> {
    guard let spaceId else { return .none }
    return .run { send in
      @Dependency(\.defaultDatabase) var database
      let environments = Fetch(wrappedValue: Loaded(), EnvironmentsRequest(spaceId: spaceId), database: database)
      guard await (try? environments.load()) != nil else { return }
      for await value in environments.latestValues {
        await send(.loaded(value))
      }
    }
  }

  private func reload(_ spaceId: UUID?) -> Effect<Action> {
    guard let spaceId else { return .none }
    return .run { send in
      @Dependency(\.defaultDatabase) var database
      let loaded = try? await database.read { db in try EnvironmentsRequest(spaceId: spaceId).fetch(db) }
      if let loaded {
        await send(.loaded(loaded))
      }
    }
  }
}

struct EnvironmentsRequest: FetchKeyRequest {
  let spaceId: UUID

  func fetch(_ db: Database) throws -> EnvironmentMenu.Loaded {
    let counts = try Dictionary(
      grouping: RequestVariableStore.allVariables(inSpace: spaceId, db: db).compactMap(\.environmentId),
      by: \.self,
    )
    return try EnvironmentMenu.Loaded(
      environments: RequestEnvironmentStore.environments(inSpace: spaceId, db: db).map {
        try EnvironmentMenu.Listed(
          id: $0.id,
          name: $0.name,
          valueCount: counts[$0.id]?.count ?? 0,
          asks: RequestEnvironmentStore.asks($0, db: db),
        )
      },
      selectedID: RequestEnvironmentStore.selected(inSpace: spaceId, db: db),
    )
  }
}

extension EnvironmentMenu.NameDraft? {
  var name: String {
    get { self?.name ?? "" }
    set { self?.name = newValue }
  }
}
