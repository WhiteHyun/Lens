import Dependencies
import Foundation
import LensFoundation
import Sharing

public nonisolated enum WorkspaceMutationSettlement: Equatable, Sendable {
  case synchronized(SpaceAccess)
  case pending(String, english: String? = nil)

  public var pendingMessage: String? {
    pendingMessage(in: .current)
  }

  public func pendingMessage(in locale: Locale) -> String? {
    guard case let .pending(reason, english) = self else { return nil }
    let detail = locale.language.languageCode == .english ? (english ?? reason) : reason
    return catalogText("The change was saved on this Mac but has not synchronized yet. \(detail)", in: locale)
  }
}

// swiftlint:disable:next no_unchecked_sendable -- The closures are installed and invoked by main-actor app models; unchecked sendability only bridges DependencyValues storage.
public nonisolated struct SpaceAccessClient: @unchecked Sendable {
  public var access: @MainActor (UUID) -> SpaceAccess
  public var workspaceMutationsAllowed: @MainActor () -> Bool
  public var personalSpaceCreated: @MainActor (UUID) -> Void
  public var requestRefresh: @MainActor (UUID) -> Void
  public var workspaceMutationCommitted: @MainActor (UUID) async -> WorkspaceMutationSettlement

  public static var personal: Self {
    Self(
      access: { _ in .personal },
      workspaceMutationsAllowed: { true },
      personalSpaceCreated: { _ in },
      requestRefresh: { _ in },
      workspaceMutationSettlement: { _ in .synchronized(.personal) },
    )
  }

  public init(
    access: @escaping @MainActor (UUID) -> SpaceAccess,
    workspaceMutationsAllowed: @escaping @MainActor () -> Bool = { true },
    personalSpaceCreated: @escaping @MainActor (UUID) -> Void = { _ in },
    requestRefresh: @escaping @MainActor (UUID) -> Void,
    workspaceMutationCommitted: @escaping @MainActor (UUID) async -> SpaceAccess = { _ in .personal },
  ) {
    self.access = access
    self.workspaceMutationsAllowed = workspaceMutationsAllowed
    self.personalSpaceCreated = personalSpaceCreated
    self.requestRefresh = requestRefresh
    self.workspaceMutationCommitted = { await .synchronized(workspaceMutationCommitted($0)) }
  }

  public init(
    access: @escaping @MainActor (UUID) -> SpaceAccess,
    workspaceMutationsAllowed: @escaping @MainActor () -> Bool = { true },
    personalSpaceCreated: @escaping @MainActor (UUID) -> Void = { _ in },
    requestRefresh: @escaping @MainActor (UUID) -> Void,
    workspaceMutationSettlement: @escaping @MainActor (UUID) async -> WorkspaceMutationSettlement,
  ) {
    self.access = access
    self.workspaceMutationsAllowed = workspaceMutationsAllowed
    self.personalSpaceCreated = personalSpaceCreated
    self.requestRefresh = requestRefresh
    workspaceMutationCommitted = workspaceMutationSettlement
  }
}

nonisolated extension SpaceAccessClient: TestDependencyKey {
  public static var previewValue: SpaceAccessClient {
    .personal
  }

  public static var testValue: SpaceAccessClient {
    .personal
  }
}

extension DependencyValues {
  public var spaceAccess: SpaceAccessClient {
    get { self[SpaceAccessClient.self] }
    set { self[SpaceAccessClient.self] = newValue }
  }
}

extension SharedKey where Self == InMemoryKey<UUID>.Default {
  public static var activeSpaceID: Self {
    Self[.inMemory("activeSpaceID"), default: Space.defaultID]
  }
}

public nonisolated enum WorkspaceMutationError: CatalogError, Equatable, Sendable {
  case readOnly
  case unavailable

  public init(access: SpaceAccess) {
    self = access == .viewer ? .readOnly : .unavailable
  }

  public func description(in locale: Locale) -> String {
    switch self {
    case .readOnly:
      catalogText("This shared Space is read-only. Refresh access before making shared changes.", in: locale)
    case .unavailable:
      catalogText("This shared Space is unavailable. Reconnect it before making shared changes.", in: locale)
    }
  }
}

public enum WorkspaceMutationCommit: Equatable, Sendable {
  case committed
  case rejected(WorkspaceMutationError)
  case pending(String)

  public var message: String? {
    switch self {
    case .committed: nil
    case let .rejected(error): error.localizedDescription
    case let .pending(message): message
    }
  }
}

extension SpaceAccessClient {
  @MainActor
  public func mutationError(in spaceId: UUID) -> WorkspaceMutationError? {
    let current = access(spaceId)
    guard !current.canPersistWorkspaceChanges else { return nil }
    requestRefresh(spaceId)
    return WorkspaceMutationError(access: current)
  }

  @MainActor
  public func useError(in spaceId: UUID) -> WorkspaceMutationError? {
    guard access(spaceId) == .unavailable else { return nil }
    requestRefresh(spaceId)
    return .unavailable
  }

  @MainActor
  public func commit(in spaceId: UUID) async -> WorkspaceMutationCommit {
    guard access(spaceId).isShared else { return .committed }
    let settlement = await workspaceMutationCommitted(spaceId)
    switch settlement {
    case let .synchronized(current):
      guard !current.canPersistWorkspaceChanges else { return .committed }
      requestRefresh(spaceId)
      return .rejected(WorkspaceMutationError(access: current))

    case .pending:
      return .pending(settlement.pendingMessage ?? "")
    }
  }

  @MainActor
  public func failureMessage(for error: any Error, in spaceId: UUID) -> String {
    if SpacePersistenceError.isReadOnlyRefusal(error) {
      requestRefresh(spaceId)
      return WorkspaceMutationError.readOnly.localizedDescription
    }
    return error.localizedDescription
  }
}
