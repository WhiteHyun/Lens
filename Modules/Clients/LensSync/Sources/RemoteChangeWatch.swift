import Foundation
import LensDatabase
import SQLiteData
import StructuredQueries

// SQLiteData: doesn't say what a fetch brought, so its metadata is compared.
public nonisolated struct RemoteChangeProbe: Equatable, Sendable {
  var writes: Int
  var digest: Int

  public static func read(_ database: any DatabaseWriter, since earlier: Self? = nil) async throws -> Self {
    try await database.write { db in
      let writes = try #sql("SELECT total_changes()", as: Int.self).fetchOne(db) ?? 0
      if let earlier, earlier.writes == writes {
        return earlier
      }
      guard try LensDatabase.syncMetadataTableExists(in: db) else {
        return RemoteChangeProbe(writes: writes, digest: 0)
      }
      var hasher = Hasher()
      let records = try #sql(
        """
        SELECT lastKnownServerRecord
        FROM sqlitedata_icloud_metadata
        WHERE lastKnownServerRecord IS NOT NULL
        ORDER BY recordType, recordPrimaryKey
        """,
        as: [UInt8].self,
      )
      .fetchAll(db)
      hasher.combine(records)
      let shares = try #sql(
        """
        SELECT share
        FROM sqlitedata_icloud_metadata
        WHERE share IS NOT NULL
        ORDER BY recordType, recordPrimaryKey
        """,
        as: [UInt8].self,
      )
      .fetchAll(db)
      hasher.combine(shares)
      return RemoteChangeProbe(writes: writes, digest: hasher.finalize())
    }
  }

  public func differs(from earlier: Self) -> Bool {
    digest != earlier.digest
  }
}

@MainActor
public final class RemoteChangeWatch {
  public static let frontInterval: Duration = .seconds(10)
  public static let backInterval: Duration = .seconds(30)

  private let interval: @MainActor () -> Duration?
  private let fetch: @MainActor () async -> Void
  private let sleep: @concurrent @Sendable (Duration) async throws -> Void
  private var timer: Task<Void, Never>?
  private var isFetching = false

  public init(
    interval: @escaping @MainActor () -> Duration?,
    fetch: @escaping @MainActor () async -> Void,
    sleep: @escaping @concurrent @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
  ) {
    self.interval = interval
    self.fetch = fetch
    self.sleep = sleep
  }

  public func restart(fetchingNow: Bool) {
    timer?.cancel()
    timer = Task { [weak self] in
      if fetchingNow {
        await self?.fetchOnce()
      }
      while !Task.isCancelled {
        guard let self else { return }
        let wait = interval() ?? Self.frontInterval
        do {
          try await sleep(wait)
        } catch {
          return
        }
        guard !Task.isCancelled, interval() != nil else { continue }
        await fetchOnce()
      }
    }
  }

  public func stop() {
    timer?.cancel()
    timer = nil
  }

  private func fetchOnce() async {
    guard !isFetching else { return }
    isFetching = true
    defer { isFetching = false }
    await fetch()
  }
}
