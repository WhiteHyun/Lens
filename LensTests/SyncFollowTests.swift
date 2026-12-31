import CloudKit
import Foundation
import LensSync
import SyncClient
import Synchronization
import Testing

@MainActor
struct SyncFollowTests {
  private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0 ..< 400 where !condition() {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  @Test
  func `a suspended manager leaves its engine alone until it is resumed`() async throws {
    let suite = "lens.syncfollow.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let asked = Mutex(0)
    let manager = PersonalSyncManager(userDefaults: defaults, accountStatusProvider: {
      asked.withLock { $0 += 1 }
      return .noAccount
    })
    manager.attach(syncEngine: nil)

    manager.suspend()
    await manager.prepare()
    #expect(asked.withLock { $0 } == 0)
    #expect(manager.accountStatus == .checking)
    await #expect(throws: PersonalSyncConfigurationError.self) {
      try await manager.prepareForSharing()
    }

    await manager.resume()
    #expect(asked.withLock { $0 } == 1)
    #expect(manager.accountStatus == .noAccount)
  }

  @Test
  func `a manager that follows the core shows its sync, passes commands on, and takes sync back`() async throws {
    let suite = "lens.syncfollow.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let manager = PersonalSyncManager(userDefaults: defaults, accountStatusProvider: { .noAccount })
    manager.attach(syncEngine: nil)
    var runs = [String]()
    manager.configureCallbacks(
      onWillSynchronize: { runs.append("will") },
      onDidSynchronize: { runs.append("did") },
    )
    var databaseChanges = 0
    let commands = Mutex([String]())
    let (states, feed) = AsyncStream.makeStream(of: SpacesSync.self)
    let core = SyncClient(
      states: { states },
      setEnabled: { enabled in
        commands.withLock { $0.append("setEnabled \(enabled)") }
        return enabled
      },
      syncNow: {
        commands.withLock { $0.append("syncNow") }
        return true
      },
      fetchRemoteChanges: { false },
      refreshAccountStatus: { commands.withLock { $0.append("refreshAccountStatus") } },
      refreshSharing: { false },
      dismissAccountChange: { commands.withLock { $0.append("dismissAccountChange") } },
      dismissError: { commands.withLock { $0.append("dismissError") } },
    )

    await manager.follow(core) { databaseChanges += 1 }
    #expect(manager.isFollowingCore)
    let syncedAt = Date(timeIntervalSince1970: 1_700_000_000)
    var running = SpacesSync(
      accountStatus: .available,
      isConfigured: true,
      isEnabled: true,
      isRunning: true,
      isSynchronizing: true,
      lastSyncActivityDate: syncedAt,
      accountChange: .switchedAccounts,
      canUseSynchronizedSpaces: true,
      workspaceMutationsAreBlocked: true,
    )
    feed.yield(running)
    await waitUntil { manager.isSynchronizing }
    #expect(manager.accountStatus == .available)
    #expect(manager.isConfigured && manager.isEnabled && manager.isRunning)
    #expect(manager.canUseSynchronizedSpaces)
    #expect(manager.workspaceMutationsAreBlocked)
    #expect(!manager.canSyncNow)
    #expect(manager.lastSyncActivityDate == syncedAt)
    #expect(manager.accountChangeNotice == .switchedAccounts)

    running.isSynchronizing = false
    running.workspaceMutationsAreBlocked = false
    running.lastError = "iCloud is busy."
    feed.yield(running)
    await waitUntil { !manager.isSynchronizing }
    #expect(runs == ["will", "did"])
    #expect(databaseChanges == 2)
    #expect(manager.canSyncNow)
    #expect(manager.lastError == "iCloud is busy.")

    let issue = PersonalSyncConfigurationError.syncDisabled
    running.lastErrorCode = issue.rawValue
    running.lastError = "fallback"
    feed.yield(running)
    await waitUntil { manager.lastError == issue.localizedDescription }
    #expect(manager.lastError == issue.localizedDescription)
    running.lastErrorCode = nil
    running.lastError = nil
    feed.yield(running)
    await waitUntil { manager.lastError == nil }
    #expect(manager.lastError == nil)

    #expect(await manager.syncNow())
    await manager.setEnabled(false)
    #expect(await manager.refreshAccountStatus())
    manager.dismissError()
    manager.dismissAccountChangeNotice()
    await manager.prepare()
    #expect(commands.withLock { $0 } == [
      "syncNow",
      "setEnabled false",
      "refreshAccountStatus",
      "dismissError",
      "dismissAccountChange",
    ])

    await manager.follow(nil)
    #expect(!manager.isFollowingCore)
    #expect(!manager.isConfigured)
    #expect(!manager.isEnabled)
    #expect(manager.accountStatus == .noAccount)
    #expect(!manager.workspaceMutationsAreBlocked)
    #expect(await !manager.syncNow())
    #expect(commands.withLock { $0.count } == 5)
  }
}
