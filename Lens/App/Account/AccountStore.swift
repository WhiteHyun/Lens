import Foundation
import OSLog

nonisolated enum AccountState: nonisolated Equatable {
  case unbound
  case bootstrapping(UUID)
  case ready(UUID)
  case failed(UUID)
}

nonisolated struct AccountClient {
  var bootstrapAccount: @Sendable () async throws -> Void
  var deleteAccount: @Sendable () async throws -> Void

  nonisolated init(
    bootstrapAccount: @escaping @Sendable () async throws -> Void = {
    },
    deleteAccount: @escaping @Sendable () async throws -> Void = {
    },
  ) {
    self.bootstrapAccount = bootstrapAccount
    self.deleteAccount = deleteAccount
  }

  nonisolated static func live(
    authorization: LensAuthorizationClient = .unavailable
  ) -> AccountClient {
    let apiClient = AccountAPIClient.live(authorization: authorization)
    return AccountClient(
      bootstrapAccount: { try await apiClient.bootstrapAccount() },
      deleteAccount: { try await apiClient.deleteAccount() },
    )
  }

  nonisolated static let preview: AccountClient = .init()
}

@Observable
@MainActor
final class AccountStore {
  private nonisolated static let logger: Logger = .init(
    subsystem: "com.whitehyun.Lens",
    category: "AccountStore",
  )

  private let client: AccountClient
  private let bootstrapRetryDelay: @Sendable (Int) async -> Void

  private(set) var accountState: AccountState = .unbound
  private(set) var isOfflineLocal = false
  private var bootstrapGeneration = 0
  private var bootstrapRetryTask: Task<Void, Never>?
  private var bootstrapRetryAttempt = 0
  private var activeAccountID: UUID?

  var allowsAccountMutations: Bool {
    !isOfflineLocal && activeAccountID != nil
  }

  init(
    client: AccountClient = .live(),
    accountID: UUID? = nil,
    bootstrapRetryDelay: @escaping @Sendable (Int) async -> Void = { attempt in
      let seconds = min(1 << min(attempt, 4), 30)
      try? await Task.sleep(for: .seconds(seconds))
    },
  ) {
    self.client = client
    self.bootstrapRetryDelay = bootstrapRetryDelay
    activeAccountID = accountID
    if let accountID {
      accountState = .ready(accountID)
    }
  }

  func bootstrapAccount(for accountID: UUID) async {
    isOfflineLocal = false
    cancelBootstrapRetry()
    await performBootstrap(for: accountID, retryAttempt: 0)
  }

  func retryAccountBootstrapIfNeeded(for accountID: UUID) async {
    switch accountState {
    case .unbound:
      break
    case let .ready(activeAccountID) where activeAccountID != accountID:
      break
    case let .failed(failedAccountID)
      where failedAccountID == accountID && bootstrapRetryTask == nil:
      break
    case .bootstrapping, .ready, .failed:
      return
    }
    await bootstrapAccount(for: accountID)
  }

  func bindAccount(_ accountID: UUID) {
    isOfflineLocal = false
    guard activeAccountID != accountID else { return }
    invalidateAccountOperations()
    activeAccountID = accountID
    accountState = .ready(accountID)
  }

  func enterOfflineLocal(for accountID: UUID) {
    invalidateAccountOperations()
    activeAccountID = accountID
    isOfflineLocal = true
    accountState = .ready(accountID)
  }

  func clearAccount(_ accountID: UUID?) {
    guard accountID == nil || activeAccountID == accountID else { return }
    invalidateAccountOperations()
    activeAccountID = nil
    isOfflineLocal = false
    accountState = .unbound
  }

  func deleteAccount() async throws {
    guard allowsAccountMutations else { throw AccountAPIError.authenticationUnavailable }
    let accountIDAtStart = activeAccountID
    try await client.deleteAccount()
    clearAccount(accountIDAtStart)
  }

  private func performBootstrap(for accountID: UUID, retryAttempt: Int) async {
    bindAccount(accountID)
    accountState = .bootstrapping(accountID)
    bootstrapGeneration += 1
    let generation = bootstrapGeneration
    do {
      try await client.bootstrapAccount()
      guard activeAccountID == accountID, generation == bootstrapGeneration else { return }
      accountState = .ready(accountID)
      bootstrapRetryAttempt = 0
      bootstrapRetryTask = nil
    } catch {
      guard activeAccountID == accountID, generation == bootstrapGeneration else { return }
      accountState = .failed(accountID)
      Self.logger.error("Failed to bootstrap Lens account: \(error)")
      if isBootstrapRetryable(error) {
        scheduleBootstrapRetry(for: accountID, attempt: retryAttempt + 1)
      }
    }
  }

  private func invalidateAccountOperations() {
    bootstrapGeneration += 1
    cancelBootstrapRetry()
  }

  private func cancelBootstrapRetry() {
    bootstrapRetryTask?.cancel()
    bootstrapRetryTask = nil
    bootstrapRetryAttempt = 0
  }

  private func scheduleBootstrapRetry(for accountID: UUID, attempt: Int) {
    bootstrapRetryTask?.cancel()
    bootstrapRetryAttempt = attempt
    let delay = bootstrapRetryDelay
    bootstrapRetryTask = Task { [weak self] in
      await delay(attempt)
      guard !Task.isCancelled else { return }
      guard
        let self,
        activeAccountID == accountID,
        bootstrapRetryAttempt == attempt
      else { return }
      await performBootstrap(for: accountID, retryAttempt: attempt)
    }
  }

  private func isBootstrapRetryable(_ error: any Error) -> Bool {
    if error is CancellationError {
      return false
    }
    if error is URLError {
      return true
    }
    guard let apiError = error as? AccountAPIError else { return true }
    switch apiError {
    case .installationCredentialUnavailable, .invalidResponse:
      return true
    case let .httpStatus(status, _):
      return status == 408 || status == 429 || status >= 500
    case .authenticationUnavailable, .reauthenticationRequired, .invalidBaseURL, .decodingFailed:
      return false
    }
  }
}
