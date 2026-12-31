import CloudKit
import Foundation

@MainActor
public struct CloudSharingResult {
  public var didStopSharing: Bool
  public var hasNonOwnerParticipant: Bool
  public var error: (any Error)?

  public init(didStopSharing: Bool, hasNonOwnerParticipant: Bool, error: (any Error)? = nil) {
    self.didStopSharing = didStopSharing
    self.hasNonOwnerParticipant = hasNonOwnerParticipant
    self.error = error
  }
}

@MainActor
public struct CloudSharingPresentationClient {
  public var presentFirstShare: (
    _ prepare: @escaping @MainActor () async throws -> CKShare
  ) async throws -> CloudSharingResult
  public var presentExistingShare: (_ share: CKShare) async throws -> CloudSharingResult

  public init(
    presentFirstShare: @escaping (
      _ prepare: @escaping @MainActor () async throws -> CKShare
    ) async throws -> CloudSharingResult,
    presentExistingShare: @escaping (_ share: CKShare) async throws -> CloudSharingResult,
  ) {
    self.presentFirstShare = presentFirstShare
    self.presentExistingShare = presentExistingShare
  }
}
