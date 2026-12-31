import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import WorkspaceStoreClient

@MainActor
final class CoreTrafficVariables {
  private let coordinator: ProxyCoordinator
  private let database: @MainActor () -> (any DatabaseReader)?
  private let writer: @MainActor () -> (any DatabaseWriter)?
  private var running: Task<Void, Never>?
  private var updater: TrafficVariableUpdater?

  init(
    coordinator: ProxyCoordinator,
    database: @escaping @MainActor () -> (any DatabaseReader)?,
    writer: @escaping @MainActor () -> (any DatabaseWriter)?,
  ) {
    self.coordinator = coordinator
    self.database = database
    self.writer = writer
  }

  func start() {
    guard running == nil else { return }
    let updater = TrafficVariableUpdater(
      bodies: { [coordinator] id in await coordinator.bodies(for: id) },
      write: { [writer] write in
        guard let writer = writer() else { return false }
        return await (try? writer.write { db in
          try WorkspaceWrites.apply(.updateVariableFromTraffic(write), db: db)
        }) != nil
      },
    )
    self.updater = updater
    running = Task { [weak self] in await self?.followActiveSpace(with: updater) }
  }

  func stop() {
    running?.cancel()
    running = nil
    updater?.stop()
    updater = nil
  }

  func idle() async {
    await updater?.idle()
  }

  private static func read(_ batches: AsyncStream<TrafficMirrorBatch>, with updater: TrafficVariableUpdater) async {
    for await batch in batches {
      if batch.isFullSnapshot {
        updater.sweep(batch.rows)
      } else {
        updater.rowsChanged(batch.rows)
      }
    }
  }

  private func followActiveSpace(with updater: TrafficVariableUpdater) async {
    var following: Task<Void, Never>?
    defer { following?.cancel() }
    var followed: UUID?
    while !Task.isCancelled {
      if let spaceID = coordinator.activeSpaceID, spaceID != followed {
        followed = spaceID
        following?.cancel()
        updater.stop()
        following = Task { [weak self] in await self?.follow(spaceID, with: updater) }
      }
      await ProxyCoordinator.nextChange { [coordinator] in _ = coordinator.activeSpaceID }
    }
  }

  private func follow(_ spaceID: UUID, with updater: TrafficVariableUpdater) async {
    guard
      let database = database(),
      let targets = try? await database.read({ db in try TargetsRequest(spaceID: spaceID).fetch(db) }),
      !targets.isEmpty, !Task.isCancelled,
      let writer = writer()
    else { return }
    async let batches: Void = Self.read(coordinator.trafficBatches(), with: updater)
    await updater.follow(spaceID: spaceID, database: writer) { [coordinator] in
      coordinator.trafficStore.transactions.map(TrafficRow.init)
    }
    await batches
  }
}
