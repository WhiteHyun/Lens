import Foundation
import Observation
import ProxyEngine

enum BodyPicture {
  case own(BodyPage)
  case held(BodyPage)
  case blank
  case spinner
  case hint

  var page: BodyPage? {
    switch self {
    case let .own(page), let .held(page): page
    case .blank, .spinner, .hint: nil
    }
  }

  var isHeld: Bool {
    if case .held = self {
      return true
    }
    return false
  }
}

@MainActor
@Observable
final class BodyStage {
  static let patience: Duration = .milliseconds(150)
  static let placePatience: Duration = .milliseconds(120)
  static let keptSize = 5_000_000

  private(set) var page: BodyPage?
  private(set) var holds = false
  private(set) var isLate = false
  private(set) var isLoadingPreview = false
  private(set) var pageBefore: BodyPage?

  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private var target: BodyTarget?
  @ObservationIgnored private var isInView = true
  @ObservationIgnored private var wait: Task<Void, Never>?
  @ObservationIgnored private var placeTimeIsUp: (@Sendable () async -> Void)?

  @ObservationIgnored private var work: Task<Void, Never>?
  @ObservationIgnored private var working: BodyRequest?
  @ObservationIgnored private var next: (request: BodyRequest, plan: BodyOpeningPlan)?

  @ObservationIgnored private var ready: (input: HTTPBodyInput, body: PreparedHTTPBody)?
  @ObservationIgnored private let small: SmallJSONBody = .init()
  @ObservationIgnored private var quick: BodyPage?

  init(clock: any Clock<Duration> = ContinuousClock()) {
    self.clock = clock
  }

  deinit {
    wait?.cancel()
    work?.cancel()
  }

  func picture(of target: BodyTarget, plan: () -> BodyOpeningPlan) -> BodyPicture {
    if let quick = quickPage(for: target, plan: plan), !quick.isPreview {
      return .own(quick)
    }
    if let page, isOwn(page, of: target) {
      guard isLoadingPreview else { return .own(page) }
    } else if !target.isReady, target.arrival != .onItsWay {
      return .hint
    }
    if isLate {
      return .spinner
    }
    guard holds, let page = pageBefore ?? page else { return .blank }
    return .held(page)
  }

  func targetDidChange(to target: BodyTarget, isInView: Bool = true, plan: () -> BodyOpeningPlan) {
    self.target = target
    self.isInView = isInView
    if !isInView, max(target.request.input.size, page?.size ?? 0) > Self.keptSize {
      letGo()
      return
    }
    if let quick = quickPage(for: target, plan: plan) {
      stopWork()
      put(quick)
      return
    }
    if let page, isOwn(page, of: target) {
      setHolds(true)
      if !isLoadingPreview {
        endWait()
      }
    } else if target.isReady || target.arrival == .onItsWay {
      startWait()
    } else {
      setHolds(false)
      endWait()
    }
    guard target.isReady, page?.request != target.request else {
      stopWork()
      return
    }
    make(target.request, plan: plan)
  }

  private func isOwn(_ page: BodyPage, of target: BodyTarget) -> Bool {
    guard page.request.subject == target.request.subject, page.request.isDump == target.request.isDump else { return false }
    return switch target.arrival {
    case .here, .onItsWay, .gone: true
    case .awaited, .none, .failed, .cancelled: target.isReady
    }
  }

  private func setHolds(_ holds: Bool) {
    guard self.holds != holds else { return }
    self.holds = holds
  }

  private func startWait() {
    guard wait == nil, !isLate else { return }
    placeTimeIsUp = clock.timer(for: Self.placePatience)
    let timeIsUp = clock.timer(for: Self.patience)
    wait = Task { [weak self] in
      await timeIsUp()
      guard !Task.isCancelled, let self else { return }
      wait = nil
      isLate = true
      setHolds(false)
    }
  }

  private func endWait() {
    wait?.cancel()
    wait = nil
    placeTimeIsUp = nil
    if isLate {
      isLate = false
    }
  }

  private func put(_ page: BodyPage) {
    guard isInView || page.size <= Self.keptSize else {
      letGo()
      return
    }
    let old = self.page
    self.page = page
    quick = nil
    if page.isPreview {
      if !isLoadingPreview {
        pageBefore = old?.isPreview == false ? old : nil
      }
      isLoadingPreview = true
      startWait()
    } else {
      pageBefore = nil
      isLoadingPreview = false
      setHolds(true)
      endWait()
    }
  }

  private func letGo() {
    stopWork()
    endWait()
    setHolds(false)
    page = nil
    pageBefore = nil
    isLoadingPreview = false
    ready = nil
    quick = nil
  }

  func previewDidAppear(_ id: BodyPage.ID) {
    guard isLoadingPreview, let page, page.id == id else { return }
    isLoadingPreview = false
    pageBefore = nil
    guard let target, isOwn(page, of: target) else { return }
    setHolds(true)
    endWait()
  }

  private func stopWork() {
    work?.cancel()
    work = nil
    working = nil
    next = nil
  }

  private func make(_ request: BodyRequest, plan: () -> BodyOpeningPlan) {
    if
      let working, working.subject == request.subject, working.mode == request.mode,
      working.isDump == request.isDump {
      next = working == request ? nil : (request, plan())
      return
    }
    stopWork()
    start(request, plan: plan())
  }

  private func start(_ request: BodyRequest, plan: BodyOpeningPlan) {
    working = request
    let known = request.isDump ? nil : readyBody(for: request.input)
    let timeIsUp = placeTimeIsUp ?? clock.timer(for: Self.placePatience)
    work = Task { [weak self] in
      let made = await Self.page(for: request, of: known, plan: plan, before: timeIsUp)
      guard !Task.isCancelled, let self else { return }
      work = nil
      working = nil
      if let made {
        if let body = made.body {
          ready = (request.input, body)
        }
        put(made.page)
      }
      if let next {
        self.next = nil
        start(next.request, plan: next.plan)
      }
    }
  }

  private static func page(
    for request: BodyRequest,
    of known: PreparedHTTPBody?,
    plan: BodyOpeningPlan,
    before timeIsUp: @escaping @Sendable () async -> Void,
  ) async -> (page: BodyPage, body: PreparedHTTPBody?)? {
    if request.isDump {
      guard let text = await RawBodyInput(prefix: request.head, source: .response(request.input)).makeText() else { return nil }
      let opening = await plan.opening(for: BodyText(text), before: timeIsUp)
      return (BodyPage(request, raw: text, decoded: nil, opening: opening ?? plan.late), nil)
    }
    let body: PreparedHTTPBody
    var opening: BodyOpening?
    if let known {
      body = known
    } else {
      let isRaw = request.isRaw
      guard let made = await request.input.open(isRaw ? BodyOpeningPlan() : plan, before: timeIsUp) else { return nil }
      guard !Task.isCancelled else { return nil }
      body = made.body
      opening = made.opening
    }
    if request.mode == .raw, body.isText, let bytes = body.decoded.renderableData {
      let raw = RawBodyInput(prefix: request.head, source: .decoded(bytes, request.input.contentTypeHeader))
      guard let text = await raw.makeText() else { return nil }
      let opening = await plan.opening(for: BodyText(text), before: timeIsUp)
      return (BodyPage(request, raw: text, decoded: body.decoded, opening: opening ?? plan.late), body)
    }
    if opening == nil, let text = body.shownText {
      opening = await plan.opening(for: text, before: timeIsUp)
    }
    return (BodyPage(request, body, opening: opening ?? plan.late), body)
  }

  private func readyBody(for input: HTTPBodyInput) -> PreparedHTTPBody? {
    if let ready, ready.input == input {
      return ready.body
    }
    return small.document(for: input)
  }

  private func quickPage(for target: BodyTarget, plan: () -> BodyOpeningPlan) -> BodyPage? {
    guard target.isReady, !target.request.isRaw, page?.request != target.request else { return nil }
    if let quick, quick.request == target.request {
      return quick
    }
    guard let body = readyBody(for: target.request.input) else { return nil }
    var opening = BodyOpening.top
    if let text = body.shownText {
      let plan = plan()
      guard plan.effort(forLength: text.length) <= BodyOpeningPlan.drawingEffort else { return nil }
      opening = plan.opening(for: text)
    }
    let page = BodyPage(target.request, body, opening: opening)
    quick = page
    return page
  }
}

extension Clock where Duration == Swift.Duration {
  fileprivate nonisolated func timer(for duration: Duration) -> @Sendable () async -> Void {
    let end = now.advanced(by: duration)
    return { try? await sleep(until: end, tolerance: nil) }
  }
}
