import CloudKit
import Foundation
import LensDatabase
import LensFoundation
import LensSync
import SpaceAccessClient
import SQLiteData
import SyncClient
import Synchronization

public final nonisolated class CoreDatabase: Sendable {
  private let open: @Sendable () throws -> any DatabaseWriter
  private let opened: Mutex<(any DatabaseWriter)?> = .init(nil)

  public init(open: @escaping @Sendable () throws -> any DatabaseWriter) {
    self.open = open
  }

  public func writer() throws -> any DatabaseWriter {
    try opened.withLock { current in
      if let current {
        return current
      }
      let writer = try open()
      current = writer
      return writer
    }
  }
}

@MainActor
public final class CoreSync {
  public typealias EngineFactory = @MainActor (any DatabaseWriter, PersonalSyncManager) throws -> SyncEngine?

  private let database: CoreDatabase
  private let makeManager: @MainActor () -> PersonalSyncManager
  private let makeEngine: EngineFactory
  private var starting: Task<PersonalSyncManager, Never>?

  public convenience init(database: CoreDatabase, defaults: UserDefaults) {
    self.init(
      database: database,
      makeManager: { PersonalSyncManager(userDefaults: defaults) },
      makeEngine: { writer, manager in
        guard PersonalSyncEngine.currentProcessCanAccessContainer else { return nil }
        return try PersonalSyncEngine.make(database: writer, delegate: manager)
      },
    )
  }

  public init(
    database: CoreDatabase,
    makeManager: @escaping @MainActor () -> PersonalSyncManager,
    makeEngine: @escaping EngineFactory,
  ) {
    self.database = database
    self.makeManager = makeManager
    self.makeEngine = makeEngine
  }

  private func manager() async -> PersonalSyncManager {
    if let starting {
      return await starting.value
    }
    let task = Task { await start() }
    starting = task
    return await task.value
  }

  private func start() async -> PersonalSyncManager {
    let manager = makeManager()
    do {
      let writer = try database.writer()
      if let engine = try makeEngine(writer, manager) {
        manager.attach(
          syncEngine: engine,
          database: writer,
          reseedLocalData: { engine in
            try await PersonalSyncEngine.resetAccountMetadataAndReseed(database: writer, syncEngine: engine)
          },
        )
      } else {
        manager.attach(
          syncEngine: nil,
          database: writer,
          bootstrapError: PersonalSyncConfigurationError.missingCloudKitEntitlement,
        )
      }
    } catch {
      manager.attach(syncEngine: nil, bootstrapError: error)
    }
    manager.suspend()
    return manager
  }

  public func setFollowed(_ followed: Bool) async {
    if followed {
      let manager = await manager()
      Task { await manager.resume() }
    } else if let starting {
      await starting.value.suspend()
    }
  }

  public func runAlone() async -> Bool {
    let manager = await manager()
    guard !manager.workspaceMutationsAreBlocked else { return false }
    Task { await manager.resume() }
    return true
  }

  private func served() async -> SyncClient {
    await SyncClient.serving(manager())
  }

  private func shared() async throws -> SpaceSharingClient {
    try await SpaceSharingClient.live(database: database.writer(), syncManager: manager())
  }

  public var client: SyncClient {
    SyncClient(
      states: { [self] in await served().states() },
      setEnabled: { [self] enabled in await served().setEnabled(enabled) },
      syncNow: { [self] in await served().syncNow() },
      fetchRemoteChanges: { [self] in await served().fetchRemoteChanges() },
      refreshAccountStatus: { [self] in await served().refreshAccountStatus() },
      refreshSharing: { false },
      dismissAccountChange: { [self] in Task { await served().dismissAccountChange() } },
      dismissError: { [self] in Task { await served().dismissError() } },
    )
  }

  public var sharing: SpaceSharingClient {
    SpaceSharingClient(
      spaceIDs: { [self] in try await shared().spaceIDs() },
      context: { [self] space in try await shared().context(space) },
      prepareForSharing: { [self] in try await shared().prepareForSharing() },
      createShare: { [self] record in try await shared().createShare(record) },
      existingShare: { [self] space in try await shared().existingShare(space) },
      acceptShare: { [self] invitation in try await shared().acceptShare(invitation) },
      stopSharing: { [self] record in try await shared().stopSharing(record) },
      refreshAfterSharing: { [self] in try await shared().refreshAfterSharing() },
    )
  }
}

@MainActor
public struct CoreSpaceAccess {
  public var access: (_ spaceID: UUID) async -> SpaceAccess
  public var settle: (_ spaceID: UUID) async -> WorkspaceMutationSettlement

  public init(
    access: @escaping (_ spaceID: UUID) async -> SpaceAccess,
    settle: @escaping (_ spaceID: UUID) async -> WorkspaceMutationSettlement,
  ) {
    self.access = access
    self.settle = settle
  }

  public static func live(database: CoreDatabase, sync: CoreSync?) -> CoreSpaceAccess {
    CoreSpaceAccess(
      access: { spaceID in
        guard let writer = try? database.writer() else { return .unavailable }
        guard let sync else {
          let access = await nominalAccess(to: spaceID, in: writer)
          return access.isShared ? .unavailable : access
        }
        return await sync.access(to: spaceID, in: writer)
      },
      settle: { spaceID in
        guard let sync, let writer = try? database.writer() else { return .synchronized(.unavailable) }
        return await sync.settleSharedWrite(to: spaceID, in: writer)
      },
    )
  }

  static func nominalAccess(to spaceID: UUID, in database: any DatabaseReader) async -> SpaceAccess {
    let context = try? await database.read { db in
      try SpaceSharingContext.read(spaceID, db: db, syncIsAvailable: true)
    }
    guard let context else { return spaceID == Space.defaultID ? .personal : .unavailable }
    return SpaceSharingManager.resolve(context.projection).access
  }
}

extension CoreSync {
  func access(to spaceID: UUID, in database: any DatabaseReader) async -> SpaceAccess {
    let nominal = await CoreSpaceAccess.nominalAccess(to: spaceID, in: database)
    let manager = await manager()
    guard nominal.isShared else { return manager.gated(nominal) }
    guard await runAlone() else { return .unavailable }
    if manager.accountStatus == .checking {
      _ = await manager.refreshAccountStatus()
    }
    return manager.gated(nominal)
  }

  func settleSharedWrite(to spaceID: UUID, in database: any DatabaseReader) async -> WorkspaceMutationSettlement {
    await manager().settleSharedWrite {
      await CoreSpaceAccess.nominalAccess(to: spaceID, in: database)
    }
  }
}
