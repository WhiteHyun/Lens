import Foundation
import LensFoundation
import LensTelemetry
import OnboardingFeature
import ProxyEngine
import WhatsNewUI

struct ProductEvent {
  let event: AnalyticsEvent

  private init(_ name: String, _ properties: [String: AnalyticsValue] = [:]) {
    event = AnalyticsEvent(name: name, time: .now, properties: properties)
  }

  enum StartReason: String { case start, restart, rotation }
  enum Stage: String { case access, transition, listener, coreChanged }
  enum Outcome: String { case success, failure, cancelled, alreadyRunning }
  enum Response: String { case answer, proposal, fallback, missingAttachment, cancelled }
  enum Decision: String { case once, continuing, automatic, declined }

  static func milliseconds(since start: ContinuousClock.Instant) -> Int {
    let elapsed = (ContinuousClock.now - start).components
    return Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
  }

  static func activation(local: Bool, reconnect: Bool, fallback: Bool, since start: ContinuousClock.Instant) -> Self {
    Self("core_activation_completed", [
      "core": .string(local ? "in_process" : "remote"),
      "reconnect": .bool(reconnect),
      "fallback": .bool(fallback),
      "duration_ms": .int(milliseconds(since: start)),
    ])
  }

  struct Start {
    let reason: StartReason
    let waiting: Bool
    let start: ContinuousClock.Instant = .now
    var waitMS = 0
    var stage: Stage = .access
    var outcome: Outcome = .failure

    private var properties: [String: AnalyticsValue] {
      ["reason": .string(reason.rawValue), "waited_for_core": .bool(waiting)]
    }

    var requested: ProductEvent {
      ProductEvent("proxy_start_requested", properties)
    }

    func completed(local: Bool) -> ProductEvent {
      var fields = properties
      fields["core"] = .string(local ? "in_process" : "remote")
      fields["duration_ms"] = .int(milliseconds(since: start))
      fields["core_transition_wait_ms"] = .int(waitMS)
      fields["result"] = .string(outcome.rawValue)
      if outcome == .failure || outcome == .cancelled {
        fields["failure_stage"] = .string(stage.rawValue)
      }
      return ProductEvent("proxy_start_completed", fields)
    }
  }

  struct Session {
    let epoch: UInt
    let local: Bool
    let started: Date = .init()
    let clock: ContinuousClock.Instant = .now
    var mirrored = false

    mutating func observe(_ batch: TrafficMirrorBatch) {
      guard !mirrored else { return }
      mirrored = batch.rows.contains { $0.startTime >= started && $0.method != "CONNECT" }
    }

    func completed(activity: ListenerActivity?) -> ProductEvent {
      var fields: [String: AnalyticsValue] = [
        "core": .string(local ? "in_process" : "remote"),
        "duration_ms": .int(milliseconds(since: clock)),
        "mirror_received": .bool(mirrored),
        "activity_available": .bool(activity != nil),
      ]
      if let activity {
        fields["connections"] = .int(activity.connections)
        fields["client_tls_failures"] = .int(activity.clientTLSFailures)
        fields["captured"] = .int(activity.captures)
      }
      return ProductEvent("proxy_session_summary", fields)
    }
  }

  static func systemProxy(enabled: Bool, result: Result<Void, SystemProxyFailure>) -> Self {
    var fields: [String: AnalyticsValue] = ["enabled": .bool(enabled)]
    switch result {
    case .success: fields["result"] = .string("success")
    case let .failure(error):
      fields["result"] = .string("failure")
      fields["failure_stage"] = .string(error.stage.rawValue)
    }
    return Self("system_proxy_changed", fields)
  }

  static func certificate(simulator: Bool, installed: Bool) -> Self {
    Self("certificate_setup_completed", [
      "target": .string(simulator ? "ios_simulator" : "mac"),
      "result": .string(installed ? "success" : "failure"),
    ])
  }

  static func verification(_ state: FirstCaptureVerification.State) -> Self? {
    guard let target = state.context?.target else { return nil }
    let device =
      switch target {
      case .mac: "mac"
      case .iOSSimulator: "ios_simulator"
      case .iOSPhysicalDevice: "ios_device"
      case .androidEmulator: "android_emulator"
      case .androidPhysicalDevice: "android_device"
      }
    var fields: [String: AnalyticsValue] = ["target": .string(device)]
    switch state {
    case .idle: return nil
    case .running: return Self("device_setup_started", fields)
    case .succeeded: fields["result"] = .string("success")
    case let .failed(_, failure), let .timedOut(_, failure):
      if case .timedOut = state {
        fields["result"] = .string("timeout")
      } else {
        fields["result"] = .string("failure")
      }
      let reason =
        switch failure {
        case .launchFailed: "launch_failed"
        case .networkUnavailable: "network_unavailable"
        case .vpnBlocked: "vpn_blocked"
        case .listenerStopped: "listener_stopped"
        case .endpointChanged: "endpoint_changed"
        case .systemProxyNotApplied: "probe_not_received"
        case .httpResponseIncomplete: "http_incomplete"
        case .certificateUntrusted: "https_not_received"
        case .httpsResponseIncomplete: "https_incomplete"
        }
      fields["failure_stage"] = .string(reason)
    }
    return Self("device_setup_completed", fields)
  }

  static var chatOpened: Self {
    Self("chat_opened")
  }

  static var referenceOpened: Self {
    Self("chat_reference_opened")
  }

  static func message(attached: Bool, suggested: Bool) -> Self {
    Self("chat_message_sent", ["attached": .bool(attached), "suggested": .bool(suggested)])
  }

  static func response(_ result: Response, since start: ContinuousClock.Instant) -> Self {
    Self("chat_response_completed", [
      "result": .string(result.rawValue),
      "duration_ms": .int(milliseconds(since: start)),
    ])
  }

  static func requested(_ intent: ChatIntent) -> Self {
    Self("chat_action_requested", ["action": .string(intent.rawValue)])
  }

  static func decided(_ intent: ChatIntent, _ decision: Decision) -> Self {
    Self("chat_action_decided", ["action": .string(intent.rawValue), "decision": .string(decision.rawValue)])
  }

  static func executed(_ intent: ChatIntent, success: Bool) -> Self {
    Self("chat_action_completed", ["action": .string(intent.rawValue), "result": .string(success ? "success" : "failure")])
  }

  static var onboardingStarted: Self {
    Self("onboarding_started")
  }

  static var onboardingFinished: Self {
    Self("onboarding_finished")
  }

  static func advanced(_ step: OnboardingStep) -> Self {
    Self("onboarding_step_completed", ["step": .string(String(describing: step))])
  }

  static func whatsNew(manual: Bool) -> Self {
    Self("whats_new_viewed", ["manual": .bool(manual)])
  }

  static func feature(_ destination: WhatsNewDestination) -> Self {
    Self("whats_new_feature_clicked", ["feature": .string(String(describing: destination))])
  }
}
