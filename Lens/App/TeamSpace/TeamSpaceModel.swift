import Foundation
import LensAccountClient
import LensDatabase
import LensFoundation
import Observation
import ProxyEngine

@MainActor @Observable
final class TeamSpaceModel {
  let client: TeamSpaceClient
  let host: UUID
  private let root: URL?
  var teams: [TeamState] = []
  var state: TeamState?
  var draft: TeamDocument = .init()
  var incoming: TeamState?
  var issuedInviteFor: UUID?
  var busy = false
  var error: String?
  var offline = false
  var live = false
  var saving = false
  var keepOffline = false
  @ObservationIgnored var composingRule: UUID? {
    didSet {
      if composingRule == nil {
        drainRefresh()
      }
    }
  }

  private var submitted: TeamDocument?
  private var refreshing = false
  @ObservationIgnored private var pendingRefresh: UUID?
  @ObservationIgnored private var pendingMembers: UUID?
  @ObservationIgnored private var textStore: TeamTextStore = .init()

  func updateMock(_ rule: MapLocalRule) {
    guard
      let state, state.role != .viewer, incoming?.role != .viewer,
      let index = draft.mapLocal.firstIndex(where: { $0.id == rule.id })
    else { return }
    draft.mapLocal[index] = rule
    textStore.update(draft, from: state)
  }

  var dirty: Bool {
    state?.document.map { $0 != draft } ?? false
  }

  convenience init(user: UUID, host: UUID, session: AuthSessionStore) {
    self.init(client: TeamSpaceClient(user: user, session: session), host: host)
  }

  init(client: TeamSpaceClient, host: UUID, root: URL? = nil) {
    self.client = client
    self.host = host
    self.root = root
  }

  private var journal: TeamDraftJournal {
    get throws {
      try TeamDraftJournal(root: root, backend: client.configuration().baseURL, user: client.user, host: host)
    }
  }

  func checkpoint() throws {
    guard let state, state.role != .viewer, incoming?.role != .viewer else { return }
    textStore.update(draft, from: state)
    let base = TeamState(
      id: state.id,
      name: state.name,
      role: state.role,
      revision: state.revision,
      latest: state.latest,
      document: state.document,
      members: nil,
      textRuns: state.textRuns,
    )
    try journal.write(.init(
      base: base,
      draft: draft,
      live: live,
      submitted: submitted,
      keepOffline: keepOffline,
      textRuns: textStore.layouts,
    ))
  }

  func run(_ work: () async throws -> Void) async {
    guard !busy, !saving else { return }
    busy = true
    error = nil
    defer { busy = false; drainRefresh() }
    do { try await work() }
    catch is CancellationError { return }
    catch { self.error = error.localizedDescription }
  }

  func load(prefer team: UUID?) async throws {
    let local = try journal
    let cached = try local.ids()
    do {
      teams = try await client.call("list")
    } catch where Self.isUnavailable(error) {
      teams = try cached.compactMap { try local.read($0)?.base }
      guard let first = teams.first(where: { $0.id == team }) ?? teams.first else { throw error }
      try restore(first.id, from: local, remote: nil)
      return
    }
    for id in cached where !teams.contains(where: { $0.id == id }) {
      try local.remove(id)
    }
    if let first = teams.first(where: { $0.id == team }) ?? teams.first {
      try await select(first.id)
    } else {
      clear()
    }
  }

  func select(_ team: UUID) async throws {
    let local = try journal
    let result: TeamState
    do { result = try await client.call("get", team: team) }
    catch where Self.isUnavailable(error) {
      guard try local.read(team) != nil else { throw error }
      try restore(team, from: local, remote: nil)
      return
    } catch TeamSpaceClient.Failure.denied {
      try forgetTeam(team)
      throw TeamSpaceClient.Failure.denied
    }
    try restore(team, from: local, remote: result)
  }

  private func restore(_ team: UUID, from local: TeamDraftJournal, remote: TeamState?) throws {
    let saved = try local.read(team)
    guard let base = saved?.base ?? remote, base.id == team else { throw TeamSpaceClient.Failure.invalid }
    try accept(base)
    live = saved?.live ?? false
    keepOffline = saved?.keepOffline ?? false
    if let saved {
      draft = saved.draft
      submitted = saved.submitted
      textStore.restore(draft, layouts: saved.textRuns)
      if let remote {
        try reconcile(remote)
      } else {
        offline = true
      }
    }
  }

  func create(name: String, document: TeamDocument) async throws {
    try document.validate(publishing: false)
    let result: TeamState = try await client.call("create", payload: TeamSpaceClient.Create(name: name, document: document))
    try accept(result)
    AppTelemetry.record(.teamShared)
    keepOffline = false
    live = false
  }

  func save() async throws {
    do {
      try await saveDraft()
    } catch {
      if !(error is CancellationError), !Task.isCancelled {
        AppTelemetry.record(.teamSyncFailed)
      }
      throw error
    }
  }

  private func saveDraft() async throws {
    guard let state, state.role != .viewer, incoming == nil else { throw TeamSpaceClient.Failure.stale }
    let sending = draft
    try sending.validate(publishing: false)
    submitted = sending
    try checkpoint()
    do {
      let result: TeamState
      let layouts = textStore.serverLayouts
      if state.textRuns != nil, !layouts.isEmpty {
        let body = TeamSpaceClient.Draft(document: sending, textRuns: layouts)
        result = try await client.call("save_text", team: state.id, payload: body, revision: state.revision)
      } else {
        result = try await client.call("save", team: state.id, payload: sending, revision: state.revision)
      }
      guard self.state?.id == state.id else { return }
      let current = draft
      let working = textStore
      try accept(result)
      if current != sending {
        draft = current
        textStore = working
      }
      try checkpoint()
    } catch TeamSpaceClient.Failure.stale {
      let next: TeamState = try await client.call("get", team: state.id)
      guard self.state?.id == state.id else { return }
      try reconcile(next)
      if dirty, !live {
        throw TeamSpaceClient.Failure.stale
      }
    } catch TeamSpaceClient.Failure.denied {
      do {
        let next: TeamState = try await client.call("get", team: state.id)
        try reconcile(next)
      } catch TeamSpaceClient.Failure.denied {
        try forgetTeam(state.id)
      }
      throw TeamSpaceClient.Failure.denied
    } catch where Self.isUnavailable(error) {
      offline = true
      try checkpoint()
      throw error
    }
  }

  func sendLiveEdits() async {
    guard live, !offline, !busy, !saving, dirty, incoming == nil, composingRule == nil else { return }
    saving = true
    defer { saving = false; drainRefresh() }
    do {
      try await save()
      error = nil
    } catch is CancellationError {
      return
    } catch where Self.isUnavailable(error) {
      offline = true
    } catch {
      self.error = error.localizedDescription
      live = false
      try? checkpoint()
    }
  }

  func publish() async throws {
    guard let state, state.role == .owner, !dirty, incoming == nil, !offline else { throw TeamSpaceClient.Failure.stale }
    try draft.validate(publishing: true)
    let result: TeamState = try await client.call("publish", team: state.id, revision: state.revision)
    try accept(result)
    try checkpoint()
  }

  func member(_ user: String, role: String) async throws {
    guard let state, state.role == .owner, let id = UUID(uuidString: user), !dirty, !offline else {
      throw TeamSpaceClient.Failure.invalid
    }
    let member = TeamSpaceClient.Member(userID: id, role: role)
    let result: TeamState = try await client.call(role == "revoke" ? "revoke" : "grant", team: state.id, payload: member)
    guard self.state?.id == state.id else { throw TeamSpaceClient.Failure.stale }
    try reconcile(result)
  }

  func showOwnName(_ profile: LensProfile) {
    guard let index = state?.people?.firstIndex(where: { $0.id == client.user }) else { return }
    state?.people?[index].name = profile.name
    state?.people?[index].emoji = profile.emoji
  }

  func release(_ version: Int, replacing pin: TeamPin?) async throws -> TeamPin {
    guard let state, version > 0, version <= state.latest else { throw TeamSpaceClient.Failure.invalid }
    let doc: TeamDocument = try await client.call("release", team: state.id, version: version)
    return try TeamPin(team: state.id, name: state.name, version: version, document: doc, replacing: pin)
  }

  private func accept(_ result: TeamState) throws {
    guard let document = result.document else { throw TeamSpaceClient.Failure.invalid }
    try document.validate(publishing: false)
    if let i = teams.firstIndex(where: { $0.id == result.id }) {
      teams[i] = result
    } else {
      teams.append(result)
    }
    state = result
    draft = document
    textStore.restore(document, layouts: result.textRuns)
    incoming = nil
    submitted = nil
    offline = false
  }

  func resolve(_ document: TeamDocument, against revision: Int) throws {
    guard let next = incoming, next.role != .viewer, next.revision == revision else {
      throw TeamSpaceClient.Failure.stale
    }
    try document.validate(publishing: false)
    let disconnected = offline
    try accept(next)
    offline = disconnected
    draft = document
    live = false
    try checkpoint()
  }

  func reload() throws {
    let disconnected = offline
    if let next = incoming ?? state {
      try accept(next)
      if next.role == .viewer {
        try journal.remove(next.id)
      }
    }
    offline = disconnected
    error = nil
    try checkpoint()
  }

  private func clear() {
    state = nil
    textStore = TeamTextStore()
    draft = TeamDocument()
    incoming = nil
    submitted = nil
    live = false
    keepOffline = false
    offline = false
  }

  func forgetTeam(_ team: UUID) throws {
    if state?.id == team {
      clear()
    }
    teams.removeAll { $0.id == team }
    try journal.remove(team)
  }

  private func reconcile(_ next: TeamState) throws {
    guard
      let base = state, next.id == base.id, next.revision >= base.revision, next.latest >= base.latest,
      let before = base.document, let remote = next.document
    else { throw TeamSpaceClient.Failure.stale }
    // AppKit: NSTextView owns the marked range until the IME commits, so its text can't be replaced before that.
    guard composingRule == nil || next.role == .viewer else {
      pendingRefresh = next.id
      return
    }
    offline = false
    if next.role == .viewer {
      live = false
      keepOffline = false
      try journal.remove(next.id)
      if dirty, draft != remote {
        incoming = next
        return
      }
    }
    let ancestor = submitted == remote ? remote : before
    try remote.validate(publishing: false)
    var working = textStore
    working.update(draft, from: base)
    guard let merged = working.merge(base: ancestor, local: draft, incoming: next) else {
      incoming = next
      live = false
      try checkpoint()
      return
    }
    try accept(next)
    draft = merged
    textStore = working
    try checkpoint()
  }

  private static func isUnavailable(_ error: any Error) -> Bool {
    if case TeamSpaceClient.Failure.unavailable = error {
      return true
    }
    return (error as? URLError).map { $0.code != .cancelled } ?? false
  }

  private func drainRefresh() {
    guard !busy, !saving, !refreshing, composingRule == nil, let team = pendingRefresh else { return }
    pendingRefresh = nil
    let includeMembers = pendingMembers == team
    pendingMembers = nil
    Task { [weak self] in await self?.refresh(team, includeMembers: includeMembers) }
  }

  private func canApplyRefresh(to base: TeamState) -> Bool {
    guard state?.id == base.id else { return false }
    guard !busy, !saving, state?.revision == base.revision else {
      pendingRefresh = base.id
      return false
    }
    return true
  }

  func refresh(_ team: UUID, includeMembers: Bool = false) async {
    guard let base = state, base.id == team else { return }
    guard !busy, !saving, !refreshing else {
      if includeMembers {
        pendingMembers = team
      }
      pendingRefresh = team
      return
    }
    refreshing = true
    defer { refreshing = false; drainRefresh() }
    do {
      if !includeMembers {
        let head: TeamState = try await client.call("head", team: team)
        guard canApplyRefresh(to: base) else { return }
        guard
          offline || head.revision != base.revision || head.latest != base.latest
          || head.role != base.role || head.cursorRoom != base.cursorRoom
        else { return }
      }
      let next: TeamState = try await client.call("get", team: team)
      guard canApplyRefresh(to: base) else { return }
      try reconcile(next)
    } catch TeamSpaceClient.Failure.denied {
      guard state?.id == team else { return }
      do { try forgetTeam(team) } catch { self.error = error.localizedDescription; return }
      error = TeamSpaceClient.Failure.denied.localizedDescription
    } catch {
      if !Task.isCancelled {
        if Self.isUnavailable(error) {
          offline = true
        } else {
          self.error = error.localizedDescription
        }
      }
    }
  }
}
