import Foundation
import LensCoreKit
import LensFoundation
import LensPersistence
import Observation
import ProxyEngine
import WorkspaceStoreClient

extension AppState {
  func makeTrafficVariableUpdater() -> TrafficVariableUpdater {
    TrafficVariableUpdater(
      bodies: { [weak self] id in await self?.core.bodies(for: id) },
      write: { [weak self] write in
        guard let persistence = self?.persistence else { return false }
        let store = WorkspaceStoreClient.routed(database: persistence.database, route: persistence.route)
        return await (try? store.write(.updateVariableFromTraffic(write))) != nil
      },
    )
  }

  func followTrafficVariables() async {
    guard let database = persistence?.database else { return }
    let updater = trafficVariableUpdater
    var following: Task<Void, Never>?
    defer { following?.cancel() }
    var followed: UUID?
    for await spaceID in Observations({ [weak self] in self?.activeSpaceId }) {
      guard let spaceID else { return }
      guard spaceID != followed else { continue }
      followed = spaceID
      following?.cancel()
      updater.stop()
      following = Task { [trafficMirror] in
        await updater.follow(spaceID: spaceID, database: database) {
          trafficMirror.transactions.map(TrafficRow.init)
        }
      }
    }
  }

  func trafficVariablesSaw(_ batch: TrafficMirrorBatch) {
    if batch.isFullSnapshot {
      trafficVariableUpdater.sweep(batch.rows)
    } else {
      trafficVariableUpdater.rowsChanged(batch.rows)
    }
  }
}
