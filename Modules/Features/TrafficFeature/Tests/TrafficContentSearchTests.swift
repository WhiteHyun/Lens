import Foundation
import Testing
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
private final class FakeSearchCore {
  struct Question: Equatable {
    let conditions: [TrafficSearchCondition]
    let ids: [UUID]
  }

  var responses: [UUID: String] = [:]
  var unfinished: Set<UUID> = []
  var questions: [Question] = []
  var holdsAnswers = false
  var isGone = false
  private var held: [CheckedContinuation<Void, Never>] = []

  var ask: TrafficContentSearch.Ask {
    { [self] conditions, ids in
      questions.append(Question(conditions: conditions, ids: ids))
      if holdsAnswers {
        await withCheckedContinuation { held.append($0) }
      }
      guard !isGone else { return nil }
      return ids.compactMap { id in
        responses[id].map { text in
          guard !unfinished.contains(id) else {
            return TrafficSearchMatch(id: id, answers: conditions.map { _ in .unfinished })
          }
          let subject = TrafficSearchSubject(
            responseHeaders: [("Content-Type", "text/plain")],
            responseBody: Data(text.utf8),
          )
          return TrafficSearchMatch(id: id, answers: conditions.map { $0.answer(for: subject) })
        }
      }
    }
  }

  func releaseOne() async {
    for _ in 0 ..< 1000 where held.isEmpty {
      await Task.yield()
    }
    guard !held.isEmpty else { return }
    held.removeFirst().resume()
  }
}

@MainActor
struct TrafficContentSearchTests {
  private let capture: TrafficStore = .init()
  private let core: FakeSearchCore = .init()
  private let search: TrafficContentSearch = .init()
  private var version = 0

  private static func filter(_ query: String, scope: TrafficScope = .all) -> TrafficFilter {
    TrafficFilter(scope: scope, rules: FilterQueryLanguage.parse(query))
  }

  private static func row(_ index: Int, id: UUID = UUID()) -> HttpTransaction {
    HttpTransaction(
      id: id,
      sequenceNumber: index,
      method: "GET",
      url: URL(string: "https://api.example.com/items/\(index)")!,
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
  }

  @discardableResult
  private mutating func capture(
    _ texts: [String],
    startingAt index: Int = 0,
    isFullSnapshot: Bool = false,
  ) -> [UUID] {
    let rows = texts.enumerated().map { Self.row(index + $0.offset) }
    for (row, text) in zip(rows, texts) {
      core.responses[row.id] = text
    }
    send(rows, isFullSnapshot: isFullSnapshot)
    return rows.map(\.id)
  }

  private mutating func send(_ rows: [HttpTransaction], removing removed: Set<UUID> = [], isFullSnapshot: Bool = false) {
    version += 1
    capture.apply(TrafficMirrorBatch(
      version: version,
      isFullSnapshot: isFullSnapshot,
      rows: rows.map(TrafficRow.init),
      removedIDs: removed,
      isPaused: false,
    ))
  }

  @discardableResult
  private func update(_ filter: TrafficFilter) -> Bool {
    search.update(filter: filter, capture: capture, ask: core.ask)
  }

  private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0 ..< 2000 where !condition() {
      await Task.yield()
    }
  }

  private func answer(_ query: String, for id: UUID) -> TrafficSearchAnswer? {
    search.answers.answer(FilterQueryLanguage.parse(query).searchConditions[0], for: id)
  }

  @Test
  mutating func `a filter with nothing to ask is the list's at once`() {
    capture(["a", "b"])
    let filter = Self.filter("method:GET status>=400", scope: .errors)

    #expect(update(filter))

    #expect(search.appliedFilter == filter)
    #expect(core.questions.isEmpty)
    #expect(search.progress == nil)
  }

  @Test
  mutating func `a new search condition keeps the list's filter until every row is answered`() async {
    let ids = capture((0 ..< 1200).map { $0 == 700 ? "needle" : "hay \($0)" })
    let shown = Self.filter("method:GET")
    update(shown)
    core.holdsAnswers = true
    let wanted = Self.filter("method:GET resp-body~needle")

    #expect(!update(wanted))
    await core.releaseOne()
    await core.releaseOne()

    #expect(search.appliedFilter == shown)
    #expect(search.appliedRevision == 0)
    #expect(answer("resp-body~needle", for: ids[700]) == nil)

    await core.releaseOne()
    await waitUntil { search.appliedRevision == 1 }

    #expect(search.appliedFilter == wanted)
    #expect(search.appliedRevision == 1)
    #expect(answer("resp-body~needle", for: ids[700]) == .met)
    #expect(answer("resp-body~needle", for: ids[0]) == .notMet)
    #expect(core.questions.map(\.ids.count) == [500, 500, 200])
    #expect(core.questions[0].ids.first == ids.last)
    #expect(core.questions[2].ids.last == ids.first)
    #expect(search.progress == nil)
  }

  @Test
  mutating func `text searched in bodies is asked of the core, and the list waits for the answers`() async {
    let ids = capture(["needle", "hay"])
    core.holdsAnswers = true
    let wanted = TrafficFilter(searchText: "needle", searchTarget: .bodies)

    #expect(!update(wanted))
    #expect(search.appliedFilter == TrafficFilter())
    await core.releaseOne()
    await waitUntil { search.appliedRevision == 1 }

    #expect(search.appliedFilter == wanted)
    #expect(core.questions.map(\.conditions) == [wanted.searchConditions])
    #expect(search.answers.answer(wanted.searchConditions[0], for: ids[0]) == .met)
    #expect(search.answers.answer(wanted.searchConditions[0], for: ids[1]) == .notMet)
  }

  @Test
  mutating func `going back to the URL and host applies at once and asks the core nothing`() async {
    capture(["needle"])
    update(TrafficFilter(searchText: "needle", searchTarget: .bodies))
    await waitUntil { search.appliedRevision == 1 }
    let urlSearch = TrafficFilter(searchText: "needle")

    #expect(update(urlSearch))
    #expect(search.appliedFilter == urlSearch)
    #expect(core.questions.count == 1)
  }

  @Test
  mutating func `a change that asks nothing new rides along with the search under way`() async {
    capture(["needle", "hay"])
    core.holdsAnswers = true
    update(Self.filter("resp-body~needle"))
    let narrowed = Self.filter("resp-body~needle", scope: .errors)

    #expect(!update(narrowed))
    #expect(search.appliedFilter == TrafficFilter())
    await core.releaseOne()
    await waitUntil { search.appliedRevision == 1 }

    #expect(search.appliedFilter == narrowed)
    #expect(core.questions.count == 1)
  }

  @Test
  mutating func `another search condition starts the search over, and the old answers are not used`() async {
    let ids = capture(["needle", "hay"])
    core.holdsAnswers = true
    update(Self.filter("resp-body~needle"))
    let other = Self.filter("resp-body~hay")
    update(other)

    await core.releaseOne()
    await core.releaseOne()
    await waitUntil { search.appliedRevision == 1 }

    #expect(search.appliedFilter == other)
    #expect(search.appliedRevision == 1)
    #expect(answer("resp-body~hay", for: ids[1]) == .met)
    #expect(answer("resp-body~needle", for: ids[0]) == nil)
  }

  @Test
  mutating func `dropping a condition asks nothing and lets its answers go`() async {
    let ids = capture(["needle", "hay"])
    update(Self.filter("resp-body~needle OR resp-body~hay"))
    await waitUntil { search.appliedRevision == 1 }
    let questions = core.questions.count
    let one = Self.filter("resp-body~hay")

    #expect(update(one))

    #expect(search.appliedFilter == one)
    #expect(core.questions.count == questions)
    #expect(search.answers.conditions == one.rules.searchConditions)
    #expect(answer("resp-body~hay", for: ids[1]) == .met)
    #expect(answer("resp-body~needle", for: ids[0]) == nil)

    #expect(update(TrafficFilter()))
    capture(["more"], startingAt: 2)
    update(TrafficFilter())
    await waitUntil { false }
    #expect(core.questions.count == questions)
  }

  @Test
  func `a filter on an empty capture is the list's at once`() {
    let filter = Self.filter("resp-body~needle")

    #expect(update(filter))

    #expect(search.appliedFilter == filter)
    #expect(core.questions.isEmpty)
  }

  @Test
  mutating func `rows that change during a search are asked about once more before the filter changes`() async {
    let first = capture(["hay", "hay"])
    core.holdsAnswers = true
    let wanted = Self.filter("resp-body~needle")
    update(wanted)
    let late = capture(["needle"], startingAt: 2)
    update(wanted)

    await core.releaseOne()
    #expect(search.appliedFilter == TrafficFilter())
    await core.releaseOne()
    await waitUntil { search.appliedRevision == 1 }

    #expect(core.questions.map(\.ids) == [first.reversed(), late])
    #expect(search.appliedFilter == wanted)
    #expect(answer("resp-body~needle", for: late[0]) == .met)
  }

  @Test
  mutating func `a new row has no answer until the core gives one`() async {
    capture(["hay"])
    let filter = Self.filter("resp-body!~needle")
    update(filter)
    await waitUntil { search.appliedRevision == 1 }
    core.holdsAnswers = true

    let new = capture(["more hay"], startingAt: 1)
    #expect(!update(filter))

    #expect(answer("resp-body!~needle", for: new[0]) == nil)
    #expect(search.takeAnsweredIDs().isEmpty)

    await core.releaseOne()
    await waitUntil { search.answeredRevision == 1 }

    #expect(answer("resp-body!~needle", for: new[0]) == .met)
    #expect(search.takeAnsweredIDs() == Set(new))
    #expect(search.takeAnsweredIDs().isEmpty)
    #expect(search.appliedRevision == 1)
  }

  @Test
  mutating func `a row that changes keeps its answer until the new one comes`() async {
    let ids = capture(["needle"])
    let filter = Self.filter("resp-body~needle")
    update(filter)
    await waitUntil { search.appliedRevision == 1 }
    core.holdsAnswers = true

    core.responses[ids[0]] = "hay"
    send([Self.row(0, id: ids[0])])
    update(filter)

    #expect(answer("resp-body~needle", for: ids[0]) == .met)

    await core.releaseOne()
    await waitUntil { search.answeredRevision == 1 }

    #expect(answer("resp-body~needle", for: ids[0]) == .notMet)
    #expect(search.takeAnsweredIDs() == Set(ids))
  }

  @Test
  mutating func `an answer that says the same as before is not news to the list`() async {
    let ids = capture(["needle"])
    let filter = Self.filter("resp-body~needle")
    update(filter)
    await waitUntil { search.appliedRevision == 1 }

    send([Self.row(0, id: ids[0])])
    update(filter)
    await waitUntil { core.questions.count == 2 }
    await waitUntil { false }

    #expect(core.questions.count == 2)
    #expect(search.answeredRevision == 0)
  }

  @Test
  mutating func `a row that left the capture loses its answers`() async {
    let ids = capture(["needle", "needle"])
    let filter = Self.filter("resp-body~needle")
    update(filter)
    await waitUntil { search.appliedRevision == 1 }

    send([], removing: [ids[0]])
    update(filter)

    #expect(answer("resp-body~needle", for: ids[0]) == nil)
    #expect(answer("resp-body~needle", for: ids[1]) == .met)
  }

  @Test
  mutating func `an answer for a row that left while the core was asked is not kept`() async {
    let ids = capture(["needle", "needle"])
    let filter = Self.filter("resp-body~needle")
    update(filter)
    await waitUntil { search.appliedRevision == 1 }
    core.holdsAnswers = true

    core.responses[ids[0]] = "hay"
    core.responses[ids[1]] = "hay"
    send([Self.row(0, id: ids[0]), Self.row(1, id: ids[1])])
    update(filter)
    await waitUntil { core.questions.count == 2 }

    send([], removing: [ids[0]])
    update(filter)
    await core.releaseOne()
    await waitUntil { search.answeredRevision == 1 }

    #expect(answer("resp-body~needle", for: ids[0]) == nil)
    #expect(answer("resp-body~needle", for: ids[1]) == .notMet)
    #expect(search.takeAnsweredIDs() == [ids[1]])
  }

  @Test
  mutating func `an answer for a row that left during a search for a new filter is not kept`() async {
    let ids = capture(["needle", "needle"])
    core.holdsAnswers = true
    let filter = Self.filter("resp-body~needle")
    update(filter)
    await waitUntil { core.questions.count == 1 }

    send([], removing: [ids[0]])
    update(filter)
    await core.releaseOne()
    await waitUntil { search.appliedRevision == 1 }

    #expect(answer("resp-body~needle", for: ids[0]) == nil)
    #expect(answer("resp-body~needle", for: ids[1]) == .met)
  }

  @Test
  mutating func `an answer for a row a fresh capture left out is not kept`() async {
    let ids = capture(["needle", "needle"])
    let filter = Self.filter("resp-body~needle")
    update(filter)
    await waitUntil { search.appliedRevision == 1 }
    core.holdsAnswers = true
    send([Self.row(0, id: ids[0]), Self.row(1, id: ids[1])])
    update(filter)
    await waitUntil { core.questions.count == 2 }

    send([Self.row(1, id: ids[1])], isFullSnapshot: true)
    update(filter)
    await core.releaseOne()
    await core.releaseOne()
    await waitUntil { core.questions.count == 3 }
    await waitUntil { false }

    #expect(core.questions.last?.ids == [ids[1]])
    #expect(answer("resp-body~needle", for: ids[0]) == nil)
    #expect(answer("resp-body~needle", for: ids[1]) == .met)
    #expect(search.answeredRevision == 0)
  }

  @Test
  mutating func `a new row awaits its answer until the core gives one`() async {
    let old = capture(["hay"])
    let filter = Self.filter("resp-body~needle")
    update(filter)
    await waitUntil { search.appliedRevision == 1 }
    core.holdsAnswers = true

    let new = capture(["needle"], startingAt: 1)
    update(filter)

    #expect(search.awaitsAnswer(for: new[0]))
    await waitUntil { core.questions.count == 2 }
    #expect(search.awaitsAnswer(for: new[0]))
    #expect(!search.awaitsAnswer(for: old[0]))
    #expect(!search.awaitsAnswer(for: UUID()))

    await core.releaseOne()
    await waitUntil { search.answeredRevision == 1 }

    #expect(search.awaitsAnswer(for: new[0]))
    #expect(search.takeAnsweredIDs() == [new[0]])
    #expect(!search.awaitsAnswer(for: new[0]))
  }

  @Test
  mutating func `every row awaits a search for a new filter until it ends`() async {
    let ids = capture(["hay"])
    update(Self.filter("method:GET"))
    #expect(!search.awaitsAnswer(for: ids[0]))
    core.holdsAnswers = true

    update(Self.filter("resp-body~needle"))
    #expect(search.awaitsAnswer(for: ids[0]))

    await core.releaseOne()
    await waitUntil { search.appliedRevision == 1 }

    #expect(!search.awaitsAnswer(for: ids[0]))
  }

  @Test
  mutating func `no row awaits a core that stopped answering, and the list is told`() async {
    let ids = capture(["hay"])
    let filter = Self.filter("resp-body~needle")
    update(filter)
    await waitUntil { search.appliedRevision == 1 }
    core.holdsAnswers = true
    core.isGone = true

    let new = capture(["needle"], startingAt: 1)
    update(filter)
    #expect(search.awaitsAnswer(for: new[0]))
    await core.releaseOne()
    await waitUntil { search.answeredRevision == 1 }

    #expect(!search.awaitsAnswer(for: new[0]))
    #expect(search.takeAnsweredIDs().isEmpty)

    update(Self.filter("resp-body~other"))
    #expect(search.awaitsAnswer(for: ids[0]))
    await core.releaseOne()
    await waitUntil { search.answeredRevision == 2 }

    #expect(!search.awaitsAnswer(for: ids[0]))
    #expect(search.takeAnsweredIDs().isEmpty)
    #expect(search.appliedRevision == 1)
  }

  @Test
  mutating func `when the core doesn't answer, the list keeps its filter and the search starts over with the capture`() async {
    capture(["needle", "hay"])
    let shown = Self.filter("method:GET")
    update(shown)
    core.isGone = true
    let wanted = Self.filter("resp-body~needle")

    update(wanted)
    await waitUntil { core.questions.count == 1 }
    await waitUntil { false }

    #expect(search.appliedFilter == shown)
    #expect(search.appliedRevision == 0)
    #expect(search.progress == nil)

    core.isGone = false
    let ids = capture(["needle", "hay"], isFullSnapshot: true)
    update(wanted)
    await waitUntil { search.appliedRevision == 1 }

    #expect(search.appliedFilter == wanted)
    #expect(answer("resp-body~needle", for: ids[0]) == .met)
  }

  @Test
  mutating func `a capture that comes afresh is asked about again while the list keeps the answers it has`() async {
    let ids = capture(["needle", "hay"])
    let filter = Self.filter("resp-body~needle")
    update(filter)
    await waitUntil { search.appliedRevision == 1 }
    core.holdsAnswers = true

    core.responses[ids[1]] = "needle"
    send([Self.row(0, id: ids[0]), Self.row(1, id: ids[1])], isFullSnapshot: true)
    #expect(!update(filter))

    #expect(answer("resp-body~needle", for: ids[0]) == .met)
    #expect(answer("resp-body~needle", for: ids[1]) == .notMet)

    await core.releaseOne()
    await waitUntil { search.answeredRevision == 1 }

    #expect(search.takeAnsweredIDs() == [ids[1]])
    #expect(search.appliedRevision == 1)
  }

  @Test
  mutating func `a search the core stopped answering says so until the capture comes back`() async {
    capture(["needle", "hay"])
    let shown = Self.filter("method:GET")
    update(shown)
    #expect(!search.isStopped)
    core.isGone = true
    let wanted = Self.filter("resp-body~needle")

    update(wanted)
    await waitUntil { search.isStopped }

    #expect(search.isStopped)
    #expect(search.appliedFilter == shown)
    #expect(search.progress == nil)

    update(Self.filter("resp-body~need"))
    #expect(search.isStopped)
    await waitUntil { core.questions.count == 2 }
    await waitUntil { false }
    #expect(search.isStopped)

    core.isGone = false
    capture(["needle", "hay"], isFullSnapshot: true)
    update(wanted)
    #expect(!search.isStopped)
    await waitUntil { search.appliedRevision == 1 }

    #expect(!search.isStopped)
    #expect(search.appliedFilter == wanted)
  }

  @Test
  mutating func `rows of the filter shown that the core left unanswered say the search stopped`() async {
    capture(["hay"])
    let filter = Self.filter("resp-body~needle")
    update(filter)
    await waitUntil { search.appliedRevision == 1 }
    core.isGone = true

    capture(["needle"], startingAt: 1)
    update(filter)
    await waitUntil { search.isStopped }

    #expect(search.isStopped)
    #expect(search.appliedFilter == filter)

    update(Self.filter("method:GET"))
    #expect(!search.isStopped)
  }

  @Test
  mutating func `going back to the filter shown ends a stopped search`() async {
    capture(["needle", "hay"])
    let shown = Self.filter("resp-body~hay")
    update(shown)
    await waitUntil { search.appliedRevision == 1 }
    core.isGone = true

    update(Self.filter("resp-body~needle"))
    await waitUntil { search.isStopped }
    update(shown)

    #expect(!search.isStopped)
    #expect(search.appliedFilter == shown)
  }

  @Test
  mutating func `an answer the core could not finish is kept as such`() async {
    let ids = capture(["needle", "needle"])
    core.unfinished = [ids[0]]

    update(Self.filter("resp-body=~need.e"))
    await waitUntil { search.appliedRevision == 1 }

    #expect(answer("resp-body=~need.e", for: ids[0]) == .unfinished)
    #expect(answer("resp-body=~need.e", for: ids[1]) == .met)
    #expect(search.answers.unfinishedIDs == [ids[0]])
    #expect(!search.isStopped)
  }

  @Test
  mutating func `a search that takes a while says how far it is`() async throws {
    capture((0 ..< 1200).map { "hay \($0)" })
    core.holdsAnswers = true
    update(Self.filter("resp-body~needle"))

    #expect(search.progress == nil)
    for _ in 0 ..< 500 where search.progress == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(search.progress == TrafficContentSearch.Progress(searched: 0, total: 1200))

    await core.releaseOne()
    await waitUntil { search.progress?.searched == 500 }
    #expect(search.progress == TrafficContentSearch.Progress(searched: 500, total: 1200))

    await core.releaseOne()
    await core.releaseOne()
    await waitUntil { search.appliedRevision == 1 }
    #expect(search.progress == nil)
  }
}

struct TrafficSearchAnswersTests {
  private static let conditions = FilterQueryLanguage.parse("resp-body~a req-header:x url=~/v2/").searchConditions

  @Test
  func `answers are read by condition, whatever order they were asked in`() {
    let id = UUID()
    var answers = TrafficSearchAnswers(conditions: Self.conditions)
    let asked = [Self.conditions[2], Self.conditions[0], Self.conditions[1]]

    let changed = answers.record([TrafficSearchMatch(id: id, answers: [.met, .notMet, .unfinished])], asked: asked)

    #expect(changed == [id])
    #expect(answers.answer(Self.conditions[0], for: id) == .notMet)
    #expect(answers.answer(Self.conditions[1], for: id) == .unfinished)
    #expect(answers.answer(Self.conditions[2], for: id) == .met)
    #expect(answers.answer(Self.conditions[0], for: UUID()) == nil)
    #expect(answers.record([TrafficSearchMatch(id: id, answers: [.met, .notMet, .unfinished])], asked: asked).isEmpty)
  }

  @Test
  func `answers to other conditions, and ones cut short, are left out`() {
    let id = UUID()
    var answers = TrafficSearchAnswers(conditions: Array(Self.conditions.prefix(2)))

    #expect(answers.record([TrafficSearchMatch(id: id, answers: [.met])], asked: [Self.conditions[0]]).isEmpty)
    #expect(answers.record([TrafficSearchMatch(id: id, answers: [])], asked: Array(Self.conditions.prefix(2))).isEmpty)

    #expect(answers.answer(Self.conditions[0], for: id) == nil)
  }

  @Test
  func `narrowing keeps the answers of the conditions that stay`() {
    let id = UUID()
    var answers = TrafficSearchAnswers(conditions: Self.conditions)
    answers.record([TrafficSearchMatch(id: id, answers: [.met, .notMet, .met])], asked: Self.conditions)

    #expect(answers.covers([Self.conditions[2], Self.conditions[0]]))
    #expect(answers.covers([]))
    answers.narrow(to: [Self.conditions[2], Self.conditions[0]])

    #expect(answers.conditions == [Self.conditions[2], Self.conditions[0]])
    #expect(answers.answer(Self.conditions[0], for: id) == .met)
    #expect(answers.answer(Self.conditions[2], for: id) == .met)
    #expect(answers.answer(Self.conditions[1], for: id) == nil)
    #expect(!answers.covers(Self.conditions))

    answers.narrow(to: [])
    #expect(answers.conditions.isEmpty)
    #expect(answers.answer(Self.conditions[0], for: id) == nil)
  }

  @Test
  func `rows with an answer the core could not finish are kept track of`() {
    let ids = [UUID(), UUID()]
    var answers = TrafficSearchAnswers(conditions: Self.conditions)
    answers.record(
      [
        TrafficSearchMatch(id: ids[0], answers: [.met, .unfinished, .notMet]),
        TrafficSearchMatch(id: ids[1], answers: [.unfinished, .met, .met]),
      ],
      asked: Self.conditions,
    )
    #expect(answers.unfinishedIDs == Set(ids))

    answers.record([TrafficSearchMatch(id: ids[1], answers: [.notMet, .met, .met])], asked: Self.conditions)
    #expect(answers.unfinishedIDs == [ids[0]])

    answers.narrow(to: [Self.conditions[0], Self.conditions[2]])
    #expect(answers.unfinishedIDs.isEmpty)

    answers.record([TrafficSearchMatch(id: ids[1], answers: [.unfinished, .met, .met])], asked: Self.conditions)
    #expect(answers.unfinishedIDs == [ids[1]])
    answers.keep(only: [ids[0]])
    #expect(answers.unfinishedIDs.isEmpty)

    answers.record([TrafficSearchMatch(id: ids[0], answers: [.unfinished, .met, .met])], asked: Self.conditions)
    answers.remove([ids[0]])
    #expect(answers.unfinishedIDs.isEmpty)
  }
}

@MainActor
struct TrafficListSearchBenchmarkTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_SEARCH_BENCHMARK"] == "1"))
  func `benchmark the list's projection of ten thousand rows with a search filter`() {
    let rows = (0 ..< 10000).map { index in
      let host = "api\(index % 40).example.com"
      let row = HttpTransaction(
        sequenceNumber: index,
        method: index.isMultiple(of: 4) ? "POST" : "GET",
        url: URL(string: "https://\(host)/v2/users/\(index)/orders?page=\(index % 7)&sort=created")!,
        host: host,
        requestHeaders: (0 ..< 14).map { ("X-Header-\($0)", "value-\($0)-\(index)") },
        requestBody: nil,
        requestSize: 0,
        isHTTPS: true,
      )
      row.statusCode = 200
      row.responseHeaders = [("Content-Type", "application/json")]
      return row
    }
    let searchRules = FilterQueryLanguage.parse("method:GET resp-body~needle url!=~/admin/")
    let conditions = searchRules.searchConditions
    var answers = TrafficSearchAnswers(conditions: conditions)
    answers.record(
      rows.enumerated().map { TrafficSearchMatch(id: $1.id, answers: [TrafficSearchAnswer($0.isMultiple(of: 3)), .met]) },
      asked: conditions,
    )
    func configuration(_ rules: [FilterRule], search: TrafficSearchAnswers = .init()) -> TrafficListProjection.Configuration {
      TrafficListProjection.Configuration(
        filter: TrafficFilter(rules: rules),
        revealsMutedHosts: false,
        mutedHosts: [],
        search: search,
        sortColumn: .sequenceNumber,
        sortAscending: false,
      )
    }
    let cases = [
      ("no-filter", configuration([])),
      ("row-filter", configuration(FilterQueryLanguage.parse("method:GET host~api1"))),
      ("search-filter", configuration(searchRules, search: answers)),
    ]
    let changed = Set(rows.suffix(50).map(\.id))
    let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    let clock = ContinuousClock()
    func milliseconds(_ samples: [Duration]) -> Double {
      let median = samples.sorted()[samples.count / 2]
      return Double(median.components.attoseconds) / 1e15 + Double(median.components.seconds) * 1000
    }
    for (name, configuration) in cases {
      var rebuilds = [Duration]()
      var increments = [Duration]()
      var listed = [HttpTransaction]()
      for _ in 0 ..< 7 {
        rebuilds.append(clock.measure {
          listed = TrafficListProjection.rebuild(transactions: rows, configuration: configuration)
        })
        increments.append(clock.measure {
          _ = TrafficListProjection.applying(
            changedTransactionIDs: changed,
            to: listed,
            transactionByID: { byID[$0] },
            configuration: configuration,
          )
        })
      }
      FileHandle.standardError.write(Data(String(
        format: "LIST_SEARCH_BENCHMARK %@ rows=%d listed=%d rebuild_ms=%.2f increment_50_ms=%.2f\n",
        name,
        rows.count,
        listed.count,
        milliseconds(rebuilds),
        milliseconds(increments),
      ).utf8))
    }
  }
}
