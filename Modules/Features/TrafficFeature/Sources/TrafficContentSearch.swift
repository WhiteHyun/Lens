import Foundation
import Observation
import ProxyEngine

struct TrafficSearchAnswers: Equatable {
  private(set) var conditions: [TrafficSearchCondition]
  private var indexes: [TrafficSearchCondition: Int]
  private var rows: [UUID: [TrafficSearchAnswer]] = [:]
  private(set) var unfinishedIDs: Set<UUID> = []

  init(conditions: [TrafficSearchCondition] = []) {
    self.conditions = conditions
    indexes = Dictionary(conditions.enumerated().map { ($1, $0) }) { first, _ in first }
  }

  func answer(_ condition: TrafficSearchCondition, for id: UUID) -> TrafficSearchAnswer? {
    guard let index = indexes[condition], let row = rows[id] else { return nil }
    return row[index]
  }

  func hasAnswers(for id: UUID) -> Bool {
    rows[id] != nil
  }

  func covers(_ conditions: [TrafficSearchCondition]) -> Bool {
    conditions.allSatisfy { indexes[$0] != nil }
  }

  func hasSameConditions(as conditions: [TrafficSearchCondition]) -> Bool {
    Set(conditions) == Set(self.conditions)
  }

  @discardableResult
  mutating func record(_ matches: [TrafficSearchMatch], asked: [TrafficSearchCondition]) -> Set<UUID> {
    guard !conditions.isEmpty else { return [] }
    var positions = [Int]()
    positions.reserveCapacity(conditions.count)
    for condition in conditions {
      guard let position = asked.firstIndex(of: condition) else { return [] }
      positions.append(position)
    }
    var changed = Set<UUID>()
    for match in matches where match.answers.count == asked.count {
      let row = positions.map { match.answers[$0] }
      if rows[match.id] != row {
        set(row, for: match.id)
        changed.insert(match.id)
      }
    }
    return changed
  }

  private mutating func set(_ row: [TrafficSearchAnswer]?, for id: UUID) {
    rows[id] = row
    if row?.contains(.unfinished) == true {
      unfinishedIDs.insert(id)
    } else {
      unfinishedIDs.remove(id)
    }
  }

  mutating func narrow(to conditions: [TrafficSearchCondition]) {
    var kept = [TrafficSearchCondition]()
    var positions = [Int]()
    for condition in conditions where !kept.contains(condition) {
      guard let position = indexes[condition] else { continue }
      kept.append(condition)
      positions.append(position)
    }
    guard kept != self.conditions else { return }
    let narrowed = kept.isEmpty ? [:] : rows.mapValues { row in positions.map { row[$0] } }
    self = TrafficSearchAnswers(conditions: kept)
    rows = narrowed
    unfinishedIDs = Set(narrowed.lazy.filter { $0.value.contains(.unfinished) }.map(\.key))
  }

  mutating func remove(_ ids: some Sequence<UUID>) {
    for id in ids {
      set(nil, for: id)
    }
  }

  mutating func keep(only ids: Set<UUID>) {
    rows = rows.filter { ids.contains($0.key) }
    unfinishedIDs.formIntersection(ids)
  }
}

@MainActor
@Observable
public final class TrafficContentSearch {
  typealias Ask = @MainActor ([TrafficSearchCondition], [UUID]) async -> [TrafficSearchMatch]?

  struct Progress: Equatable {
    let searched: Int
    let total: Int
  }

  static let chunkSize = 500
  static let progressDelay: Duration = .milliseconds(150)

  private(set) var appliedFilter: TrafficFilter = .init()
  private(set) var appliedRevision = 0
  private(set) var answeredRevision = 0
  private(set) var progress: Progress?
  private(set) var isStopped = false

  @ObservationIgnored private(set) var answers: TrafficSearchAnswers = .init()
  @ObservationIgnored private var wantedFilter: TrafficFilter = .init()
  @ObservationIgnored private var pending: PendingSearch?
  @ObservationIgnored private var stale: StaleRows = .init()
  @ObservationIgnored private var answeredIDs: Set<UUID> = []
  @ObservationIgnored private var listVersion = -1
  @ObservationIgnored private var lastSearchID = 0
  @ObservationIgnored private var worker: Task<Void, Never>?
  @ObservationIgnored private var ask: Ask = { _, _ in nil }
  @ObservationIgnored private var asked: Question?
  @ObservationIgnored private var leftWhileAsked: Set<UUID> = []
  @ObservationIgnored private var missedRows = false
  @ObservationIgnored private var coreIsSilent = false

  public init() {
  }

  @discardableResult
  func update(filter: TrafficFilter, capture: TrafficStore, ask: @escaping Ask) -> Bool {
    self.ask = ask
    var appliedNow = false
    let changes = capture.trafficListChanges(since: listVersion)
    listVersion = changes.version
    if changes.requiresFullReload {
      appliedNow = captureReloaded(capture)
    } else if !changes.changedTransactionIDs.isEmpty {
      rowsChanged(changes.changedTransactionIDs, in: capture)
    }
    if filter != wantedFilter {
      wantedFilter = filter
      appliedNow = filterChanged(in: capture) || appliedNow
    }
    startWorking()
    noteWhetherStopped()
    return appliedNow
  }

  func takeAnsweredIDs() -> Set<UUID> {
    defer { answeredIDs.removeAll() }
    return answeredIDs
  }

  func awaitsAnswer(for id: UUID) -> Bool {
    if pending != nil || answeredIDs.contains(id) {
      return true
    }
    guard !answers.conditions.isEmpty, !answers.hasAnswers(for: id) else { return false }
    if stale.contains(id) {
      return true
    }
    guard let asked, asked.search == nil else { return false }
    return asked.ids.contains(id)
  }

  private func filterChanged(in capture: TrafficStore) -> Bool {
    let conditions = wantedFilter.searchConditions
    if answers.covers(conditions) {
      pending = nil
      progress = nil
      answers.narrow(to: conditions)
      if conditions.isEmpty {
        stale.removeAll()
      }
      appliedFilter = wantedFilter
      return true
    }
    if var search = pending, search.answers.hasSameConditions(as: conditions) {
      search.filter = wantedFilter
      pending = search
      return false
    }
    return beginSearch(for: wantedFilter, conditions: conditions, in: capture)
  }

  private func rowsChanged(_ ids: Set<UUID>, in capture: TrafficStore) {
    var present = [UUID]()
    var gone = [UUID]()
    for id in ids {
      if capture.transaction(byId: id) == nil {
        gone.append(id)
      } else {
        present.append(id)
      }
    }
    answers.remove(gone)
    pending?.answers.remove(gone)
    if asked != nil {
      leftWhileAsked.formUnion(gone)
    }
    if !answers.conditions.isEmpty {
      stale.append(present)
    }
    pending?.changed.formUnion(present)
  }

  private func captureReloaded(_ capture: TrafficStore) -> Bool {
    missedRows = false
    coreIsSilent = false
    let ids = capture.transactions.reversed().map(\.id)
    let kept = Set(ids)
    answers.keep(only: kept)
    if let asked {
      leftWhileAsked.formUnion(asked.ids.filter { !kept.contains($0) })
    }
    stale.removeAll()
    if let search = pending {
      return beginSearch(for: search.filter, conditions: search.answers.conditions, in: capture)
    }
    if wantedFilter != appliedFilter {
      return filterChanged(in: capture)
    }
    if !answers.conditions.isEmpty {
      stale.append(ids)
    }
    return false
  }

  private func beginSearch(
    for filter: TrafficFilter,
    conditions: [TrafficSearchCondition],
    in capture: TrafficStore,
  ) -> Bool {
    let ids = capture.transactions.reversed().map(\.id)
    progress = nil
    guard !ids.isEmpty else {
      pending = nil
      answers = TrafficSearchAnswers(conditions: conditions)
      stale.removeAll()
      appliedFilter = filter
      return true
    }
    lastSearchID += 1
    let id = lastSearchID
    pending = PendingSearch(id: id, filter: filter, answers: TrafficSearchAnswers(conditions: conditions), ids: ids)
    Task { [weak self] in
      try? await Task.sleep(for: Self.progressDelay)
      self?.showProgress(ofSearch: id)
    }
    return false
  }

  private func showProgress(ofSearch id: Int) {
    guard let search = pending, search.id == id else { return }
    progress = search.progress
  }

  private struct Question {
    let search: Int?
    let conditions: [TrafficSearchCondition]
    let ids: [UUID]
  }

  private func startWorking() {
    guard worker == nil, pending != nil || !stale.isEmpty else { return }
    worker = Task { [weak self] in await self?.work() }
  }

  private func work() async {
    while let question = nextQuestion() {
      asked = question
      leftWhileAsked.removeAll()
      var matches = await ask(question.conditions, question.ids)
      asked = nil
      if !leftWhileAsked.isEmpty {
        matches = matches?.filter { !leftWhileAsked.contains($0.id) }
      }
      receive(matches, for: question)
    }
    worker = nil
  }

  private func nextQuestion() -> Question? {
    if !answers.conditions.isEmpty, let ids = stale.next(Self.chunkSize) {
      return Question(search: nil, conditions: answers.conditions, ids: ids)
    }
    guard var search = pending else { return nil }
    if let ids = search.nextChunk(Self.chunkSize) {
      pending = search
      return Question(search: search.id, conditions: search.answers.conditions, ids: ids)
    }
    apply(search)
    return nextQuestion()
  }

  private func receive(_ matches: [TrafficSearchMatch]?, for question: Question) {
    defer { noteWhetherStopped() }
    coreIsSilent = matches == nil
    guard let id = question.search else {
      guard let matches else {
        stale.removeAll()
        missedRows = true
        answeredRevision += 1
        return
      }
      let changed = answers.record(matches, asked: question.conditions)
      if !changed.isEmpty {
        answeredIDs.formUnion(changed)
        answeredRevision += 1
      }
      return
    }
    guard var search = pending, search.id == id else { return }
    guard let matches else {
      pending = nil
      progress = nil
      answeredRevision += 1
      return
    }
    search.answers.record(matches, asked: question.conditions)
    search.searched = min(search.searched + question.ids.count, search.ids.count)
    pending = search
    if progress != nil {
      progress = search.progress
    }
  }

  private func apply(_ search: PendingSearch) {
    answers = search.answers
    appliedFilter = search.filter
    stale.removeAll()
    stale.append(Array(search.changed))
    answeredIDs.removeAll()
    pending = nil
    progress = nil
    appliedRevision += 1
    noteWhetherStopped()
  }

  private func noteWhetherStopped() {
    let isStopped = (pending == nil && wantedFilter != appliedFilter)
      || (pending != nil && coreIsSilent)
      || (missedRows && !answers.conditions.isEmpty)
    if isStopped != self.isStopped {
      self.isStopped = isStopped
    }
  }
}

private struct PendingSearch {
  let id: Int
  var filter: TrafficFilter
  var answers: TrafficSearchAnswers
  let ids: [UUID]
  private var nextIndex = 0
  var searched = 0
  var changed: Set<UUID> = []
  private var askedChanged = false

  init(id: Int, filter: TrafficFilter, answers: TrafficSearchAnswers, ids: [UUID]) {
    self.id = id
    self.filter = filter
    self.answers = answers
    self.ids = ids
  }

  var progress: TrafficContentSearch.Progress {
    TrafficContentSearch.Progress(searched: searched, total: ids.count)
  }

  mutating func nextChunk(_ size: Int) -> [UUID]? {
    if nextIndex < ids.count {
      let chunk = Array(ids[nextIndex ..< min(nextIndex + size, ids.count)])
      nextIndex += chunk.count
      return chunk
    }
    guard !askedChanged else { return nil }
    askedChanged = true
    guard !changed.isEmpty else { return nil }
    defer { changed.removeAll() }
    return Array(changed)
  }
}

private struct StaleRows {
  private var ids: [UUID] = []
  private var waiting: Set<UUID> = []

  var isEmpty: Bool {
    ids.isEmpty
  }

  func contains(_ id: UUID) -> Bool {
    waiting.contains(id)
  }

  mutating func append(_ new: [UUID]) {
    for id in new where waiting.insert(id).inserted {
      ids.append(id)
    }
  }

  mutating func next(_ count: Int) -> [UUID]? {
    guard !ids.isEmpty else { return nil }
    let chunk = Array(ids.prefix(count))
    ids.removeFirst(chunk.count)
    waiting.subtract(chunk)
    return chunk
  }

  mutating func removeAll() {
    ids.removeAll()
    waiting.removeAll()
  }
}
