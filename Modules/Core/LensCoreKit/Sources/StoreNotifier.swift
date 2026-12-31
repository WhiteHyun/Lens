import Foundation
import SQLiteData
import Synchronization

public final nonisolated class StoreNotifier: Sendable {
  private let notify: @Sendable () async -> Void
  private let delay: Duration
  private let isPending: Mutex<Bool> = .init(false)

  public convenience init(database: any DatabaseWriter, coalescing delay: Duration = .milliseconds(50)) {
    self.init(coalescing: delay) {
      try? await database.write { db in
        try db.notifyChanges(in: .fullDatabase)
      }
    }
  }

  init(coalescing delay: Duration, notify: @escaping @Sendable () async -> Void) {
    self.delay = delay
    self.notify = notify
  }

  public func noteWrite() {
    let shouldSchedule = isPending.withLock { pending in
      defer { pending = true }
      return !pending
    }
    guard shouldSchedule else { return }
    Task.detached(priority: .utility) { [self] in
      try? await Task.sleep(for: delay)
      isPending.withLock { $0 = false }
      await notify()
    }
  }
}
