import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SQLiteData
import WorkspaceStoreClient

@Reducer
public struct SaveTrafficVariable {
  @ObservableState
  public struct State: Equatable, Identifiable {
    public let pick: TrafficVariablePick
    public let spaceID: UUID
    public let canEditSources: Bool
    public var name: String
    public var isValueShown = false
    public var keepsTokenOnly = true
    public var keepsUpdated = false
    public var onThisPathOnly: Bool
    public internal(set) var environments: [RequestEnvironmentRecord] = []
    public var environmentID: UUID?
    public internal(set) var existingNames: [UUID?: Set<String>] = [:]
    public internal(set) var sources: [TrafficVariableSource] = []
    public internal(set) var failure: String?
    public internal(set) var isSaving = false
    public internal(set) var saved: String?

    public var id: UUID {
      pick.id
    }

    public init(pick: TrafficVariablePick, spaceID: UUID, canEditSources: Bool) {
      self.pick = pick
      self.spaceID = spaceID
      self.canEditSources = canEditSources
      name = pick.selection.suggestedName
      onThisPathOnly = pick.selection.kind.startsOnOnePath
    }

    var trimmedName: String {
      name.trimmingCharacters(in: .whitespaces)
    }

    public var value: String {
      if keepsTokenOnly, let scheme = pick.scheme {
        return scheme.credentials
      }
      return pick.selection.value
    }

    public var nameProblem: NameProblem? {
      if trimmedName.isEmpty {
        return .empty
      }
      return RequestVariables.isValidName(trimmedName) ? nil : .invalid
    }

    public var offersKeepUpdated: Bool {
      !pick.isSentByLens && canEditSources && pick.selection.expression != nil
    }

    public var replacesValue: Bool {
      existingNames[environmentID]?.contains(trimmedName) == true
    }

    public var replacedSource: TrafficVariableSource? {
      guard let new = source(id: pick.id), let old = currentSource else { return nil }
      return Self.isSame(old, new) ? nil : old
    }

    private var currentSource: TrafficVariableSource? {
      sources.first { $0.variable == trimmedName && $0.environmentID == environmentID }
    }

    func source(id: UUID) -> TrafficVariableSource? {
      guard keepsUpdated, offersKeepUpdated, let expression = pick.selection.expression else { return nil }
      let new = TrafficVariableSource(
        id: id,
        variable: trimmedName,
        host: pick.host,
        path: onThisPathOnly ? pick.path : nil,
        kind: pick.selection.kind,
        expression: expression,
        scheme: keepsTokenOnly ? pick.scheme?.scheme : nil,
        environmentID: environmentID,
      )
      guard let old = currentSource, Self.isSame(old, new) else { return new }
      return old
    }

    private static func isSame(_ lhs: TrafficVariableSource, _ rhs: TrafficVariableSource) -> Bool {
      var rhs = rhs
      rhs = TrafficVariableSource(
        id: lhs.id,
        variable: rhs.variable,
        host: rhs.host,
        path: rhs.path,
        kind: rhs.kind,
        expression: rhs.expression,
        scheme: rhs.scheme,
        environmentID: rhs.environmentID,
      )
      return lhs == rhs
    }
  }

  public enum NameProblem: Equatable, Sendable {
    case empty
    case invalid
  }

  public struct Loaded: Equatable, Sendable {
    public var environments: [RequestEnvironmentRecord] = []
    public var selectedID: UUID?
    public var names: [UUID?: Set<String>] = [:]
    public var sources: [TrafficVariableSource] = []

    public init(
      environments: [RequestEnvironmentRecord] = [],
      selectedID: UUID? = nil,
      names: [UUID?: Set<String>] = [:],
      sources: [TrafficVariableSource] = [],
    ) {
      self.environments = environments
      self.selectedID = selectedID
      self.names = names
      self.sources = sources
    }
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case task
    case loaded(Loaded)
    case saveButtonTapped
    case saveFinished(failure: String?)
  }

  @Dependency(WorkspaceStoreClient.self) var workspaceStore
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.date) var date
  @Dependency(\.uuid) var uuid

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding:
        state.failure = nil
        return .none

      case .task:
        return .run { [spaceID = state.spaceID, database] send in
          let read = try? await database.read { db in
            try Loaded(
              environments: RequestEnvironmentStore.environments(inSpace: spaceID, db: db),
              selectedID: RequestEnvironmentStore.selected(inSpace: spaceID, db: db),
              names: Dictionary(grouping: RequestVariableStore.allVariables(inSpace: spaceID, db: db), by: \.environmentId)
                .mapValues { Set($0.map(\.name)) },
              sources: TrafficVariableSourceStore.sources(inSpace: spaceID, db: db).map(\.source),
            )
          }
          if let read {
            await send(.loaded(read))
          }
        }

      case let .loaded(loaded):
        state.environments = loaded.environments
        state.environmentID = loaded.selectedID
        state.existingNames = loaded.names
        state.sources = loaded.sources
        return .none

      case .saveButtonTapped:
        guard state.nameProblem == nil, state.saved == nil, !state.isSaving else { return .none }
        state.isSaving = true
        let now = date.now.timeIntervalSinceReferenceDate
        let source = state.source(id: uuid())
        let save = TrafficVariableSave(
          spaceID: state.spaceID,
          name: state.trimmedName,
          value: state.value,
          host: state.pick.host,
          source: source,
          referenceTime: source == nil ? now : state.pick.completedAt ?? now,
          newID: uuid(),
          environmentID: state.environmentID,
        )
        return .run { [workspaceStore] send in
          do {
            _ = try await workspaceStore.write(.saveTrafficVariable(save))
            await send(.saveFinished(failure: nil))
          } catch {
            await send(.saveFinished(failure: error.localizedDescription))
          }
        }

      case let .saveFinished(failure):
        state.isSaving = false
        state.failure = failure
        if failure == nil {
          state.saved = state.trimmedName
        }
        return .none
      }
    }
  }
}
