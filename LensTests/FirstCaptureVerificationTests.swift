import Foundation
import LensCoreKit
import LensFoundation
import ProxyEngine
import Testing
@testable import Lens

@MainActor
struct FirstCaptureVerificationTests {
  private let startedAt: Date = .init(timeIntervalSince1970: 1000)
  private let token: UUID = .init(uuidString: "A4F885DF-2F8C-4EB0-B439-8D18AB4AA025")!

  @Test
  func `unrelated old and HTTP-only traffic cannot succeed`() throws {
    let probe = FirstCaptureProbe(token: token)
    var verification = makeVerification(probe: probe)

    verification.observe(event(
      probe: probe,
      leg: .https,
      startTime: startedAt.addingTimeInterval(-1),
      statusCode: 200,
    ))
    try verification.observe(event(
      url: #require(URL(string: "https://example.com/unrelated")),
      isHTTPS: true,
      startTime: startedAt.addingTimeInterval(1),
      statusCode: 200,
    ))
    verification.observe(event(
      probe: probe,
      leg: .http,
      startTime: startedAt.addingTimeInterval(1),
      statusCode: 204,
    ))

    guard case let .running(run) = verification.state else {
      Issue.record("Expected the active attempt to remain running")
      return
    }
    #expect(run.http == .completed(statusCode: 204))
    #expect(run.https == .pending)
  }

  @Test
  func `HTTPS request must receive a complete response`() {
    let probe = FirstCaptureProbe(token: token)
    var verification = makeVerification(probe: probe)

    verification.observe(event(
      probe: probe,
      leg: .https,
      startTime: startedAt.addingTimeInterval(1),
      statusCode: nil,
    ))
    guard case let .running(run) = verification.state else {
      Issue.record("A request without a response must not succeed")
      return
    }
    #expect(run.https == .requestSeen)

    verification.observe(event(
      probe: probe,
      leg: .https,
      startTime: startedAt.addingTimeInterval(1),
      statusCode: 200,
    ))
    guard case let .succeeded(success) = verification.state else {
      Issue.record("Expected a completed HTTPS pair to succeed")
      return
    }
    #expect(success.probe == probe)
    #expect(success.statusCode == 200)
  }

  @Test
  func `retry invalidates the previous token`() {
    let first = FirstCaptureProbe(token: token)
    let second = FirstCaptureProbe(token: UUID())
    var verification = makeVerification(probe: first)
    verification.start(context: context(), probe: second, at: startedAt.addingTimeInterval(2))

    verification.observe(event(
      probe: first,
      leg: .https,
      startTime: startedAt.addingTimeInterval(3),
      statusCode: 200,
    ))

    guard case let .running(run) = verification.state else {
      Issue.record("The stale token must not finish the retry")
      return
    }
    #expect(run.probe == second)
    #expect(run.https == .pending)
  }

  @Test
  func `physical target rejects host-local probes with the active token`() {
    let probe = FirstCaptureProbe(token: token)
    var verification = makeVerification(probe: probe)

    verification.observe(event(
      probe: probe,
      leg: .https,
      startTime: startedAt.addingTimeInterval(1),
      statusCode: 200,
      clientAddress: "127.0.0.1",
    ))
    verification.observe(event(
      probe: probe,
      leg: .https,
      startTime: startedAt.addingTimeInterval(2),
      statusCode: 200,
      clientAddress: "192.168.1.42",
    ))

    guard case let .running(run) = verification.state else {
      Issue.record("Mac traffic must not finish a physical-device attempt")
      return
    }
    #expect(run.https == .pending)
  }

  @Test
  func `timeout classifies network endpoint and proxy failures`() {
    let probe = FirstCaptureProbe(token: token)

    var offline = makeVerification(probe: probe)
    offline.timeOut(environment: environment(isNetworkAvailable: false))
    expectTimeout(offline, failure: .networkUnavailable)

    var endpointChanged = makeVerification(probe: probe)
    endpointChanged.timeOut(environment: environment(
      currentEndpoint: ProxyEndpoint(host: "192.168.1.43", port: 9090)
    ))
    expectTimeout(endpointChanged, failure: .endpointChanged)

    var noProbe = makeVerification(probe: probe)
    noProbe.timeOut(environment: environment())
    expectTimeout(noProbe, failure: .systemProxyNotApplied)
  }

  @Test
  func `HTTP diagnostic distinguishes incomplete HTTP CA trust and incomplete HTTPS`() {
    let probe = FirstCaptureProbe(token: token)

    var incompleteHTTP = makeVerification(probe: probe)
    incompleteHTTP.observe(event(
      probe: probe,
      leg: .http,
      startTime: startedAt.addingTimeInterval(1),
      statusCode: nil,
    ))
    incompleteHTTP.timeOut(environment: environment())
    expectTimeout(incompleteHTTP, failure: .httpResponseIncomplete)

    var untrusted = makeVerification(probe: probe)
    untrusted.observe(event(
      probe: probe,
      leg: .http,
      startTime: startedAt.addingTimeInterval(1),
      statusCode: 200,
    ))
    untrusted.timeOut(environment: environment())
    expectTimeout(untrusted, failure: .certificateUntrusted)

    var incomplete = makeVerification(probe: probe)
    incomplete.observe(event(
      probe: probe,
      leg: .http,
      startTime: startedAt.addingTimeInterval(1),
      statusCode: 200,
    ))
    incomplete.observe(event(
      probe: probe,
      leg: .https,
      startTime: startedAt.addingTimeInterval(2),
      statusCode: nil,
    ))
    incomplete.timeOut(environment: environment())
    expectTimeout(incomplete, failure: .httpsResponseIncomplete)
  }

  @Test
  func `TrafficStore completes an end-to-end verifier attempt`() async throws {
    let probe = FirstCaptureProbe(token: token)
    let verifier = FirstCaptureVerifier(
      launcher: FirstCaptureLauncher { _, _ in },
      timeout: .seconds(5),
      now: { startedAt },
      makeProbe: { probe },
    )
    let core = ProxyCoordinator()
    verifier.watchProbe = core.watchProbe
    let store = core.trafficStore
    verifier.prepare(context: context(), environment: environment())

    let unrelatedID = UUID()
    try store.recordNewRequest(
      id: unrelatedID,
      method: "GET",
      url: #require(URL(string: "https://example.com/unrelated")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: startedAt,
    )
    store.recordResponse(
      transactionId: unrelatedID,
      statusCode: 200,
      statusMessage: "OK",
      headers: [],
      body: nil,
    )
    try await Task.sleep(for: .milliseconds(30))
    #expect(!verifier.isSuccessful(for: context()))

    let httpsID = UUID()
    store.recordNewRequest(
      id: httpsID,
      method: "GET",
      url: probe.url(for: .https),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: startedAt.addingTimeInterval(1),
      clientAddress: "192.168.1.80",
    )
    try await Task.sleep(for: .milliseconds(30))
    #expect(!verifier.isSuccessful(for: context()))

    store.recordResponse(
      transactionId: httpsID,
      statusCode: 204,
      statusMessage: "No Content",
      headers: [],
      body: nil,
    )
    try await Task.sleep(for: .milliseconds(30))

    #expect(verifier.isSuccessful(for: context()))
  }

  @Test
  func `paused TrafficStore verifies the probe without adding visible traffic`() async throws {
    let probe = FirstCaptureProbe(token: token)
    let verifier = FirstCaptureVerifier(
      launcher: FirstCaptureLauncher { _, _ in },
      timeout: .seconds(5),
      now: { startedAt },
      makeProbe: { probe },
    )
    let core = ProxyCoordinator()
    verifier.watchProbe = core.watchProbe
    let store = core.trafficStore
    store.setPaused(true)
    verifier.prepare(context: context(), environment: environment())

    let transactionID = UUID()
    store.recordNewRequest(
      id: transactionID,
      method: "GET",
      url: probe.url(for: .https),
      host: FirstCaptureProbe.host,
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: startedAt.addingTimeInterval(1),
      clientAddress: "192.168.1.80",
    )
    try await Task.sleep(for: .milliseconds(30))
    store.recordResponse(
      transactionId: transactionID,
      statusCode: 204,
      statusMessage: "No Content",
      headers: [],
      body: nil,
    )
    try await Task.sleep(for: .milliseconds(30))

    #expect(verifier.isSuccessful(for: context()))
    #expect(store.transactions.isEmpty)
  }

  @Test
  func `reset invalidates success before preparing the same context`() {
    let first = FirstCaptureProbe(token: token)
    let second = FirstCaptureProbe(token: UUID())
    var probes = [first, second]
    let verifier = FirstCaptureVerifier(
      launcher: FirstCaptureLauncher { _, _ in },
      timeout: .seconds(5),
      now: { startedAt },
      makeProbe: { probes.removeFirst() },
    )
    verifier.prepare(context: context(), environment: environment())
    verifier.observe(TrafficRow(completedTransaction(probe: first)))
    #expect(verifier.isSuccessful(for: context()))

    verifier.reset()
    verifier.prepare(context: context(), environment: environment())

    guard case let .running(run) = verifier.verification.state else {
      Issue.record("Readiness recovery must start a fresh same-context attempt")
      return
    }
    #expect(run.probe == second)
    #expect(!verifier.isSuccessful(for: context()))
  }

  @Test
  func `proxy restart invalidates success at the same endpoint and CA`() {
    let first = FirstCaptureProbe(token: token)
    let second = FirstCaptureProbe(token: UUID())
    var probes = [first, second]
    let verifier = FirstCaptureVerifier(
      launcher: FirstCaptureLauncher { _, _ in },
      timeout: .seconds(5),
      now: { startedAt },
      makeProbe: { probes.removeFirst() },
    )
    verifier.prepare(context: context(), environment: environment())
    verifier.observe(TrafficRow(completedTransaction(probe: first)))

    let restartedContext = context(proxyLifecycleGeneration: 2)
    verifier.prepare(context: restartedContext, environment: environment())

    guard case let .running(run) = verifier.verification.state else {
      Issue.record("A restarted listener must start a fresh attempt")
      return
    }
    #expect(run.context == restartedContext)
    #expect(run.probe == second)
    #expect(!verifier.isSuccessful(for: restartedContext))
  }

  private func makeVerification(
    probe: FirstCaptureProbe
  ) -> FirstCaptureVerification {
    var verification = FirstCaptureVerification()
    verification.start(context: context(), probe: probe, at: startedAt)
    return verification
  }

  private func context(
    proxyLifecycleGeneration: UInt = 1
  ) -> FirstCaptureVerification.Context {
    FirstCaptureVerification.Context(
      target: .iOSPhysicalDevice,
      endpoint: ProxyEndpoint(host: "192.168.1.42", port: 9090),
      certificateIdentity: "active-ca",
      proxyLifecycleGeneration: proxyLifecycleGeneration,
    )
  }

  private func environment(
    isNetworkAvailable: Bool = true,
    currentEndpoint: ProxyEndpoint? = ProxyEndpoint(host: "192.168.1.42", port: 9090),
  ) -> FirstCaptureVerification.Environment {
    FirstCaptureVerification.Environment(
      isNetworkAvailable: isNetworkAvailable,
      isVPNActive: false,
      isProxyRunning: true,
      currentEndpoint: currentEndpoint,
    )
  }

  private func event(
    probe: FirstCaptureProbe,
    leg: FirstCaptureProbe.Leg,
    startTime: Date,
    statusCode: Int?,
    clientAddress: String? = "192.168.1.80",
  ) -> FirstCaptureVerification.CaptureEvent {
    event(
      url: probe.url(for: leg),
      isHTTPS: leg == .https,
      startTime: startTime,
      statusCode: statusCode,
      clientAddress: clientAddress,
    )
  }

  private func event(
    url: URL,
    isHTTPS: Bool,
    startTime: Date,
    statusCode: Int?,
    clientAddress: String? = "192.168.1.80",
  ) -> FirstCaptureVerification.CaptureEvent {
    FirstCaptureVerification.CaptureEvent(
      url: url,
      isHTTPS: isHTTPS,
      startTime: startTime,
      statusCode: statusCode,
      completionTime: statusCode == nil ? nil : startTime.addingTimeInterval(0.2),
      connectionState: statusCode == nil ? .requestSent : .completed,
      clientAddress: clientAddress,
    )
  }

  private func completedTransaction(probe: FirstCaptureProbe) -> HttpTransaction {
    let transaction = HttpTransaction(
      sequenceNumber: 1,
      startTime: startedAt.addingTimeInterval(1),
      method: "GET",
      url: probe.url(for: .https),
      host: FirstCaptureProbe.host,
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
      clientAddress: "192.168.1.80",
    )
    transaction.statusCode = 204
    transaction.completionTime = startedAt.addingTimeInterval(2)
    return transaction
  }

  private func expectTimeout(
    _ verification: FirstCaptureVerification,
    failure: FirstCaptureVerification.Failure,
  ) {
    guard case let .timedOut(_, actual) = verification.state else {
      Issue.record("Expected timed-out verification")
      return
    }
    #expect(actual == failure)
  }
}
