import Foundation
import LensFoundation
import LensTelemetry
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct ProductEventTests {
  @Test
  func `start records transition and failure independently`() {
    var attempt = ProductEvent.Start(reason: .restart, waiting: true)
    attempt.waitMS = 140
    attempt.stage = .listener
    let failed = attempt.completed(local: false).event
    #expect(failed.name == "proxy_start_completed")
    #expect(failed.properties["waited_for_core"] == .bool(true))
    #expect(failed.properties["core_transition_wait_ms"] == .int(140))
    #expect(failed.properties["core"] == .string("remote"))
    #expect(failed.properties["failure_stage"] == .string("listener"))
    #expect(failed.properties["result"] == .string("failure"))
    attempt.outcome = .success
    let success = attempt.completed(local: false).event
    #expect(success.properties["failure_stage"] == nil)
    #expect(success.properties["result"] == .string("success"))
    #expect(success.insertID != failed.insertID)
    #expect(success.appVersion == AnalyticsContext.runningVersion)
  }

  @Test
  func `setup and routing never include error messages or endpoints`() throws {
    let failure = SystemProxyFailure(stage: .connect, service: "Private", message: "secret")
    let routing = ProductEvent.systemProxy(enabled: true, result: .failure(failure)).event
    #expect(routing.properties == [
      "enabled": .bool(true),
      "result": .string("failure"),
      "failure_stage": .string("connect"),
    ])
    var verification = FirstCaptureVerification()
    verification.start(
      context: .init(
        target: .iOSPhysicalDevice,
        endpoint: ProxyEndpoint(host: "private", port: 8080),
        certificateIdentity: "secret",
        proxyLifecycleGeneration: 1,
      ),
      probe: FirstCaptureProbe(),
      at: .now,
    )
    #expect(ProductEvent.verification(verification.state)?.event.name == "device_setup_started")
    verification.fail(.launchFailed("secret"))
    let completed = try #require(ProductEvent.verification(verification.state)?.event)
    #expect(completed.name == "device_setup_completed")
    #expect(completed.properties == [
      "target": .string("ios_device"),
      "result": .string("failure"),
      "failure_stage": .string("launch_failed"),
    ])
  }

  @Test
  func `mirror only counts fresh inspected rows`() throws {
    func batch(_ method: String) throws -> TrafficMirrorBatch {
      let transaction = try HttpTransaction(
        sequenceNumber: 1,
        method: method,
        url: #require(URL(string: "https://private.example/?secret")),
        host: "private.example",
        requestHeaders: [("Authorization", "secret")],
        requestBody: nil,
        requestSize: 0,
        isHTTPS: true,
        connectionState: .completed,
      )
      return TrafficMirrorBatch(
        version: 1,
        isFullSnapshot: true,
        rows: [TrafficRow(transaction)],
        removedIDs: [],
        isPaused: false,
      )
    }
    let old = try batch("GET")
    var session = ProductEvent.Session(epoch: 0, local: true)
    session.observe(old)
    try session.observe(batch("CONNECT"))
    #expect(!session.mirrored)
    try session.observe(batch("GET"))
    let summary = session.completed(activity: nil).event
    #expect(summary.properties["activity_available"] == .bool(false))
    #expect(summary.properties["captured"] == nil)
    #expect(summary.properties["mirror_received"] == .bool(true))
    let data = try JSONEncoder().encode(summary)
    #expect(!String(decoding: data, as: UTF8.self).contains("secret"))
  }

  @Test
  func `counters reset between listeners and empty does not mean failure`() throws {
    let store = TrafficStore()
    store.beginListenerActivity()
    store.acceptedConnection()
    store.clientHandshakeFailed()
    let first = try #require(store.endListenerActivity())
    #expect(first.clientTLSFailures == 1)
    #expect(first.connections == 1)
    store.beginListenerActivity()
    let empty = try #require(store.endListenerActivity())
    #expect(empty == ListenerActivity())
    let summary = ProductEvent.Session(epoch: 0, local: false).completed(activity: empty).event
    #expect(summary.properties["connections"] == .int(0))
    #expect(summary.properties["captured"] == .int(0))
    #expect(summary.properties["result"] == nil)
    #expect(store.endListenerActivity() == nil)
    let legacy = try JSONDecoder().decode(ProxyListener.self, from: Data(#"{"generation":3}"#.utf8))
    #expect(legacy.activity == nil)
  }

  @Test
  func `chat events accept only categories and flags`() {
    #expect(ProductEvent.message(attached: true, suggested: false).event.properties == [
      "attached": .bool(true),
      "suggested": .bool(false),
    ])
    #expect(ProductEvent.decided(.mockOnce, .automatic).event.properties == [
      "action": .string("mockOnce"),
      "decision": .string("automatic"),
    ])
    #expect(ProductEvent.chatOpened.event.insertID != ProductEvent.chatOpened.event.insertID)
  }
}
