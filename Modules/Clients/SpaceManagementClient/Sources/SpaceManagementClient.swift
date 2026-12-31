import Dependencies
import DependenciesMacros
import Foundation
import LensFoundation
import ProxyEngine
import SpaceAccessClient

public nonisolated struct SpaceRuleDigest: Equatable, Sendable {
  public let kind: AppliedRule.Kind
  public let name: String

  public init(kind: AppliedRule.Kind, name: String) {
    self.kind = kind
    self.name = name
  }
}

public nonisolated struct SpaceSummaries: Equatable, Sendable {
  public var ruleCounts: [UUID: Int]
  public var sessionCounts: [UUID: Int]
  public var ruleDigests: [UUID: [SpaceRuleDigest]]

  public init(
    ruleCounts: [UUID: Int] = [:],
    sessionCounts: [UUID: Int] = [:],
    ruleDigests: [UUID: [SpaceRuleDigest]] = [:],
  ) {
    self.ruleCounts = ruleCounts
    self.sessionCounts = sessionCounts
    self.ruleDigests = ruleDigests
  }
}

public nonisolated struct SpaceContents: Equatable, Sendable {
  public var savedSessions: Int
  public var savedRequests: Int
  public var rules: Int
  public var mutedHosts: Int

  public init(savedSessions: Int = 0, savedRequests: Int = 0, rules: Int = 0, mutedHosts: Int = 0) {
    self.savedSessions = savedSessions
    self.savedRequests = savedRequests
    self.rules = rules
    self.mutedHosts = mutedHosts
  }
}

public nonisolated struct SpaceSharingSnapshot: Equatable, Sendable {
  public var statuses: [UUID: SpaceSharingStatus]
  public var isWorking: Bool

  public init(statuses: [UUID: SpaceSharingStatus] = [:], isWorking: Bool = false) {
    self.statuses = statuses
    self.isWorking = isWorking
  }
}

@DependencyClient
public struct SpaceManagementClient: Sendable {
  public var sharing: @Sendable () async -> AsyncStream<SpaceSharingSnapshot> = { AsyncStream { $0.finish() } }
  public var summaries: @MainActor @Sendable () -> SpaceSummaries = { SpaceSummaries() }
  public var contents: @MainActor @Sendable (UUID) -> SpaceContents?
  public var switchSpace: @MainActor @Sendable (UUID) -> Void
  public var updateSpace: @MainActor @Sendable (Space) -> Void
  public var deleteSpace: @MainActor @Sendable (UUID) -> Void
  public var shareSpace: @MainActor @Sendable (UUID) -> Void
  public var manageSharing: @MainActor @Sendable (UUID) -> Void
  public var showSharedSpaceDetails: @MainActor @Sendable (UUID) async -> Void
}

extension SpaceManagementClient: TestDependencyKey {
  public static let testValue: SpaceManagementClient = .init()
}

extension DependencyValues {
  public var spaceManagement: SpaceManagementClient {
    get { self[SpaceManagementClient.self] }
    set { self[SpaceManagementClient.self] = newValue }
  }
}
