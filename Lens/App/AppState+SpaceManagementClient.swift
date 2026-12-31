import Foundation
import LensFoundation
import LensSync
import SpaceAccessClient
import SpaceManagementClient

extension SpaceManagementClient {
  static func live(_ owner: WeakAppState) -> Self {
    SpaceManagementClient(
      sharing: {
        await observedValues { owner.appState?.spaceSharingSnapshot ?? SpaceSharingSnapshot(isWorking: true) }
      },
      summaries: { owner.appState?.spaceSummaries ?? SpaceSummaries() },
      contents: { owner.appState?.contents(ofSpace: $0) },
      switchSpace: { owner.appState?.requestSpaceSwitch(to: $0) },
      updateSpace: { owner.appState?.updateSpace($0) },
      deleteSpace: { owner.appState?.deleteSpace($0) },
      shareSpace: { owner.appState?.spaceSharingManager?.shareButtonTapped(spaceID: $0) },
      manageSharing: { owner.appState?.spaceSharingManager?.manageSharingButtonTapped(spaceID: $0) },
      showSharedSpaceDetails: { await owner.appState?.spaceSharingManager?.sharedSpaceDetailsButtonTapped(spaceID: $0) },
    )
  }
}

extension AppState {
  fileprivate var spaceSharingSnapshot: SpaceSharingSnapshot {
    guard let manager = spaceSharingManager else { return SpaceSharingSnapshot(isWorking: true) }
    return SpaceSharingSnapshot(
      statuses: Dictionary(uniqueKeysWithValues: spaces.map { ($0.id, manager.status(for: $0.id)) }),
      isWorking: manager.isWorking,
    )
  }

  fileprivate var spaceSummaries: SpaceSummaries {
    SpaceSummaries(
      ruleCounts: ruleCountsBySpace(),
      sessionCounts: captureRunLibrary.runCountsBySpace(),
      ruleDigests: spaces.reduce(into: [:]) { result, space in
        result[space.id] = ruleDigests(forSpace: space.id)
      },
    )
  }
}
