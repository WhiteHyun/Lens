import Dependencies
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import Observation
import ProxyEngine
import SpaceAccessClient
import SQLiteData
import ThemeUI
import WorkspaceStoreClient

extension TeamState {
  var access: SpaceAccess {
    role == .viewer ? .viewer : .editor
  }

  var space: Space {
    Space(id: id, name: name, sortOrder: Int.max - 1, createdAt: .distantFuture, isShared: true)
  }
}

struct TeamThemePreferences {
  let preferences: UserDefaults
  let server: String
  let user: UUID

  subscript(team: UUID) -> ThemeManager.ThemeSnapshot? {
    get {
      guard let data = preferences.data(forKey: key(team)) else { return nil }
      return try? JSONDecoder().decode(ThemeManager.ThemeSnapshot.self, from: data)
    }
    nonmutating set {
      guard let newValue, let data = try? JSONEncoder().encode(newValue) else { return }
      preferences.set(data, forKey: key(team))
    }
  }

  private func key(_ team: UUID) -> String {
    "teamTheme.\(server).\(user).\(team)"
  }
}

@MainActor @Observable
final class TeamWorkspace {
  let model: TeamSpaceModel
  let id: UUID
  let persistence: PersistenceManager
  let runtime: SpaceRuntimePersistenceClient
  private let store: TeamWorkspaceStore
  private let preferences: UserDefaults
  let themes: TeamThemePreferences
  private let switchKey: String
  private let deviceKey: String
  private var projected: TeamDocument
  private var lastAccess: SpaceAccess
  private var enabled: Set<UUID>
  private var devices: TeamRuleDevices = .init()
  private(set) var closed = false
  @ObservationIgnored var changed: (() -> Void)?
  @ObservationIgnored private var watcher: Task<Void, Never>?
  @ObservationIgnored private var poller: Task<Void, Never>?
  @ObservationIgnored private var sender: Task<Void, Never>?

  var hasIssue: Bool {
    model.error != nil || model.incoming != nil || model.offline
  }

  var status: String {
    let name = model.state?.name ?? ""
    if model.incoming != nil {
      return String(localized: "\(name) · Review conflict")
    }
    if model.offline {
      return String(localized: "\(name) · Offline")
    }
    if model.error != nil {
      return String(localized: "\(name) · Sync failed")
    }
    if model.dirty || model.saving {
      return String(localized: "\(name) · Syncing…")
    }
    if access == .viewer {
      return String(localized: "\(name) · View only")
    }
    return String(localized: "Team Space · \(name)")
  }

  var access: SpaceAccess {
    guard !closed, model.state?.id == id else { return .unavailable }
    return model.incoming == nil ? model.state?.access ?? .unavailable : .viewer
  }

  init(model: TeamSpaceModel, preferences: UserDefaults = .standard) throws {
    guard let team = model.state else { throw TeamSpaceClient.Failure.invalid }
    self.model = model
    id = team.id
    self.preferences = preferences
    let server = try model.client.configuration().baseURL.absoluteString
    themes = TeamThemePreferences(preferences: preferences, server: server, user: model.client.user)
    switchKey = "teamRules.\(server).\(model.client.user).\(team.id)"
    let switches = preferences.stringArray(forKey: switchKey) ?? []
    enabled = Set(switches.compactMap(UUID.init(uuidString:))).intersection(model.draft.ruleIDs)
    deviceKey = "teamRuleDevices.\(server).\(model.client.user).\(team.id)"
    if
      let data = preferences.data(forKey: deviceKey),
      let saved = try? JSONDecoder().decode(TeamRuleDevices.self, from: data) {
      devices = saved
    }
    store = try TeamWorkspaceStore(space: team.space)
    persistence = PersistenceManager(database: store.database)
    runtime = SpaceRuntimePersistenceClient(persistence: persistence)
    lastAccess = team.access
    projected = model.draft
    try install(projected, enabled: enabled)
  }

  private func install(_ document: TeamDocument, enabled: Set<UUID>) throws {
    try store.install(document, enabled: enabled, devices: devices)
    projected = document
    remember(enabled.intersection(document.ruleIDs))
    try rememberDevices()
  }

  private func rememberDevices() throws {
    let chosen = try store.devices()
    guard chosen != devices else { return }
    devices = chosen
    if chosen == TeamRuleDevices() {
      preferences.removeObject(forKey: deviceKey)
    } else {
      try preferences.set(JSONEncoder().encode(chosen), forKey: deviceKey)
    }
  }

  private func remember(_ ids: Set<UUID>) {
    enabled = ids
    preferences.set(ids.map(\.uuidString), forKey: switchKey)
  }

  static func opened(by user: UUID, in preferences: UserDefaults) -> Set<UUID> {
    let teams = preferences.dictionaryRepresentation().keys.compactMap { key -> UUID? in
      guard key.hasPrefix("teamRules."), key.contains(".\(user).") else { return nil }
      return key.split(separator: ".").last.flatMap { UUID(uuidString: String($0)) }
    }
    return Set(teams)
  }

  func rulesCommitted(restoring: Bool = false) throws {
    let space = id
    do {
      let (document, switches) = try persistence.database.read { db in
        let local = try RuleReads.activeRules(forSpace: space, db: db)
        let ids = local.breakpoints.filter(\.isEnabled).map(\.id)
          + local.mapLocal.filter(\.isEnabled).map(\.id)
          + local.rewrite.filter(\.isEnabled).map(\.id)
        return try (TeamDocument.seed(space: space, db: db, workspace: true), Set(ids))
      }
      var update = projected
      update.mapLocal = document.mapLocal
      update.rewrite = document.rewrite
      update.breakpoints = document.breakpoints
      update.schemas = document.schemas
      update.folders = document.folders
      try stage(update, restoring: restoring)
      remember(switches)
      try rememberDevices()
    } catch {
      try install(projected, enabled: enabled)
      throw error
    }
  }

  var writer: WorkspaceStoreClient {
    WorkspaceStoreClient { [weak self] change in
      guard let self else { throw CancellationError() }
      return try await write(change)
    }
  }

  private func write(_ change: WorkspaceWrite) throws -> WorkspaceWriteResult {
    guard access.canPersistWorkspaceChanges else { throw WorkspaceMutationError(access: access) }
    let space = id
    let original = projected
    let restoring =
      if case .restoreRequests = change {
        true
      } else {
        false
      }
    let (result, document) = try persistence.database.write { db in
      let value = try WorkspaceWrites.apply(change, db: db)
      var document = original
      document.collections = try TeamDocument.seed(space: space, db: db, workspace: true).collections
      try Self.validateChange(document, from: original, restoring: restoring)
      return (value, document)
    }
    do {
      try stage(document, restoring: restoring)
      return result
    } catch {
      try install(original, enabled: enabled)
      throw error
    }
  }

  private nonisolated static func validateChange(
    _ next: TeamDocument,
    from previous: TeamDocument,
    restoring: Bool,
  ) throws {
    try next.validate(publishing: false)
    guard !restoring else { return }
    var changes = TeamDocument()
    let old = Dictionary(uniqueKeysWithValues: previous.collections.map { ($0.id, $0) })
    changes.collections = next.collections.compactMap { collection in
      guard let existing = old[collection.id] else { return collection }
      var delta = collection
      if delta.headers == existing.headers {
        delta.headers = nil
      }
      delta.requests.removeAll { existing.requests.contains($0) }
      return delta
    }
    changes.breakpoints = next.breakpoints.filter { !previous.breakpoints.contains($0) }
    changes.mapLocal = next.mapLocal.filter { !previous.mapLocal.contains($0) }
    changes.rewrite = next.rewrite.filter { !previous.rewrite.contains($0) }
    if changes.needsCredentialReview {
      throw TeamDocument.Issue.sensitive
    }
  }

  private func stage(_ document: TeamDocument, restoring: Bool) throws {
    guard document != projected else { return }
    guard access.canPersistWorkspaceChanges, projected == model.draft else { throw TeamSpaceClient.Failure.stale }
    try Self.validateChange(document, from: projected, restoring: restoring)
    model.draft = document
    model.live = true
    do { try model.checkpoint() } catch {
      model.draft = projected
      throw error
    }
    projected = document
    enqueue()
  }

  func start() {
    guard watcher == nil, !closed else { return }
    let client = model.client
    let team = id
    watcher = Task { [weak self] in
      while !Task.isCancelled {
        do { try await client.watch(team) { [weak self] in await self?.refresh() } }
        catch {
          if Task.isCancelled {
            return
          }
        }
        try? await Task.sleep(for: .seconds(5))
      }
    }
    poller = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(5))
        if !Task.isCancelled {
          await self?.refresh()
        }
      }
    }
    enqueue()
  }

  var sending: Bool {
    sender != nil
  }

  func finishSending() async {
    await sender?.value
  }

  func close() {
    closed = true
    watcher?.cancel()
    poller?.cancel()
    sender?.cancel()
    changed = nil
  }

  private func enqueue() {
    guard !closed, model.dirty, model.live, model.incoming == nil, !model.offline, sender == nil else { return }
    sender = Task { [weak self] in
      guard let self else { return }
      defer { sender = nil }
      while
        !Task.isCancelled, !closed, model.dirty, model.live, !model.offline,
        !model.busy, !model.saving, model.composingRule == nil, model.incoming == nil {
        await model.sendLiveEdits()
        reconcile()
        if model.dirty {
          try? await Task.sleep(for: .milliseconds(250))
        }
      }
    }
  }

  func refresh(includeMembers: Bool = false) async {
    guard !closed else { return }
    await model.refresh(id, includeMembers: includeMembers)
    reconcile()
    enqueue()
  }

  func reconcile() {
    guard !closed else { return }
    if model.state == nil {
      preferences.removeObject(forKey: switchKey)
      changed?()
      return
    }
    guard model.draft != projected || lastAccess != access else { return }
    do {
      if model.draft != projected {
        try install(model.draft, enabled: enabled)
      }
      lastAccess = access
      changed?()
    } catch {
      model.error = error.localizedDescription
    }
  }
}
