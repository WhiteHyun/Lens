import ComposableArchitecture
import Foundation
import LensDatabase
import WorkspaceStoreClient

public struct SessionChange: Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    case archived(Date?)
    case deleted
  }

  public let kind: Kind
  public let run: CaptureRunSummary
  public let spaceID: UUID

  public init(_ kind: Kind, of run: CaptureRunSummary, on spaceID: UUID) {
    self.kind = kind
    self.run = run
    self.spaceID = spaceID
  }

  public var write: WorkspaceWrite {
    switch kind {
    case let .archived(date): .setCaptureRunArchived(id: run.id, archivedAt: date)
    case .deleted: .removeCaptureRun(id: run.id)
    }
  }

  public var undo: WorkspaceWrite {
    switch kind {
    case .archived: .setCaptureRunArchived(id: run.id, archivedAt: run.archivedAt)
    case .deleted: .restoreCaptureRun(id: run.id)
    }
  }
}

public struct SessionUndoClient: Sendable {
  public var offer: @MainActor @Sendable (_ change: SessionChange, _ workspaceStore: WorkspaceStoreClient) -> Void

  public init(offer: @escaping @MainActor @Sendable (SessionChange, WorkspaceStoreClient) -> Void) {
    self.offer = offer
  }
}

extension SessionUndoClient: TestDependencyKey {
  public static let testValue: Self = .init { _, _ in }
}

extension DependencyValues {
  public var sessionUndo: SessionUndoClient {
    get { self[SessionUndoClient.self] }
    set { self[SessionUndoClient.self] = newValue }
  }
}
