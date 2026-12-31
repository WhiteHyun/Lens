import Foundation
import os
import ProxyEngine
import SwiftUI

public nonisolated struct TeamWorkspaceRules: Codable, Sendable {
  public let user: UUID
  public let space: UUID
  public let breakpoints: [BreakpointRule]
  public let mapLocal: [MapLocalRule]
  public let rewrite: [RewriteRule]
  public let inactive: Set<UUID>
  public let devices: [UUID: [RuleDevice]]

  public init(
    user: UUID,
    space: UUID,
    breakpoints: [BreakpointRule],
    mapLocal: [MapLocalRule],
    rewrite: [RewriteRule],
    inactive: Set<UUID>,
    devices: [UUID: [RuleDevice]] = [:],
  ) {
    self.user = user
    self.space = space
    self.breakpoints = breakpoints
    self.mapLocal = mapLocal
    self.rewrite = rewrite
    self.inactive = inactive
    self.devices = devices
  }
}

@MainActor
public protocol CoreClient: AnyObject {
  var proxyListener: ProxyListener { get }
  func startProxy(with configuration: ProxyConfiguration) async throws -> ProxyEndpoint
  func stopProxy() async throws
  @discardableResult
  func refreshAdvertisedEndpoint() -> ProxyEndpoint?
  func advertisedEndpoint(for endpoint: ProxyEndpoint) -> ProxyEndpoint
  func setInspectedHosts(_ hosts: [String])
  func proxyDevices() -> AsyncStream<ProxyDevices>
  func answerProxyDevice(_ address: String, allows: Bool)
  func forgetProxyDevices()

  func clearTraffic(_ ids: Set<UUID>?, removal: UUID) async -> TrafficRemovalResult?
  func deleteTransactions(_ ids: Set<UUID>, removal: UUID) async -> TrafficRemovalResult?
  func restoreTraffic(_ removal: UUID) async -> Bool
  func setCapturePaused(_ paused: Bool)
  func setHighlightColor(_ color: HighlightColor?, forTransaction id: UUID)

  func setBreakpointsArmed(_ armed: Bool)
  func resumeInterception(_ id: UUID, with modified: BreakpointInterception)
  func resumeInterceptionUnchanged(_ id: UUID)
  func dropInterception(_ id: UUID)
  func breakpointQueue() -> AsyncStream<BreakpointQueueSnapshot>
  func currentBreakpointQueue() async -> BreakpointQueueSnapshot

  func rulesChanged(inSpace spaceID: UUID)
  func setTeamUser(_ user: UUID?)
  func setTeamWorkspaceRules(_ rules: TeamWorkspaceRules)
  func mapLocalMatchCounts() -> AsyncStream<[UUID: MapLocalMatchCount]>
  func currentMapLocalMatchCounts() async -> [UUID: MapLocalMatchCount]
  func resetMapLocalMatchCounts(_ ruleIDs: Set<UUID>)

  func trafficBatches() -> AsyncStream<TrafficMirrorBatch>
  func bodies(for transactionID: UUID) async -> TrafficBodies?
  func searchMatches(_ conditions: [TrafficSearchCondition], in ids: [UUID]) async -> [TrafficSearchMatch]?
  func sendRequest(_ request: RepeatableRequest, appliesRules: Bool, transactionID: UUID) async -> String?
  func cancelSend(_ transactionID: UUID)
  func flush()

  func watchProbe(_ matcher: CaptureProbeMatcher) -> AsyncStream<TrafficRow>

  func recordingEvents() -> RecordingSubscription
  func recordingStateChanged(_ isRecording: Bool)
  func fullCapture() async -> [TrafficBodies]
}

public nonisolated struct ProxyDevices: Codable, Equatable, Sendable {
  public var waiting: [ProxyDevice]
  public var allowedCount: Int

  public init(waiting: [ProxyDevice] = [], allowedCount: Int = 0) {
    self.waiting = waiting
    self.allowedCount = allowedCount
  }
}

public final class UnavailableCoreClient: CoreClient {
  private static let log: Logger = .init(subsystem: "com.whitehyun.Lens", category: "CoreClient")

  public init() {
  }

  private func dropped(_ command: String = #function) {
    Self.log.fault("No core in this view's environment; dropped \(command, privacy: .public)")
  }

  public var proxyListener: ProxyListener {
    ProxyListener()
  }

  public func startProxy(with _: ProxyConfiguration) async throws -> ProxyEndpoint {
    dropped()
    throw CoreUnavailable()
  }

  public func stopProxy() async throws {
    dropped()
  }

  public func refreshAdvertisedEndpoint() -> ProxyEndpoint? {
    dropped()
    return nil
  }

  public func advertisedEndpoint(for endpoint: ProxyEndpoint) -> ProxyEndpoint {
    endpoint
  }

  public func setInspectedHosts(_: [String]) {
    dropped()
  }

  public func proxyDevices() -> AsyncStream<ProxyDevices> {
    dropped()
    return AsyncStream { $0.finish() }
  }

  public func answerProxyDevice(_: String, allows _: Bool) {
    dropped()
  }

  public func forgetProxyDevices() {
    dropped()
  }

  public func clearTraffic(_: Set<UUID>?, removal _: UUID) async -> TrafficRemovalResult? {
    dropped()
    return nil
  }

  public func deleteTransactions(_: Set<UUID>, removal _: UUID) async -> TrafficRemovalResult? {
    dropped()
    return nil
  }

  public func restoreTraffic(_: UUID) async -> Bool {
    dropped()
    return false
  }

  public func setCapturePaused(_: Bool) {
    dropped()
  }

  public func setHighlightColor(_: HighlightColor?, forTransaction _: UUID) {
    dropped()
  }

  public func setBreakpointsArmed(_: Bool) {
    dropped()
  }

  public func resumeInterception(_: UUID, with _: BreakpointInterception) {
    dropped()
  }

  public func resumeInterceptionUnchanged(_: UUID) {
    dropped()
  }

  public func dropInterception(_: UUID) {
    dropped()
  }

  public func setTeamWorkspaceRules(_: TeamWorkspaceRules) {
    dropped()
  }

  public func setTeamUser(_: UUID?) {
    dropped()
  }

  public func rulesChanged(inSpace _: UUID) {
    dropped()
  }

  public func mapLocalMatchCounts() -> AsyncStream<[UUID: MapLocalMatchCount]> {
    dropped()
    return AsyncStream { $0.finish() }
  }

  public func currentMapLocalMatchCounts() async -> [UUID: MapLocalMatchCount] {
    dropped()
    return [:]
  }

  public func resetMapLocalMatchCounts(_: Set<UUID>) {
    dropped()
  }

  public func breakpointQueue() -> AsyncStream<BreakpointQueueSnapshot> {
    dropped()
    return AsyncStream { $0.finish() }
  }

  public func currentBreakpointQueue() async -> BreakpointQueueSnapshot {
    dropped()
    return BreakpointQueueSnapshot(isArmed: false, interceptions: [])
  }

  public func trafficBatches() -> AsyncStream<TrafficMirrorBatch> {
    dropped()
    return AsyncStream { $0.finish() }
  }

  public func bodies(for _: UUID) async -> TrafficBodies? {
    dropped()
    return nil
  }

  public func searchMatches(_: [TrafficSearchCondition], in _: [UUID]) async -> [TrafficSearchMatch]? {
    dropped()
    return nil
  }

  public func cancelSend(_: UUID) {
    dropped()
  }

  public func sendRequest(_: RepeatableRequest, appliesRules _: Bool, transactionID _: UUID) async -> String? {
    dropped()
    return "Lens's core isn't available here."
  }

  public func watchProbe(_: CaptureProbeMatcher) -> AsyncStream<TrafficRow> {
    dropped()
    return AsyncStream { $0.finish() }
  }

  public func recordingEvents() -> RecordingSubscription {
    dropped()
    return .none
  }

  public func recordingStateChanged(_: Bool) {
    dropped()
  }

  public func fullCapture() async -> [TrafficBodies] {
    dropped()
    return []
  }
}

extension CoreClient {
  public func flush() {
  }
}

public struct CoreUnavailable: LocalizedError {
  public init() {
  }

  public var errorDescription: String? {
    "Lens's core isn't running. Try again."
  }
}

extension EnvironmentValues {
  @Entry public var coreClient: any CoreClient = UnavailableCoreClient()
}
