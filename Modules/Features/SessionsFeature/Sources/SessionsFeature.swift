import AppShellClient
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SpaceAccessClient
import SQLiteData
import WorkspaceStoreClient

@Reducer
public struct SessionsFeature {
  @ObservableState
  public struct State: Equatable {
    public var spaceId: UUID = Space.defaultID
    public var spaces: [UUID: SessionSpace] = [:]
    public var library = SessionsRequest.Value()
    public var digests: [UUID: CaptureRunDigest] = [:]
    var digestsUnderway: Set<UUID> = []
    var deletedRunIDs: Set<UUID> = []
    var hasShownList = false
    public var filter: SessionFilter = .all
    public var showsAllArchivedSpaces = false
    public var searchText = ""
    public var selectedRunID: UUID?
    public var revealingRunID: UUID?
    public var renamingRunID: UUID?
    public var nameDraft = ""
    public var hasLiveCapture = false
    public var harFile: HARFile?
    public var isChoosingHAR = false
    var imports: [HARFileImport] = []
    var filesAheadOfSpace: [HARFileImport] = []
    var importProblems: [HARImportProblem] = []
    @Presents public var alert: AlertState<Alert>?

    public init() {
    }

    public var activeRunCount: Int {
      library.runs.count { $0.archivedAt == nil && !deletedRunIDs.contains($0.id) }
    }

    public var recentEnvironments: [String] {
      var seen = Set<String>()
      return library.runs.compactMap { run in
        guard
          let environment = run.environment?.trimmingCharacters(in: .whitespacesAndNewlines),
          !environment.isEmpty, seen.insert(environment).inserted
        else { return nil }
        return environment
      }
    }

    public var visibleRuns: [CaptureRunSummary] {
      let all = listsEverySpace ? library.archivedEverywhere : library.runs
      return all
        .filter { !deletedRunIDs.contains($0.id) && isListed($0) }
        .sorted { $0.savedAt > $1.savedAt }
    }

    private var listsEverySpace: Bool {
      filter == .archived && showsAllArchivedSpaces
    }

    func isListed(_ run: CaptureRunSummary) -> Bool {
      let isInFilter =
        switch filter {
        case .all: run.archivedAt == nil
        case .pinned: run.archivedAt == nil && run.isPinned
        case .archived: run.archivedAt != nil
        }
      guard isInFilter, listsEverySpace || run.spaceId == spaceId else { return false }
      let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
      return query.isEmpty || matches(run, query)
    }

    private func matches(_ run: CaptureRunSummary, _ query: String) -> Bool {
      let texts = [run.name] + run.tags + [run.environment].compactMap(\.self) + (digests[run.id]?.hosts ?? [])
      return texts.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    public func run(_ id: UUID) -> CaptureRunSummary? {
      guard !deletedRunIDs.contains(id) else { return nil }
      return library.runs.first { $0.id == id } ?? library.archivedEverywhere.first { $0.id == id }
    }

    public func spaceName(for run: CaptureRunSummary) -> String {
      spaces[run.spaceId]?.name ?? String(localized: "Unavailable Space")
    }

    public func canUse(_ run: CaptureRunSummary) -> Bool {
      guard let space = spaces[run.spaceId] else { return false }
      return space.access != .unavailable
    }

    public func canOpen(_ run: CaptureRunSummary) -> Bool {
      run.spaceId == spaceId && canUse(run)
    }

    public var canImport: Bool {
      takesImports == true
    }

    public var takesImports: Bool? {
      takesImports(in: spaceId)
    }

    func takesImports(in spaceID: UUID) -> Bool? {
      guard let space = spaces[spaceID] else { return nil }
      guard space.keepsSessions else { return false }
      guard space.access != .unavailable else { return nil }
      return space.access.canPersistWorkspaceChanges
    }

    public var keepsSessions: Bool {
      spaces[spaceId]?.keepsSessions ?? true
    }

    public var isImporting: Bool {
      !imports.isEmpty || filesAheadOfSpace.contains { $0.spaceID == spaceId }
    }

    public func canManage(_ run: CaptureRunSummary) -> Bool {
      canUse(run) && spaces[run.spaceId]?.access.canPersistWorkspaceChanges == true
    }

    public func asksBeforeDeleting(_ run: CaptureRunSummary) -> Bool {
      run.completedAt == nil || run.storedPayloadByteCount > Self.undoByteLimit
    }

    static let undoByteLimit = 200 * 1024 * 1024

    mutating func selectNeighbor(of id: UUID) {
      let ids = visibleRuns.map(\.id)
      if let selectedRunID, selectedRunID != id, ids.contains(selectedRunID) {
        return
      }
      guard let index = ids.firstIndex(of: id) else {
        selectedRunID = nil
        return
      }
      let neighbor = index + 1 < ids.count ? index + 1 : index - 1
      selectedRunID = neighbor >= 0 ? ids[neighbor] : nil
    }

    mutating func select(returned run: CaptureRunSummary) {
      if !isListed(run) {
        filter = run.archivedAt == nil ? .all : .archived
        searchText = ""
      }
      if run.archivedAt != nil, run.spaceId != spaceId {
        showsAllArchivedSpaces = true
      }
      selectedRunID = run.id
      revealingRunID = run.id
    }
  }

  public enum Alert: Equatable, Sendable {
    case deleteRun(UUID)
  }

  public enum Move: Equatable, Sendable {
    case up
    case down
    case first
    case last
  }

  public enum Action: BindableAction, Equatable {
    case alert(PresentationAction<Alert>)
    case binding(BindingAction<State>)
    case task
    case libraryLoaded(SessionsRequest.Value)
    case listAppeared
    case digestsRead(ids: [UUID], [UUID: CaptureRunDigest])
    case activeSpaceChanged(UUID)
    case spacesChanged([UUID: SessionSpace])
    case liveCaptureChanged(Bool)
    case focusRun(UUID)
    case runRevealed(UUID)
    case moveKeyPressed(Move)
    case openButtonTapped(UUID)
    case pinButtonTapped(UUID)
    case archiveButtonTapped(UUID)
    case renameButtonTapped(UUID)
    case renameCancelled
    case renameCommitted
    case renameFailed(id: UUID, name: String, previousName: String, message: String)
    case editDetailsButtonTapped(UUID)
    case deleteButtonTapped(UUID)
    case deleteFailed(id: UUID, message: String)
    case changeUndone(SessionChange)
    case changeRedone(SessionChange)
    case exportButtonTapped(UUID)
    case exportLoaded(HARFile)
    case exportFinished(failure: String?)
    case exportFailed(String)
    case importButtonTapped
    case importFileChosen(URL)
    case importPanelFailed(String)
    case importFinished(HARImportSummary)
    case importFailed(String)
    case saveCaptureButtonTapped
    case goToTrafficButtonTapped
    case failed(String)
  }

  enum CancelID {
    case digests
    case library
  }

  private static let digestBatchSize = 10

  @Dependency(\.appShell) var appShell
  @Dependency(\.date.now) var now
  @Dependency(\.defaultDatabase) var database
  @Dependency(WorkspaceStoreClient.self) var workspaceStore
  @Dependency(\.harExport) var harExport
  @Dependency(\.harImport) var harImport
  @Dependency(\.sessionUndo) var sessionUndo

  public init() {
  }

  public var body: some Reducer<State, Action> {
    CombineReducers {
      BindingReducer()
        .onChange(of: \.filter) { _, _ in
          Reduce { state, _ in
            state.selectedRunID = nil
            return .none
          }
        }
        .onChange(of: \.showsAllArchivedSpaces) { _, _ in
          Reduce { state, _ in
            state.selectedRunID = nil
            return readDigests(&state)
          }
        }
      core
    }
    .onChange(of: \.selectedRunID) { _, selectedRunID in
      Reduce { state, _ in
        if state.revealingRunID != selectedRunID {
          state.revealingRunID = nil
        }
        return state.renamingRunID == selectedRunID ? .none : commitRename(&state)
      }
    }
  }

  private var core: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case let .alert(.presented(.deleteRun(id))):
        guard let run = state.run(id), state.canManage(run) else { return .none }
        state.selectNeighbor(of: id)
        state.deletedRunIDs.insert(id)
        return .run { [appShell, workspaceStore] _ in
          _ = try await workspaceStore.write(.deleteCaptureRun(id: id))
          await appShell.sessionDeleted(id)
        } catch: { error, send in
          await send(.deleteFailed(id: id, message: error.localizedDescription))
        }

      case .alert, .binding:
        return .none

      case .task:
        state.digestsUnderway = []
        let request = SessionsRequest(spaceId: state.spaceId)
        let follow = Effect<Action>.run { [database] send in
          let library = Fetch(wrappedValue: SessionsRequest.Value(), request, database: database)
          do {
            try await library.load()
          } catch {
            await send(.failed(error.localizedDescription))
            return
          }
          for await value in library.latestValues {
            await send(.libraryLoaded(value))
          }
        }
        .cancellable(id: CancelID.library, cancelInFlight: true)
        return .merge(.cancel(id: CancelID.digests), follow)

      case let .libraryLoaded(library):
        state.library = library
        if let renamingRunID = state.renamingRunID, state.run(renamingRunID) == nil {
          state.renamingRunID = nil
        }
        return readDigests(&state)

      case .listAppeared:
        state.hasShownList = true
        return readDigests(&state)

      case let .digestsRead(ids, digests):
        state.digestsUnderway.subtract(ids)
        state.digests.merge(digests) { _, new in new }
        return .none

      case let .activeSpaceChanged(spaceId):
        guard spaceId != state.spaceId else { return .none }
        state.spaceId = spaceId
        state.library = SessionsRequest.Value()
        state.digestsUnderway = []
        state.selectedRunID = nil
        state.showsAllArchivedSpaces = false
        if state.alert?.buttons.isEmpty == false {
          state.alert = nil
        }
        if spaceId == Space.defaultID {
          state.filesAheadOfSpace = state.filesAheadOfSpace.map { HARFileImport(file: $0.file, spaceID: spaceId) }
        }
        return .merge(.cancel(id: CancelID.library), .cancel(id: CancelID.digests), startImports(&state))

      case let .spacesChanged(spaces):
        state.spaces = spaces
        return startImports(&state)

      case let .liveCaptureChanged(hasLiveCapture):
        state.hasLiveCapture = hasLiveCapture
        return .none

      case let .focusRun(id):
        show(id, &state)
        return .none

      case let .runRevealed(id):
        if state.revealingRunID == id {
          state.revealingRunID = nil
        }
        return .none

      case let .moveKeyPressed(move):
        move.apply(to: &state)
        return .none

      case let .openButtonTapped(id):
        guard let run = state.run(id) else { return .none }
        state.selectedRunID = id
        guard state.canOpen(run) else { return .none }
        return .run { [appShell] _ in await appShell.openSession(run) }

      case let .pinButtonTapped(id):
        guard let run = state.run(id), state.canManage(run) else { return .none }
        return write(.setCaptureRunPinned(id: id, isPinned: !run.isPinned))

      case let .archiveButtonTapped(id):
        let pending = commitRename(of: id, &state)
        guard let run = state.run(id), state.canManage(run) else { return pending }
        let archivedAt: Date? = run.archivedAt == nil ? now : nil
        state.selectNeighbor(of: id)
        return .concatenate(pending, make(SessionChange(.archived(archivedAt), of: run, on: state.spaceId)))

      case let .renameButtonTapped(id):
        guard let run = state.run(id), state.canManage(run), state.renamingRunID != id else { return .none }
        let pending = commitRename(&state)
        state.selectedRunID = id
        state.nameDraft = run.name
        state.renamingRunID = id
        return pending

      case .renameCancelled:
        state.renamingRunID = nil
        return .none

      case .renameCommitted:
        return commitRename(&state)

      case let .renameFailed(id, name, previousName, message):
        if state.run(id)?.name == name {
          state.library.rename(id, to: previousName)
        }
        state.alert = .sessionsFailed(message)
        return .none

      case let .editDetailsButtonTapped(id):
        let pending = commitRename(&state)
        guard let run = state.run(id), state.canManage(run) else { return pending }
        return .merge(pending, .run { [appShell] _ in await appShell.editSessionDetails(run) })

      case let .deleteButtonTapped(id):
        let pending = commitRename(of: id, &state)
        guard let run = state.run(id), state.canManage(run) else { return pending }
        guard !state.asksBeforeDeleting(run) else {
          state.alert = .deleteRun(run, digest: state.digests[id])
          return pending
        }
        state.selectNeighbor(of: id)
        state.deletedRunIDs.insert(id)
        return .concatenate(pending, make(SessionChange(.deleted, of: run, on: state.spaceId)))

      case let .deleteFailed(id, message):
        state.deletedRunIDs.remove(id)
        state.alert = .sessionsFailed(message)
        return .none

      case let .changeUndone(change):
        state.deletedRunIDs.remove(change.run.id)
        if change.spaceID == state.spaceId {
          state.select(returned: change.run)
        }
        return readDigests(&state)

      case let .changeRedone(change):
        state.selectNeighbor(of: change.run.id)
        if change.kind == .deleted {
          state.deletedRunIDs.insert(change.run.id)
        }
        return .none

      case let .exportButtonTapped(id):
        guard let run = state.run(id), run.completedAt != nil else { return .none }
        return .run { [harExport] send in
          do {
            let data = try await harExport.export(id)
            await send(.exportLoaded(HARFile(name: run.name, data: data)))
          } catch {
            let reason = String(localized: "Lens couldn't read the session: \(error.localizedDescription)")
            await send(.exportFailed(reason))
          }
        }

      case let .exportLoaded(file):
        state.harFile = file
        return .none

      case let .exportFinished(failure):
        state.harFile = nil
        if let failure {
          state.alert = .exportFailed(String(localized: "Lens couldn't save the HAR file: \(failure)"))
        }
        return .none

      case .importButtonTapped:
        guard state.takesImports != false else { return refuseImport() }
        state.isChoosingHAR = true
        return .none

      case let .importFileChosen(url):
        state.filesAheadOfSpace.append(HARFileImport(file: url, spaceID: state.spaceId))
        return startImports(&state)

      case let .importPanelFailed(message):
        state.alert = .importFailed(message)
        return .none

      case let .importFinished(summary):
        if state.imports.first?.spaceID == state.spaceId {
          show(summary.runID, &state)
        }
        return importNextFile(&state, summary.skippedCount > 0 ? summary.skippedMessage : nil, isFailure: false)

      case let .importFailed(message):
        return importNextFile(&state, message, isFailure: true)

      case .saveCaptureButtonTapped:
        guard state.hasLiveCapture else { return .none }
        return .run { [appShell] _ in await appShell.saveCapture() }

      case .goToTrafficButtonTapped:
        return .run { [appShell] _ in await appShell.showTraffic() }

      case let .exportFailed(message):
        state.alert = .exportFailed(message)
        return .none

      case let .failed(message):
        state.alert = .sessionsFailed(message)
        return .none
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  private func show(_ id: UUID, _ state: inout State) {
    state.filter = state.run(id)?.archivedAt == nil ? .all : .archived
    state.searchText = ""
    state.selectedRunID = id
    state.revealingRunID = id
  }

  private func startImports(_ state: inout State) -> Effect<Action> {
    guard !state.filesAheadOfSpace.isEmpty else { return .none }
    var waiting = [HARFileImport]()
    var taken = [HARFileImport]()
    var isRefused = false
    for file in state.filesAheadOfSpace {
      switch state.takesImports(in: file.spaceID) {
      case true?: taken.append(file)
      case false?: isRefused = true
      case nil: waiting.append(file)
      }
    }
    state.filesAheadOfSpace = waiting
    let isReading = !state.imports.isEmpty
    state.imports += taken
    let refusal: Effect<Action> = isRefused ? refuseImport() : .none
    return isReading || taken.isEmpty ? refusal : .merge(refusal, importFirstFile(state))
  }

  private func importNextFile(_ state: inout State, _ problem: String?, isFailure: Bool) -> Effect<Action> {
    if let problem, let file = state.imports.first?.file {
      let line = "\(file.lastPathComponent): \(problem)"
      state.importProblems.append(HARImportProblem(line: line, isFailure: isFailure))
    }
    state.imports = Array(state.imports.dropFirst())
    guard state.imports.isEmpty, !state.importProblems.isEmpty else { return importFirstFile(state) }
    let problems = state.importProblems
    state.importProblems = []
    let hasFailure = problems.contains(where: \.isFailure)
    let message = HARImportProblem.message(of: problems)
    state.alert = hasFailure ? .importFailed(message) : .importSkipped(message)
    let title = hasFailure
      ? String(localized: "Couldn’t Import HAR")
      : String(localized: "Some Requests Weren’t Imported")
    return .run { [appShell] _ in await appShell.importHadProblems(title) }
  }

  private func importFirstFile(_ state: State) -> Effect<Action> {
    guard let next = state.imports.first else { return .none }
    return .run { [harImport] send in
      do {
        try await send(.importFinished(harImport.importFile(next.file, next.spaceID)))
      } catch {
        await send(.importFailed(error.localizedDescription))
      }
    }
  }

  private func refuseImport() -> Effect<Action> {
    .run { [appShell] _ in await appShell.importRefused() }
  }

  private func readDigests(_ state: inout State) -> Effect<Action> {
    guard state.hasShownList else { return .none }
    var runs = state.library.runs
    if state.showsAllArchivedSpaces {
      let listed = Set(runs.map(\.id))
      runs += state.library.archivedEverywhere.filter { !listed.contains($0.id) }
    }
    let ids = runs
      .filter { $0.completedAt != nil && state.digests[$0.id] == nil && !state.digestsUnderway.contains($0.id) }
      .sorted { $0.savedAt > $1.savedAt }
      .map(\.id)
    guard !ids.isEmpty else { return .none }
    state.digestsUnderway.formUnion(ids)
    return .run { [database] send in
      for start in stride(from: 0, to: ids.count, by: Self.digestBatchSize) {
        let batch = Array(ids[start ..< min(start + Self.digestBatchSize, ids.count)])
        let digests = try? await database.read { db in
          let left = try CaptureRunRecord.where { $0.id.in(batch) }.select(\.id).fetchAll(db)
          return left.reduce(into: [UUID: CaptureRunDigest]()) { digests, id in
            digests[id] = try? CaptureRunDigest(runID: id, db: db)
          }
        }
        await send(.digestsRead(ids: batch, digests ?? [:]))
      }
    }
    .cancellable(id: CancelID.digests)
  }

  private func commitRename(_ state: inout State) -> Effect<Action> {
    guard let id = state.renamingRunID else { return .none }
    state.renamingRunID = nil
    let name = state.nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let run = state.run(id), state.canManage(run), !name.isEmpty, name != run.name else { return .none }
    state.library.rename(id, to: name)
    return .run { [workspaceStore] _ in
      _ = try await workspaceStore.write(.renameCaptureRun(id: id, name: name))
    } catch: { error, send in
      await send(.renameFailed(id: id, name: name, previousName: run.name, message: error.localizedDescription))
    }
  }

  private func commitRename(of id: UUID, _ state: inout State) -> Effect<Action> {
    state.renamingRunID == id ? commitRename(&state) : .none
  }

  private func make(_ change: SessionChange) -> Effect<Action> {
    .run { [appShell, sessionUndo, workspaceStore] _ in
      let result = try await workspaceStore.write(change.write)
      if change.kind == .deleted {
        await appShell.sessionDeleted(change.run.id)
      }
      if result == .captureRun(found: true) {
        await sessionUndo.offer(change, workspaceStore)
      }
    } catch: { error, send in
      let message = error.localizedDescription
      await send(change.kind == .deleted ? .deleteFailed(id: change.run.id, message: message) : .failed(message))
    }
  }

  private func write(_ change: WorkspaceWrite) -> Effect<Action> {
    .run { [workspaceStore] _ in
      _ = try await workspaceStore.write(change)
    } catch: { error, send in
      await send(.failed(error.localizedDescription))
    }
  }
}

extension SessionsFeature.Move {
  fileprivate func apply(to state: inout SessionsFeature.State) {
    let ids = state.visibleRuns.map(\.id)
    guard let first = ids.first, let last = ids.last else { return }
    let current = state.selectedRunID.flatMap(ids.firstIndex(of:))
    state.selectedRunID =
      switch self {
      case .up: current.map { ids[max($0 - 1, 0)] } ?? first
      case .down: current.map { ids[min($0 + 1, ids.count - 1)] } ?? first
      case .first: first
      case .last: last
      }
  }
}

extension AlertState where Action == SessionsFeature.Alert {
  static func deleteRun(_ run: CaptureRunSummary, digest: CaptureRunDigest?) -> Self {
    let requests = digest?.requestCount ?? run.transactionCount
    return AlertState {
      TextState("Delete \"\(run.name)\" Session?")
    } actions: {
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
      ButtonState(role: .destructive, action: .deleteRun(run.id)) {
        TextState("Delete")
      }
    } message: {
      TextState("\(requests) captured requests will be permanently removed. This can't be undone.")
    }
  }

  static func exportFailed(_ message: String) -> Self {
    AlertState {
      TextState("Couldn’t Export HAR")
    } message: {
      TextState(message)
    }
  }

  static func importFailed(_ message: String) -> Self {
    AlertState {
      TextState("Couldn’t Import HAR")
    } message: {
      TextState(message)
    }
  }

  static func importSkipped(_ message: String) -> Self {
    AlertState {
      TextState("Some Requests Weren’t Imported")
    } message: {
      TextState(message)
    }
  }

  static func sessionsFailed(_ message: String) -> Self {
    AlertState {
      TextState("Sessions Error")
    } message: {
      TextState(message)
    }
  }
}

@DependencyClient
public struct HARExportClient: Sendable {
  public var export: @MainActor @Sendable (_ runID: UUID) async throws -> Data
}

extension HARExportClient: TestDependencyKey {
  public static let testValue: HARExportClient = .init()
}

extension DependencyValues {
  public var harExport: HARExportClient {
    get { self[HARExportClient.self] }
    set { self[HARExportClient.self] = newValue }
  }
}

@DependencyClient
public struct HARImportClient: Sendable {
  public var importFile: @MainActor @Sendable (_ url: URL, _ spaceID: UUID) async throws -> HARImportSummary
}

struct HARFileImport: Equatable, Sendable {
  var file: URL
  var spaceID: UUID
}

struct HARImportProblem: Equatable, Sendable {
  private static let shown = 5

  var line: String
  var isFailure: Bool

  static func message(of problems: [Self]) -> String {
    var lines = problems.prefix(shown).map(\.line)
    if problems.count > shown {
      lines.append(String(localized: "+\(problems.count - shown) more"))
    }
    return lines.joined(separator: "\n")
  }
}

extension HARImportSummary {
  var skippedMessage: String {
    skippedCount == 1
      ? String(localized: """
        Lens imported \(requestCount) requests. 1 entry had a URL or start time Lens couldn’t read.
        """)
      : String(localized: """
        Lens imported \(requestCount) requests. \(String(skippedCount)) entries had a URL \
        or start time Lens couldn’t read.
        """)
  }
}

public struct HARImportSummary: Equatable, Sendable {
  public var runID: UUID
  public var requestCount: Int
  public var skippedCount: Int

  public init(runID: UUID, requestCount: Int, skippedCount: Int) {
    self.runID = runID
    self.requestCount = requestCount
    self.skippedCount = skippedCount
  }
}

extension HARImportClient: TestDependencyKey {
  public static let testValue: HARImportClient = .init()
}

extension DependencyValues {
  public var harImport: HARImportClient {
    get { self[HARImportClient.self] }
    set { self[HARImportClient.self] = newValue }
  }
}
