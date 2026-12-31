import AppKit
import CloudKit
import LensSync
import SQLiteData

extension CloudSharingPresentationClient {
  static func live(presenter: CloudSharingPresenter) -> Self {
    Self(
      presentFirstShare: { prepare in
        try await presenter.presentFirstShare(prepare: prepare)
      },
      presentExistingShare: { share in
        try await presenter.presentExistingShare(share)
      },
    )
  }
}

extension SpaceSharingManager {
  convenience init(
    database: any DatabaseWriter,
    syncManager: PersonalSyncManager,
    presenter: CloudSharingPresenter = CloudSharingPresenter(),
  ) {
    self.init(
      client: .live(database: database, syncManager: syncManager),
      presentation: .live(presenter: presenter),
    )
  }
}

@MainActor
final class CloudSharingPresenter: NSObject, @preconcurrency NSCloudSharingServiceDelegate {
  static let allowedOptions: NSSharingService.CloudKitOptions = [
    .allowPrivate,
    .allowReadOnly,
    .allowReadWrite,
  ]

  private var service: NSSharingService?
  private var provider: NSItemProvider?
  private var preparationTask: Task<Void, Never>?
  private var continuation: CheckedContinuation<CloudSharingResult, any Error>?
  private var latestShare: CKShare?
  private var didStopSharing = false

  func presentFirstShare(
    prepare: @escaping @MainActor () async throws -> CKShare
  ) async throws -> CloudSharingResult {
    try await beginPresentation { provider in
      provider.registerCloudKitShare(preparationHandler: { [weak self] completion in
        guard let self else {
          completion(nil, nil, CloudSharingPresenterError.cancelled as NSError)
          return
        }
        preparationTask = Task { @MainActor [weak self] in
          guard let self else {
            completion(nil, nil, CloudSharingPresenterError.cancelled as NSError)
            return
          }
          do {
            let share = try await prepare()
            latestShare = share
            completion(
              share,
              CKContainer(identifier: PersonalSyncEngine.containerIdentifier),
              nil,
            )
          } catch {
            completion(nil, nil, error as NSError)
          }
        }
      })
    }
  }

  func presentExistingShare(_ share: CKShare) async throws -> CloudSharingResult {
    try await beginPresentation { provider in
      latestShare = share
      provider.registerCloudKitShare(
        share,
        container: CKContainer(identifier: PersonalSyncEngine.containerIdentifier),
      )
    }
  }

  func options(
    for _: NSSharingService,
    share _: NSItemProvider,
  ) -> NSSharingService.CloudKitOptions {
    Self.allowedOptions
  }

  func sharingService(_: NSSharingService, didSave share: CKShare) {
    latestShare = share
  }

  func sharingService(_: NSSharingService, didStopSharing share: CKShare) {
    latestShare = share
    didStopSharing = true
  }

  func sharingService(
    _: NSSharingService,
    didCompleteForItems _: [Any],
    error: (any Error)?,
  ) {
    finishPresentation(error: error)
  }

  private func beginPresentation(
    register: (NSItemProvider) -> Void
  ) async throws -> CloudSharingResult {
    guard service == nil else {
      throw CloudSharingPresenterError.presentationInProgress
    }
    guard let sharingService = NSSharingService(named: .cloudSharing) else {
      throw CloudSharingPresenterError.serviceUnavailable
    }

    let itemProvider = NSItemProvider()
    latestShare = nil
    didStopSharing = false
    register(itemProvider)
    sharingService.delegate = self
    service = sharingService
    provider = itemProvider

    return try await withCheckedThrowingContinuation { continuation in
      self.continuation = continuation
      sharingService.perform(withItems: [itemProvider])
    }
  }

  private func finishPresentation(error: (any Error)?) {
    let result = CloudSharingResult(
      didStopSharing: didStopSharing,
      hasNonOwnerParticipant: latestShare?.participants.contains {
        $0.role != .owner && $0.acceptanceStatus != .removed
      } ?? false,
      error: error,
    )
    let continuation = continuation
    self.continuation = nil
    preparationTask?.cancel()
    preparationTask = nil
    service?.delegate = nil
    service = nil
    provider = nil
    latestShare = nil
    didStopSharing = false
    continuation?.resume(returning: result)
  }
}

private enum CloudSharingPresenterError: LocalizedError {
  case cancelled
  case presentationInProgress
  case serviceUnavailable

  var errorDescription: String? {
    switch self {
    case .cancelled:
      String(localized: "Cloud sharing preparation was cancelled.")
    case .presentationInProgress:
      String(localized: "Another Cloud sharing window is already open.")
    case .serviceUnavailable:
      String(localized: "Cloud sharing is unavailable on this Mac.")
    }
  }
}
