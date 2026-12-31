import Foundation
@preconcurrency import NIOCore
@preconcurrency import NIOHTTP1

public struct BreakpointInterception: Identifiable, Sendable {
  public let id: UUID
  public let transactionId: UUID
  public let createdAt: Date
  public let phase: BreakpointPhase
  public let matchedRule: BreakpointRule

  public var method: String
  public var url: String
  public let host: String
  public var headers: [(String, String)]
  public var body: Data?

  public var statusCode: UInt?
  public var statusMessage: String?

  public let requestHeaders: [(String, String)]?
  public let requestBody: Data?

  public init(
    id: UUID,
    transactionId: UUID,
    createdAt: Date = Date(),
    phase: BreakpointPhase,
    matchedRule: BreakpointRule,
    method: String,
    url: String,
    host: String? = nil,
    headers: [(String, String)],
    body: Data?,
    statusCode: UInt?,
    statusMessage: String?,
    requestHeaders: [(String, String)]?,
    requestBody: Data?,
  ) {
    self.id = id
    self.transactionId = transactionId
    self.createdAt = createdAt
    self.phase = phase
    self.matchedRule = matchedRule
    self.method = method
    self.url = url
    self.host = host ?? URL(string: url)?.host ?? ""
    self.headers = headers
    self.body = body
    self.statusCode = statusCode
    self.statusMessage = statusMessage
    self.requestHeaders = requestHeaders
    self.requestBody = requestBody
  }
}

extension BreakpointInterception: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.id == rhs.id
      && lhs.transactionId == rhs.transactionId
      && lhs.createdAt == rhs.createdAt
      && lhs.phase == rhs.phase
      && lhs.matchedRule == rhs.matchedRule
      && lhs.method == rhs.method
      && lhs.url == rhs.url
      && lhs.host == rhs.host
      && lhs.headers.elementsEqual(rhs.headers, by: ==)
      && lhs.body == rhs.body
      && lhs.statusCode == rhs.statusCode
      && lhs.statusMessage == rhs.statusMessage
      && (lhs.requestHeaders == nil) == (rhs.requestHeaders == nil)
      && (lhs.requestHeaders ?? []).elementsEqual(rhs.requestHeaders ?? [], by: ==)
      && lhs.requestBody == rhs.requestBody
  }
}

public struct BreakpointResolution: Sendable {
  public let method: String
  public let url: String
  public let headers: [(String, String)]
  public let body: Data?
  public let statusCode: UInt?
  public let statusMessage: String?
}

@Observable
@MainActor
public final class BreakpointEngine {
  public var rules: [BreakpointRule] = []
  public var inactiveRuleIDs: Set<UUID> = []
  public var deviceTargets: RuleDeviceTargets = .init()
  public var pausingRuleIDs: Set<UUID>?
  public internal(set) var activeInterceptions: [BreakpointInterception] = []

  public var isArmed = false

  private var promises: [UUID: EventLoopPromise<BreakpointResolution>] = [:]

  private var preCancelledIds: Set<UUID> = []

  @ObservationIgnored private var answeredIDs: Set<UUID> = []

  public init() {
  }

  public func addRule(_ rule: BreakpointRule) {
    rules.append(rule)
  }

  public func removeRule(id: UUID) {
    rules.removeAll { $0.id == id }
  }

  public func updateRule(_ rule: BreakpointRule) {
    if let index = rules.firstIndex(where: { $0.id == rule.id }) {
      rules[index] = rule
    }
  }

  public func matchingRule(
    fullURL: String,
    method: String,
    phase: BreakpointPhase,
    sentBy sender: TrafficClientID = .unknown,
  ) -> BreakpointRule? {
    guard isArmed else { return nil }
    for rule in rules
      where rule.isEnabled && !inactiveRuleIDs.contains(rule.id) && pausingRuleIDs?.contains(rule.id) != false {
      guard deviceTargets.applies(rule.id, to: sender) else { continue }

      switch phase {
      case .request where !rule.interceptRequest:
        continue
      case .response where !rule.interceptResponse:
        continue
      default:
        break
      }

      if let pattern = rule.matchPattern, !pattern.isEmpty {
        if !PatternMatcher.matches(fullURL: fullURL, pattern: pattern, mode: rule.matchMode) {
          continue
        }
      }

      if let ruleMethod = rule.matchMethod, !ruleMethod.isEmpty {
        if method.uppercased() != ruleMethod.uppercased() {
          continue
        }
      }

      return rule
    }
    return nil
  }

  public nonisolated func publishInterception(
    interceptionId: UUID,
    transactionId: UUID,
    phase: BreakpointPhase,
    rule: BreakpointRule,
    method: String,
    url: String,
    host: String? = nil,
    headers: [(String, String)],
    body: Data?,
    statusCode: UInt? = nil,
    statusMessage: String? = nil,
    requestHeaders: [(String, String)]? = nil,
    requestBody: Data? = nil,
    eventLoop: EventLoop,
  ) -> EventLoopFuture<BreakpointResolution> {
    let promise = eventLoop.makePromise(of: BreakpointResolution.self)
    let interception = BreakpointInterception(
      id: interceptionId,
      transactionId: transactionId,
      phase: phase,
      matchedRule: rule,
      method: method,
      url: url,
      host: host,
      headers: headers,
      body: body,
      statusCode: statusCode,
      statusMessage: statusMessage,
      requestHeaders: requestHeaders,
      requestBody: requestBody,
    )

    Task { @MainActor [self] in
      if preCancelledIds.remove(interceptionId) != nil {
        promise.fail(BreakpointError.cancelled)
        return
      }
      activeInterceptions.append(interception)
      promises[interceptionId] = promise
    }

    return promise.futureResult
  }

  public func resume(interceptionId: UUID, modified: BreakpointInterception) {
    guard let promise = promises.removeValue(forKey: interceptionId) else { return }
    activeInterceptions.removeAll { $0.id == interceptionId }

    let resolution = BreakpointResolution(
      method: modified.method,
      url: modified.url,
      headers: modified.headers,
      body: modified.body,
      statusCode: modified.statusCode,
      statusMessage: modified.statusMessage,
    )
    promise.succeed(resolution)
  }

  public func resumeOriginal(interceptionId: UUID) {
    guard let promise = promises.removeValue(forKey: interceptionId) else { return }
    guard let interception = activeInterceptions.first(where: { $0.id == interceptionId }) else {
      return
    }
    activeInterceptions.removeAll { $0.id == interceptionId }

    let resolution = BreakpointResolution(
      method: interception.method,
      url: interception.url,
      headers: interception.headers,
      body: interception.body,
      statusCode: interception.statusCode,
      statusMessage: interception.statusMessage,
    )
    promise.succeed(resolution)
  }

  public func cancel(interceptionId: UUID) {
    guard let promise = promises.removeValue(forKey: interceptionId) else {
      preCancelledIds.insert(interceptionId)
      return
    }
    activeInterceptions.removeAll { $0.id == interceptionId }
    promise.fail(BreakpointError.cancelled)
  }

  public func drop(interceptionId: UUID) {
    guard let promise = promises.removeValue(forKey: interceptionId) else { return }
    activeInterceptions.removeAll { $0.id == interceptionId }
    promise.fail(BreakpointError.dropped)
  }
}

public enum BreakpointError: Error, Sendable {
  case cancelled
  case dropped
}

public struct BreakpointQueueSnapshot: Sendable, Codable {
  public let isArmed: Bool
  public let interceptions: [BreakpointInterception]

  public init(isArmed: Bool, interceptions: [BreakpointInterception]) {
    self.isArmed = isArmed
    self.interceptions = interceptions
  }
}

extension BreakpointEngine {
  public var queueSnapshot: BreakpointQueueSnapshot {
    BreakpointQueueSnapshot(isArmed: isArmed, interceptions: activeInterceptions)
  }

  public func applyMirror(_ snapshot: BreakpointQueueSnapshot) {
    if isArmed != snapshot.isArmed {
      isArmed = snapshot.isArmed
    }
    answeredIDs.formIntersection(snapshot.interceptions.map(\.id))
    showMirrored(snapshot.interceptions.filter { !answeredIDs.contains($0.id) })
  }

  public func mirrorAnswered(_ ids: Set<UUID>) {
    answeredIDs.formUnion(ids.intersection(activeInterceptions.map(\.id)))
    showMirrored(activeInterceptions.filter { !ids.contains($0.id) })
  }

  public func clearMirror() {
    answeredIDs = []
    showMirrored([])
  }

  private func showMirrored(_ interceptions: [BreakpointInterception]) {
    if activeInterceptions.map(\.id) != interceptions.map(\.id) {
      activeInterceptions = interceptions
    }
  }
}
