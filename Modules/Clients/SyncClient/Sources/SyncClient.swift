import Dependencies
import DependenciesMacros
import Foundation

public struct SpacesSync: Equatable, Sendable, Codable {
  public enum AccountStatus: Equatable, Sendable, Codable {
    case checking
    case available
    case noAccount
    case restricted
    case temporarilyUnavailable
    case couldNotDetermine
    case failed(String)
  }

  public enum AccountChange: Equatable, Sendable, Codable {
    case signedOut
    case switchedAccounts
  }

  public var accountStatus: AccountStatus
  public var isConfigured: Bool
  public var isEnabled: Bool
  public var isRunning: Bool
  public var isSynchronizing: Bool
  public var canSyncNow: Bool
  public var lastSyncActivityDate: Date?
  public var accountChange: AccountChange?
  public var lastError: String?
  public var lastErrorCode: String?
  public var hasSharedSpaces: Bool
  public var canUseSynchronizedSpaces: Bool
  public var workspaceMutationsAreBlocked: Bool

  public init(
    accountStatus: AccountStatus = .checking,
    isConfigured: Bool = true,
    isEnabled: Bool = false,
    isRunning: Bool = false,
    isSynchronizing: Bool = false,
    canSyncNow: Bool = false,
    lastSyncActivityDate: Date? = nil,
    accountChange: AccountChange? = nil,
    lastError: String? = nil,
    lastErrorCode: String? = nil,
    hasSharedSpaces: Bool = false,
    canUseSynchronizedSpaces: Bool = false,
    workspaceMutationsAreBlocked: Bool = false,
  ) {
    self.accountStatus = accountStatus
    self.isConfigured = isConfigured
    self.isEnabled = isEnabled
    self.isRunning = isRunning
    self.isSynchronizing = isSynchronizing
    self.canSyncNow = canSyncNow
    self.lastSyncActivityDate = lastSyncActivityDate
    self.accountChange = accountChange
    self.lastError = lastError
    self.lastErrorCode = lastErrorCode
    self.hasSharedSpaces = hasSharedSpaces
    self.canUseSynchronizedSpaces = canUseSynchronizedSpaces
    self.workspaceMutationsAreBlocked = workspaceMutationsAreBlocked
  }
}

@DependencyClient
public struct SyncClient: Sendable {
  public var states: @Sendable () async -> AsyncStream<SpacesSync> = { .finished }
  public var setEnabled: @MainActor @Sendable (_ enabled: Bool) async -> Bool = { $0 }
  public var syncNow: @MainActor @Sendable () async -> Bool = { false }
  public var fetchRemoteChanges: @MainActor @Sendable () async -> Bool = { false }
  public var refreshAccountStatus: @MainActor @Sendable () async -> Void
  public var refreshSharing: @MainActor @Sendable () async -> Bool = { false }
  public var dismissAccountChange: @MainActor @Sendable () -> Void
  public var dismissError: @MainActor @Sendable () -> Void
}

extension SyncClient: TestDependencyKey {
  public static let testValue: SyncClient = .init()
}

extension DependencyValues {
  public var sync: SyncClient {
    get { self[SyncClient.self] }
    set { self[SyncClient.self] = newValue }
  }
}
