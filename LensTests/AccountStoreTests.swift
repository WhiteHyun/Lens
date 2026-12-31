import Foundation
import Testing
@testable import Lens

private let testAccountID: UUID = .init(uuidString: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA")!
private let otherAccountID: UUID = .init(uuidString: "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB")!

@MainActor
struct AccountStoreTests {
  @Test
  func `a cleared account cannot be deleted`() async {
    let probe = AccountMutationProbe()
    let store = AccountStore(
      client: AccountClient(deleteAccount: { await probe.record() }),
      accountID: testAccountID,
    )
    #expect(store.allowsAccountMutations)

    store.clearAccount(testAccountID)

    #expect(store.accountState == .unbound)
    #expect(!store.allowsAccountMutations)
    await #expect(throws: AccountAPIError.authenticationUnavailable) {
      try await store.deleteAccount()
    }
    #expect(await probe.count == 0)
  }

  @Test
  func `bootstrap makes the account ready`() async {
    let store = AccountStore(client: AccountClient())

    await store.bootstrapAccount(for: testAccountID)

    #expect(store.accountState == .ready(testAccountID))
    #expect(store.allowsAccountMutations)
  }

  @Test
  func `a rejected bootstrap fails without retrying`() async {
    let retryDelay = AccountBootstrapRetryDelayProbe()
    let store = AccountStore(
      client: AccountClient(bootstrapAccount: { throw AccountAPIError.httpStatus(403, message: nil) }),
      bootstrapRetryDelay: { attempt in await retryDelay.wait(attempt: attempt) },
    )

    await store.bootstrapAccount(for: testAccountID)

    #expect(store.accountState == .failed(testAccountID))
    #expect(await retryDelay.startedAttempt == nil)
  }

  @Test
  func `a transient bootstrap failure retries for the same account`() async {
    let bootstrapProbe = AccountBootstrapProbe()
    let retryDelay = AccountBootstrapRetryDelayProbe()
    let store = AccountStore(
      client: AccountClient(bootstrapAccount: { try await bootstrapProbe.waitForBootstrap() }),
      bootstrapRetryDelay: { attempt in await retryDelay.wait(attempt: attempt) },
    )

    let initialBootstrap = Task { await store.bootstrapAccount(for: testAccountID) }
    await bootstrapProbe.waitUntilStarted(count: 1)
    await bootstrapProbe.fail(throwing: URLError(.notConnectedToInternet))
    await initialBootstrap.value

    #expect(store.accountState == .failed(testAccountID))
    await retryDelay.waitUntilStarted(attempt: 1)
    await store.retryAccountBootstrapIfNeeded(for: testAccountID)
    #expect(await bootstrapProbe.requestCount == 1)

    await retryDelay.finish()
    await bootstrapProbe.waitUntilStarted(count: 1)
    #expect(store.accountState == .bootstrapping(testAccountID))
    await bootstrapProbe.finish()
    await store.waitForAccountState(.ready(testAccountID))
  }

  @Test
  func `offline local selects the account without the network`() async {
    let probe = AccountMutationProbe()
    let store = AccountStore(
      client: AccountClient(
        bootstrapAccount: { await probe.record() },
        deleteAccount: { await probe.record() },
      )
    )

    store.enterOfflineLocal(for: testAccountID)

    #expect(store.isOfflineLocal)
    #expect(store.accountState == .ready(testAccountID))
    #expect(!store.allowsAccountMutations)
    await #expect(throws: AccountAPIError.authenticationUnavailable) {
      try await store.deleteAccount()
    }
    #expect(await probe.count == 0)
  }

  @Test
  func `a finished deletion keeps an account selected while it was in flight`() async throws {
    let deletionProbe = AccountDeletionProbe()
    let store = AccountStore(
      client: AccountClient(deleteAccount: { await deletionProbe.waitForDeletion() }),
      accountID: testAccountID,
    )

    let deletion = Task { try await store.deleteAccount() }
    await deletionProbe.waitUntilStarted()
    store.bindAccount(otherAccountID)
    await deletionProbe.finish()
    try await deletion.value

    #expect(store.accountState == .ready(otherAccountID))
  }

  @Test
  func `a bootstrap that finishes after an account switch is ignored`() async {
    let bootstrapProbe = AccountBootstrapProbe()
    let store = AccountStore(
      client: AccountClient(bootstrapAccount: { try await bootstrapProbe.waitForBootstrap() })
    )

    let bootstrap = Task { await store.bootstrapAccount(for: testAccountID) }
    await bootstrapProbe.waitUntilStarted(count: 1)
    store.bindAccount(otherAccountID)
    await bootstrapProbe.fail(throwing: AccountAPIError.httpStatus(403, message: nil))
    await bootstrap.value

    #expect(store.accountState == .ready(otherAccountID))
  }
}

extension AccountStore {
  fileprivate func waitForAccountState(_ expected: AccountState) async {
    while accountState != expected {
      await Task.yield()
    }
  }
}

private actor AccountMutationProbe {
  private(set) var count = 0

  func record() {
    count += 1
  }
}

private actor AccountBootstrapProbe {
  private var continuations: [CheckedContinuation<Void, any Error>] = []
  private var startedWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
  private(set) var requestCount = 0

  func waitForBootstrap() async throws {
    requestCount += 1
    try await withCheckedThrowingContinuation { continuation in
      continuations.append(continuation)
      resumeStartedWaiters()
    }
  }

  func waitUntilStarted(count: Int) async {
    guard continuations.count < count else { return }
    await withCheckedContinuation { continuation in
      startedWaiters.append((count, continuation))
    }
  }

  func finish() {
    continuations.removeFirst().resume()
  }

  func fail(throwing error: any Error) {
    continuations.removeFirst().resume(throwing: error)
  }

  private func resumeStartedWaiters() {
    var pending = [(count: Int, continuation: CheckedContinuation<Void, Never>)]()
    for waiter in startedWaiters {
      if continuations.count >= waiter.count {
        waiter.continuation.resume()
      } else {
        pending.append(waiter)
      }
    }
    startedWaiters = pending
  }
}

private actor AccountBootstrapRetryDelayProbe {
  private var delayContinuation: CheckedContinuation<Void, Never>?
  private(set) var startedAttempt: Int?
  private var startedWaiters: [(Int, CheckedContinuation<Void, Never>)] = []

  func wait(attempt: Int) async {
    startedAttempt = attempt
    var pending = [(Int, CheckedContinuation<Void, Never>)]()
    for waiter in startedWaiters {
      if waiter.0 == attempt {
        waiter.1.resume()
      } else {
        pending.append(waiter)
      }
    }
    startedWaiters = pending
    await withCheckedContinuation { continuation in
      delayContinuation = continuation
    }
  }

  func waitUntilStarted(attempt: Int) async {
    if startedAttempt == attempt {
      return
    }
    await withCheckedContinuation { continuation in
      startedWaiters.append((attempt, continuation))
    }
  }

  func finish() {
    delayContinuation?.resume()
    delayContinuation = nil
  }
}

private actor AccountDeletionProbe {
  private var deletionContinuation: CheckedContinuation<Void, Never>?
  private var startedContinuation: CheckedContinuation<Void, Never>?

  func waitForDeletion() async {
    await withCheckedContinuation { continuation in
      deletionContinuation = continuation
      startedContinuation?.resume()
      startedContinuation = nil
    }
  }

  func waitUntilStarted() async {
    guard deletionContinuation == nil else { return }
    await withCheckedContinuation { continuation in
      startedContinuation = continuation
    }
  }

  func finish() {
    deletionContinuation?.resume()
    deletionContinuation = nil
  }
}
