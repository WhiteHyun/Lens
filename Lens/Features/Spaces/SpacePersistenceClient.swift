import Dependencies
import Foundation
import LensFoundation
import LensPersistence
import LensSync
import SpaceAccessClient

extension SpaceAccessClient {
  @MainActor
  init(manager: SpaceSharingManager, syncManager: PersonalSyncManager) {
    self.init(
      access: { [weak manager] spaceID in
        guard let manager else { return .unavailable }
        return syncManager.gated(manager.access(for: spaceID))
      },
      workspaceMutationsAllowed: { !syncManager.workspaceMutationsAreBlocked },
      personalSpaceCreated: { [weak manager] spaceID in
        manager?.registerPersonalSpace(spaceID)
        Task { @MainActor [weak manager] in
          await manager?.refreshAllAccess()
        }
      },
      requestRefresh: { [weak manager] _ in
        Task { @MainActor [weak manager] in
          await manager?.refreshAllAccess()
        }
      },
      workspaceMutationSettlement: { [weak manager, weak syncManager] spaceID in
        guard let manager, let syncManager else { return .synchronized(.unavailable) }
        return await syncManager.settleSharedWrite {
          await manager.refreshAllAccess()
          return manager.access(for: spaceID)
        }
      },
    )
  }
}

extension SpacePersistenceClient {
  @MainActor
  init(persistence: PersistenceManager?) {
    self.init(
      deletePersonalSpace: { id in
        try MainActor.assumeIsolated {
          guard let persistence else { return [.makeDefault()] }
          return try persistence.deletePersonalSpace(id)
        }
      },
      reloadSpaces: {
        try MainActor.assumeIsolated {
          guard let persistence else { return [.makeDefault()] }
          return try persistence.reloadSpaces()
        }
      },
      reloadSpaceThemes: {
        try MainActor.assumeIsolated {
          guard let persistence else { return [:] }
          return try persistence.reloadSpaceThemes()
        }
      },
      reorderSpacePreferences: { orderedIDs in
        try MainActor.assumeIsolated {
          guard let persistence else { return [.makeDefault()] }
          return try persistence.reorderSpacePreferences(orderedIDs)
        }
      },
      saveActiveSpaceId: { id in
        try MainActor.assumeIsolated {
          try persistence?.persistActiveSpaceId(id)
        }
      },
      saveSpaceMetadata: { space in
        try MainActor.assumeIsolated {
          guard let persistence else { return space }
          return try persistence.saveSpaceMetadata(space)
        }
      },
      saveSpaceTheme: { data, id in
        try MainActor.assumeIsolated {
          guard let persistence else { return data }
          return try persistence.saveSpaceThemeCommand(data, forSpace: id)
        }
      },
      createPersonalSpace: { space, data in
        try MainActor.assumeIsolated {
          guard let persistence else { return space }
          return try persistence.createPersonalSpace(space, themeData: data)
        }
      },
    )
  }
}
