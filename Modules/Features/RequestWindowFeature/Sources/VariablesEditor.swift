import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SQLiteData
import WorkspaceStoreClient

@Reducer
public struct VariablesEditor {
  @ObservableState
  public struct State: Equatable {
    public internal(set) var spaceId: UUID?
    public internal(set) var environment: RequestEnvironmentRecord?
    public internal(set) var environmentVariables: [RequestVariableRecord] = []
    public internal(set) var variables: [RequestVariableRecord] = []
    public internal(set) var values: [String: String] = [:]
    public internal(set) var sources: [TrafficVariableSourceStore.Listed] = []
    public internal(set) var isLoaded = false
    public internal(set) var areSourcesLoaded = false
    public var canEditSources = true
    public var isPresented = false
    public internal(set) var revealed: Set<UUID> = []
    public var draft: Draft?
    public internal(set) var deletingID: UUID?
    public internal(set) var isDeleting = false
    @Presents public var alert: AlertState<RequestEditor.Alert>?

    public init() {
    }

    public var templateVariables: TemplateVariables? {
      guard isLoaded, areSourcesLoaded else { return nil }
      return TemplateVariables(
        environment: environment,
        environmentNames: environmentVariables.map(\.name),
        sharedNames: variables.map(\.name),
        sources: sources,
      )
    }

    mutating func showSpace(_ spaceId: UUID?) {
      guard spaceId != self.spaceId else { return }
      self.spaceId = spaceId
      environment = nil
      environmentVariables = []
      variables = []
      values = [:]
      sources = []
      isLoaded = false
      areSourcesLoaded = false
      revealed = []
      closeRows()
    }

    mutating func closeRows() {
      draft = nil
      stopAsking()
    }

    mutating func stopAsking() {
      deletingID = nil
      isDeleting = false
    }

    mutating func popoverClosed() {
      revealed = []
      stopAsking()
      if draft?.isTouched == false {
        draft = nil
      }
    }

    mutating func followVariables() {
      if let deletingID, variable(id: deletingID) == nil {
        stopAsking()
      }
      guard let draft else { return }
      let stored = variable(id: draft.id)
      if let stored {
        self.draft?.follow(stored)
      }
      if stored != nil || draft.isNew || draft.isTouched {
        self.draft?.isNew = stored == nil
      } else {
        self.draft = nil
      }
    }

    public var canOpenRow: Bool {
      draft?.isTouched != true
    }

    public var rows: [Row] {
      rows(inLayer: environment?.id)
    }

    public var sharedRows: [Row] {
      guard environment != nil else { return [] }
      let own = Set(environmentVariables.map(\.name))
      return rows(inLayer: nil).map { row in
        var row = row
        row.isOverridden = own.contains(row.name)
        return row
      }
    }

    private func rows(inLayer layer: UUID?) -> [Row] {
      let variables = layer == nil ? variables : environmentVariables
      let sources = sources.filter { $0.source.environmentID == layer }
      let sourcesByName = Dictionary(sources.map { ($0.source.variable, $0) }, uniquingKeysWith: { first, _ in first })
      let names = Set(variables.map(\.name))
      let filled = variables.map {
        Row(name: $0.name, environmentID: layer, variable: $0, source: sourcesByName[$0.name])
      }
      let unset = sources
        .filter { !names.contains($0.source.variable) }
        .map { Row(name: $0.source.variable, environmentID: layer, variable: nil, source: $0) }
      return (filled + unset).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func variable(id: UUID) -> RequestVariableRecord? {
      (environmentVariables + variables).first { $0.id == id }
    }

    public subscript(sourceIsOn id: UUID) -> Bool {
      get { sources.first { $0.source.id == id }?.isOn ?? false }
      set {
        guard let index = sources.firstIndex(where: { $0.source.id == id }) else { return }
        sources[index].isOn = newValue
      }
    }

    var sourceSwitches: [UUID: Bool] {
      Dictionary(sources.map { ($0.source.id, $0.isOn) }, uniquingKeysWith: { first, _ in first })
    }

    public var draftProblem: DraftProblem? {
      guard let draft else { return nil }
      let name = draft.name.trimmingCharacters(in: .whitespaces)
      if name.isEmpty {
        return .noName
      }
      if !RequestVariables.isValidName(name) {
        return .invalidName
      }
      let layer = draft.environmentID == nil ? variables : environmentVariables
      if layer.contains(where: { $0.name == name && $0.id != draft.id }) {
        return .nameInUse
      }
      return nil
    }
  }

  public struct Row: Equatable, Identifiable {
    public var name: String
    public var environmentID: UUID?
    public var variable: RequestVariableRecord?
    public var source: TrafficVariableSourceStore.Listed?
    public var isOverridden = false

    public var id: String {
      "\(environmentID?.uuidString ?? "")/\(name)"
    }
  }

  public struct Draft: Equatable, Sendable {
    struct Fields: Equatable {
      var name: String
      var value: String
      var isSecret: Bool
    }

    public let id: UUID
    public internal(set) var isNew: Bool
    public var name: String
    public var value: String
    public var isSecret: Bool
    public var environmentID: UUID?
    var untouched: Fields

    public init(id: UUID, isNew: Bool, name: String, value: String, isSecret: Bool, environmentID: UUID? = nil) {
      self.id = id
      self.isNew = isNew
      self.name = name
      self.value = value
      self.isSecret = isSecret
      self.environmentID = environmentID
      untouched = Fields(name: name, value: value, isSecret: isSecret)
    }

    var fields: Fields {
      Fields(name: name, value: value, isSecret: isSecret)
    }

    public var isTouched: Bool {
      fields != untouched
    }

    mutating func follow(_ stored: RequestVariableRecord) {
      if name == untouched.name {
        name = stored.name
      }
      if value == untouched.value {
        value = stored.value
      }
      if isSecret == untouched.isSecret {
        isSecret = stored.isSecret
      }
      untouched = Fields(name: stored.name, value: stored.value, isSecret: stored.isSecret)
    }
  }

  public enum Write: Equatable, Sendable {
    case variableSaved(Draft)
    case variableDeleted
    case sourceChanged
  }

  public struct Loaded: Equatable, Sendable {
    public var environment: RequestEnvironmentRecord?
    public var environmentVariables: [RequestVariableRecord] = []
    public var shared: [RequestVariableRecord] = []
    public var sendValues: [String: String] = [:]

    public init(
      environment: RequestEnvironmentRecord? = nil,
      environmentVariables: [RequestVariableRecord] = [],
      shared: [RequestVariableRecord] = [],
      sendValues: [String: String] = [:],
    ) {
      self.environment = environment
      self.environmentVariables = environmentVariables
      self.shared = shared
      self.sendValues = sendValues
    }
  }

  public enum DraftProblem: Equatable, Sendable {
    case noName
    case invalidName
    case nameInUse
  }

  public enum Action: BindableAction, Equatable {
    case alert(PresentationAction<RequestEditor.Alert>)
    case binding(BindingAction<State>)
    case task
    case loaded(Loaded)
    case sourcesLoaded([TrafficVariableSourceStore.Listed])
    case loadFailed(String)
    case addButtonTapped
    case editButtonTapped(id: UUID)
    case setForEnvironmentButtonTapped(id: UUID)
    case setValueButtonTapped(name: String)
    case revealButtonTapped(id: UUID)
    case deleteButtonTapped(id: UUID)
    case deleteConfirmed
    case deleteCancelled
    case removeSourceButtonTapped(name: String, environmentID: UUID?)
    case saveDraftButtonTapped
    case cancelDraftButtonTapped
    case writeFinished(Write, failure: String?)
  }

  @Dependency(WorkspaceStoreClient.self) var workspaceStore
  @Dependency(\.date) var date
  @Dependency(\.uuid) var uuid

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
      .onChange(of: \.isPresented) { _, isPresented in
        Reduce { state, _ in
          if !isPresented {
            state.popoverClosed()
          }
          return .none
        }
      }
      .onChange(of: \.sourceSwitches) { old, new in
        Reduce { _, _ in
          .merge(new.filter { old[$0.key] != nil && old[$0.key] != $0.value }.map {
            write(.setTrafficSourceOn(id: $0.key, isOn: $0.value), as: .sourceChanged)
          })
        }
      }
    Reduce { state, action in
      switch action {
      case .alert, .binding:
        return .none

      case .task:
        return .merge(observe(state.spaceId), observeSources(state.spaceId))

      case let .loaded(loaded):
        if let draft = state.draft, draft.environmentID != loaded.environment?.id {
          state.draft = nil
        }
        if loaded.environment?.id != state.environment?.id {
          state.stopAsking()
        }
        state.environment = loaded.environment
        state.environmentVariables = loaded.environmentVariables
        state.variables = loaded.shared
        state.values = loaded.sendValues
        state.isLoaded = true
        state.followVariables()
        return .none

      case let .sourcesLoaded(sources):
        state.sources = sources
        state.areSourcesLoaded = true
        return .none

      case let .removeSourceButtonTapped(name, environmentID):
        guard let spaceId = state.spaceId, state.canEditSources else { return .none }
        return write(
          .removeTrafficSource(name: name, spaceID: spaceId, environmentID: environmentID),
          as: .sourceChanged,
        )

      case let .loadFailed(message):
        state.alert = .variablesFailed(message)
        return .none

      case .addButtonTapped:
        guard state.canOpenRow else { return .none }
        state.draft = Draft(
          id: uuid(),
          isNew: true,
          name: "",
          value: "",
          isSecret: false,
          environmentID: state.environment?.id,
        )
        return .none

      case let .editButtonTapped(id):
        guard state.canOpenRow, let variable = state.variable(id: id) else { return .none }
        state.draft = Draft(
          id: id,
          isNew: false,
          name: variable.name,
          value: variable.value,
          isSecret: variable.isSecret,
          environmentID: variable.environmentId,
        )
        return .none

      case let .setForEnvironmentButtonTapped(id):
        guard
          state.canOpenRow,
          let environment = state.environment,
          let shared = state.variables.first(where: { $0.id == id }),
          !state.environmentVariables.contains(where: { $0.name == shared.name })
        else { return .none }
        state.draft = Draft(
          id: uuid(),
          isNew: true,
          name: shared.name,
          value: "",
          isSecret: shared.isSecret,
          environmentID: environment.id,
        )
        return .none

      case let .setValueButtonTapped(name):
        state.isPresented = true
        guard state.canOpenRow, state.isLoaded else { return .none }
        state.draft = Draft(
          id: uuid(),
          isNew: true,
          name: name,
          value: "",
          isSecret: false,
          environmentID: state.environment?.id,
        )
        return .none

      case let .revealButtonTapped(id):
        if state.revealed.contains(id) {
          state.revealed.remove(id)
        } else {
          state.revealed.insert(id)
        }
        return .none

      case let .deleteButtonTapped(id):
        guard !state.isDeleting, state.draft?.id != id, state.variable(id: id) != nil else { return .none }
        state.deletingID = id
        return .none

      case .deleteConfirmed:
        guard let id = state.deletingID, !state.isDeleting else { return .none }
        state.isDeleting = true
        return write(.deleteRequestVariable(id: id), as: .variableDeleted)

      case .deleteCancelled:
        state.stopAsking()
        return .none

      case .saveDraftButtonTapped:
        guard let draft = state.draft, let spaceId = state.spaceId, state.draftProblem == nil else { return .none }
        return write(
          .setRequestVariable(RequestVariableWrite(
            id: draft.id,
            spaceID: spaceId,
            name: draft.name.trimmingCharacters(in: .whitespaces),
            value: draft.value,
            isSecret: draft.isSecret,
            updatedAt: date.now.timeIntervalSinceReferenceDate,
            environmentID: draft.environmentID,
          )),
          as: .variableSaved(draft),
        )

      case .cancelDraftButtonTapped:
        state.draft = nil
        return .none

      case let .writeFinished(write, failure):
        if let failure {
          state.alert = .variablesFailed(failure)
          state.isDeleting = false
          return reloadSources(state.spaceId)
        }
        if case let .variableSaved(saved) = write, state.draft?.id == saved.id {
          state.draft?.untouched = saved.fields
          if state.draft?.isTouched == false {
            state.draft = nil
          }
        }
        return .none
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  private func write(_ change: WorkspaceWrite, as write: Write) -> Effect<Action> {
    .run { [workspaceStore] send in
      do {
        _ = try await workspaceStore.write(change)
        await send(.writeFinished(write, failure: nil))
      } catch {
        await send(.writeFinished(write, failure: error.localizedDescription))
      }
    }
  }

  private func observe(_ spaceId: UUID?) -> Effect<Action> {
    guard let spaceId else { return .none }
    return .run { send in
      @Dependency(\.defaultDatabase) var database
      let variables = Fetch(wrappedValue: Loaded(), VariablesRequest(spaceId: spaceId), database: database)
      do {
        try await variables.load()
      } catch {
        await send(.loadFailed(error.localizedDescription))
        return
      }
      for await value in variables.latestValues {
        await send(.loaded(value))
      }
    }
  }
}

extension VariablesEditor {
  private func reloadSources(_ spaceId: UUID?) -> Effect<Action> {
    guard let spaceId else { return .none }
    return .run { send in
      @Dependency(\.defaultDatabase) var database
      let sources = try? await database.read { db in try SourcesRequest(spaceId: spaceId).fetch(db) }
      if let sources {
        await send(.sourcesLoaded(sources))
      }
    }
  }

  private func observeSources(_ spaceId: UUID?) -> Effect<Action> {
    guard let spaceId else { return .none }
    return .run { send in
      @Dependency(\.defaultDatabase) var database
      let sources = Fetch(wrappedValue: [], SourcesRequest(spaceId: spaceId), database: database)
      guard await (try? sources.load()) != nil else {
        await send(.sourcesLoaded([]))
        return
      }
      for await value in sources.latestValues {
        await send(.sourcesLoaded(value))
      }
    }
  }
}

struct SourcesRequest: FetchKeyRequest {
  let spaceId: UUID

  func fetch(_ db: Database) throws -> [TrafficVariableSourceStore.Listed] {
    let selected = try RequestEnvironmentStore.selected(inSpace: spaceId, db: db)
    return try TrafficVariableSourceStore.sources(inSpace: spaceId, db: db).filter {
      $0.source.environmentID == nil || $0.source.environmentID == selected
    }
  }
}

struct VariablesRequest: FetchKeyRequest {
  let spaceId: UUID

  func fetch(_ db: Database) throws -> VariablesEditor.Loaded {
    let selected = try RequestEnvironmentStore.selected(inSpace: spaceId, db: db)
    let environment = try RequestEnvironmentStore.environments(inSpace: spaceId, db: db).first { $0.id == selected }
    return try VariablesEditor.Loaded(
      environment: environment,
      environmentVariables: environment.map {
        try RequestVariableStore.variables(inSpace: spaceId, environment: $0.id, db: db)
      } ?? [],
      shared: RequestVariableStore.variables(inSpace: spaceId, environment: nil, db: db),
      sendValues: RequestVariableStore.values(inSpace: spaceId, environment: environment?.id, db: db),
    )
  }
}

extension AlertState where Action == RequestEditor.Alert {
  static func variablesFailed(_ message: String) -> Self {
    AlertState {
      TextState("Variables Unavailable")
    } message: {
      TextState(message)
    }
  }
}

extension VariablesEditor.Draft? {
  var name: String {
    get { self?.name ?? "" }
    set { self?.name = newValue }
  }

  var value: String {
    get { self?.value ?? "" }
    set { self?.value = newValue }
  }

  var isSecret: Bool {
    get { self?.isSecret ?? false }
    set { self?.isSecret = newValue }
  }
}
