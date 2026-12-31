import CustomDump
import Foundation
import ProxyEngine
import Testing
@testable import TransactionDetailUI

@MainActor
struct BodyStageTests {
  private let clock: ManualClock = .init()
  private let stage: BodyStage

  init() {
    stage = BodyStage(clock: clock)
  }

  @Test
  func `the body before stands in until the next one is ready, and is only looked at`() async throws {
    let first = target(1, body: long("first"))
    let second = target(2, body: long("second"))
    try await show(first)

    let coming = target(2, arrival: .onItsWay)
    choose(coming)
    #expect(picture(of: coming).isHeld)
    #expect(picture(of: coming).page?.request == first.request)

    choose(second)
    #expect(picture(of: second).isHeld)
    try await settle(on: second)
    #expect(!picture(of: second).isHeld)
  }

  @Test
  func `after 150 ms the old text goes and the spinner shows`() async throws {
    try await show(target(1, body: long("first")))
    let coming = target(2, arrival: .onItsWay)
    choose(coming)

    await clock.advance(by: .milliseconds(149))
    #expect(picture(of: coming).isHeld)

    await clock.advance(by: .milliseconds(1))
    try await until { picture(of: coming).isSpinner }

    await clock.advance(by: .seconds(5))
    #expect(picture(of: coming).isSpinner)

    let second = target(2, body: long("second"))
    choose(second)
    #expect(!picture(of: second).isHeld)
    try await settle(on: second)
  }

  @Test
  func `rows passed on the way don't start the wait over`() async throws {
    try await show(target(1, body: long("first")))
    choose(target(2, arrival: .onItsWay))
    await clock.advance(by: .milliseconds(100))
    let third = target(3, arrival: .onItsWay)
    choose(third)
    #expect(picture(of: third).isHeld)
    await clock.advance(by: .milliseconds(50))
    try await until { picture(of: third).isSpinner }
  }

  @Test
  func `the wait is counted anew once a body was shown`() async throws {
    try await show(target(1, body: long("first")))
    choose(target(2, arrival: .onItsWay))
    await clock.advance(by: .milliseconds(200))
    try await show(target(2, body: long("second")))
    let third = target(3, arrival: .onItsWay)
    choose(third)
    await clock.advance(by: .milliseconds(140))
    #expect(picture(of: third).isHeld)
    #expect(picture(of: third).page?.request.subject.transactionID == id(2))
  }

  @Test
  func `coming back in time finds the row's own body`() async throws {
    let first = target(1, body: long("first"))
    try await show(first)
    choose(target(2, arrival: .onItsWay))
    await clock.advance(by: .milliseconds(100))
    choose(first)
    #expect(picture(of: first).isOwn)
    await clock.advance(by: .seconds(1))
    #expect(picture(of: first).isOwn)
  }

  @Test(arguments: [BodyArrival.none, .awaited, .gone])
  func `a row without a body says so at once`(arrival: BodyArrival) async throws {
    try await show(target(1, body: long("first")))
    let second = target(2, arrival: arrival)
    choose(second)
    #expect(picture(of: second).isHint)

    let third = target(3, arrival: .onItsWay)
    choose(third)
    #expect(picture(of: third).isBlank)
    await clock.advance(by: .milliseconds(150))
    try await until { picture(of: third).isSpinner }
  }

  @Test
  func `a row whose body is on its way never says it has none`() async {
    let coming = target(1, arrival: .onItsWay)
    #expect(!picture(of: coming).isHint)
    choose(coming)
    for _ in 0 ..< 10 {
      #expect(!picture(of: coming).isHint)
      await clock.advance(by: .milliseconds(40))
    }
  }

  @Test
  func `a short JSON body is there in the pass that shows its row`() async throws {
    try await show(target(1, body: long("first")))
    let second = target(2, body: #"{"id":2}"#, type: .json)
    #expect(picture(of: second).isOwn)
    choose(second)
    #expect(stage.page?.request == second.request)
  }

  @Test
  func `a body that is still arriving stays on show while more of it is made ready`() async throws {
    let first = target(1, body: long("first"))
    try await show(first)
    let more = target(1, body: long("first") + long("and more"))
    choose(more)
    #expect(picture(of: more).isOwn)
    await clock.advance(by: .seconds(1))
    #expect(picture(of: more).isOwn)
    try await settle(on: more)
  }

  @Test
  func `the core letting go of the bytes leaves the row's body on show`() async throws {
    try await show(target(1, body: long("first")))
    let released = target(1, arrival: .onItsWay)
    choose(released)
    #expect(picture(of: released).isOwn)
    let gone = target(1, arrival: .gone)
    choose(gone)
    #expect(picture(of: gone).isOwn)
  }

  @Test
  func `another mode takes over from the one before without a gap`() async throws {
    let pretty = target(1, body: long("first"))
    try await show(pretty)
    let raw = target(1, body: long("first"), mode: .raw)
    choose(raw)
    #expect(picture(of: raw).isOwn)
    try await settle(on: raw)
    #expect(stage.page?.mode == .raw)
    #expect(picture(of: pretty).page?.mode == .pretty)
  }

  @Test(arguments: [ResponseBodyMode.raw, .preview])
  func `what isn't text is shown one way in every mode, and the mode that was asked for is kept`(
    mode: ResponseBodyMode
  ) async throws {
    let bytes = target(1, body: String(repeating: "\u{0}\u{1}", count: 400), type: .binary, mode: mode)
    try await show(bytes)
    let page = try #require(picture(of: bytes).page)
    guard case .binary = page.content else {
      Issue.record("\(page.content)")
      return
    }
    #expect(page.mode == .pretty)
    #expect(page.request.mode == mode)

    let next = target(2, body: "<p>" + long("next") + "</p>", type: .html, mode: page.request.mode)
    choose(next)
    try await until { stage.page?.request == next.request }
    #expect(stage.page?.mode == mode)
  }

  @Test
  func `the Raw segment is never taken for the body, nor the body for it`() async throws {
    let body = target(1, body: long("first"))
    try await show(body)
    let dump = target(1, body: long("first"), isDump: true)
    choose(dump)
    #expect(picture(of: dump).isHeld)
    try await settle(on: dump)
    guard case let .text(text) = stage.page?.content else {
      Issue.record("The Raw segment shows a text")
      return
    }
    #expect(text.hasPrefix("HTTP/1.1 200 OK\n"))
  }

  @Test
  func `a preview is on show once its web view has it`() async throws {
    let first = target(1, body: long("first"))
    try await show(first)
    let page = target(2, body: "<p>" + long("second") + "</p>", type: .html, mode: .preview)
    choose(page)
    try await until { stage.page?.request == page.request }
    #expect(picture(of: page).isHeld)
    #expect(picture(of: page).page?.request == first.request)
    await clock.advance(by: .milliseconds(150))
    try await until { picture(of: page).isSpinner }
    try stage.previewDidAppear(#require(stage.page?.id))
    #expect(picture(of: page).isOwn)

    let next = target(3, body: "<p>" + long("third") + "</p>", type: .html, mode: .preview)
    choose(next)
    try await until { stage.page?.request == next.request }
    #expect(picture(of: next).isHeld)
    #expect(picture(of: next).page?.request == next.request)
    stage.previewDidAppear(UUID())
    #expect(picture(of: next).isHeld)
    try stage.previewDidAppear(#require(stage.page?.id))
    #expect(picture(of: next).isOwn)
  }

  @Test
  func `picking Preview leaves the row's text on show until the web view has the page`() async throws {
    let markup = "<p>" + long("first") + "</p>"
    try await show(target(1, body: markup, type: .html))
    let text = stage.page?.id
    let preview = target(1, body: markup, type: .html, mode: .preview)
    #expect(picture(of: preview).page?.id == text)
    choose(preview)
    #expect(picture(of: preview).page?.id == text)
    try stage.previewDidAppear(#require(stage.page?.id))
    #expect(picture(of: preview).page?.isPreview == true)
  }

  @Test
  func `leaving a preview before it is there leaves the text before it standing in`() async throws {
    let first = target(1, body: long("first"))
    try await show(first)
    let page = target(2, body: "<p>" + long("second") + "</p>", type: .html, mode: .preview)
    choose(page)
    try await until { stage.page?.request == page.request }
    let third = target(3, body: long("third"))
    choose(third)
    #expect(picture(of: third).isHeld)
    #expect(picture(of: third).page?.request == first.request)
    try await settle(on: third)
  }

  @Test(arguments: [false, true])
  func `a preview that comes after its row was left doesn't end the next one's wait`(isLate: Bool) async throws {
    try await show(target(1, body: long("first")))
    let page = target(2, body: "<p>" + long("second") + "</p>", type: .html, mode: .preview)
    choose(page)
    try await until { stage.page?.request == page.request }
    let third = target(3, arrival: .onItsWay)
    choose(third)
    if isLate {
      await clock.advance(by: .milliseconds(150))
      try await until { picture(of: third).isSpinner }
    }
    try stage.previewDidAppear(#require(stage.page?.id))
    #expect(picture(of: third).isSpinner == isLate)
    await clock.advance(by: .milliseconds(150))
    try await until { picture(of: third).isSpinner }

    choose(page)
    #expect(picture(of: page).isOwn)
  }

  @Test
  func `a preview that comes behind a hint stays away from the row after it`() async throws {
    try await show(target(1, body: long("first")))
    let page = target(2, body: "<p>" + long("second") + "</p>", type: .html, mode: .preview)
    choose(page)
    try await until { stage.page?.request == page.request }
    choose(target(3, arrival: BodyArrival.none))
    try stage.previewDidAppear(#require(stage.page?.id))
    let fourth = target(4, arrival: .onItsWay)
    choose(fourth)
    #expect(picture(of: fourth).isBlank)
  }

  @Test
  func `a body that can't wait for the filter's first match says what was looked for`() async throws {
    let plan = BodyOpeningPlan(terms: [BodySearchTerm(kind: .regex, value: "(a+)+$")])
    let body = String(repeating: "a", count: 40) + "b"
    for mode in [ResponseBodyMode.pretty, .raw, .pretty] {
      let target = target(1, body: body, mode: mode)
      choose(target, plan: plan)
      await clock.advance(by: BodyStage.placePatience)
      try await until { stage.page?.request == target.request }
      expectNoDifference(stage.page?.opening.terms, plan.terms)
      #expect(stage.page?.opening.match == nil)
    }
  }

  @Test
  func `a stage that is gone isn't kept by its work`() async {
    let numbers = "[" + (0 ..< 150_000).map(String.init).joined(separator: ",") + "]"
    var stage: BodyStage? = BodyStage(clock: clock)
    weak let gone = stage
    stage?.targetDidChange(to: target(1, body: numbers, type: .json)) { BodyOpeningPlan() }
    for _ in 0 ..< 20 {
      await Task.yield()
    }
    stage = nil
    #expect(gone == nil)
  }

  private func id(_ number: Int) -> UUID {
    UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(number)))
  }

  private func long(_ text: String) -> String {
    String(repeating: text + "\n", count: 200)
  }

  private func target(
    _ row: Int,
    body: String? = nil,
    type: ContentType = .plainText,
    arrival: BodyArrival? = nil,
    mode: ResponseBodyMode = .pretty,
    isDump: Bool = false,
  ) -> BodyTarget {
    BodyTarget(
      request: BodyRequest(
        subject: BodySubject(transactionID: id(row), part: .response),
        endpoint: BodyEndpoint(part: .response, host: "api.example.com", route: "GET /rows/:id"),
        input: HTTPBodyInput(
          data: body.map { Data($0.utf8) },
          contentType: type,
          contentTypeHeader: nil,
          contentEncodingHeader: nil,
        ),
        head: ["HTTP/1.1 200 OK", ""],
        mode: mode,
        isDump: isDump,
      ),
      arrival: arrival ?? (body == nil ? .none : .here),
    )
  }

  private func picture(of target: BodyTarget) -> BodyPicture {
    stage.picture(of: target) { BodyOpeningPlan() }
  }

  private func choose(_ target: BodyTarget, plan: BodyOpeningPlan = BodyOpeningPlan()) {
    stage.targetDidChange(to: target) { plan }
  }

  private func show(_ target: BodyTarget) async throws {
    choose(target)
    try await settle(on: target)
  }

  private func settle(on target: BodyTarget) async throws {
    try await until { stage.page?.request == target.request }
    #expect(picture(of: target).isOwn)
  }

  private func until(_ condition: () -> Bool) async throws {
    for _ in 0 ..< 1000 where !condition() {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition())
  }
}

extension BodyPicture {
  fileprivate var isOwn: Bool {
    if case .own = self {
      true
    } else {
      false
    }
  }

  fileprivate var isBlank: Bool {
    if case .blank = self {
      true
    } else {
      false
    }
  }

  fileprivate var isSpinner: Bool {
    if case .spinner = self {
      true
    } else {
      false
    }
  }

  fileprivate var isHint: Bool {
    if case .hint = self {
      true
    } else {
      false
    }
  }
}
