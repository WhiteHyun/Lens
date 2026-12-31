import Dependencies
import Foundation
import LensFoundation
import SQLiteData

public nonisolated enum SpacePersistenceError: Equatable, CatalogError, Sendable, Codable {
  case defaultSpaceCannotBeDeleted
  case invalidSpaceOrder
  case sharedSpaceRequiresSharingWorkflow
  case spaceUnavailable
  case workspaceReadOnly

  public func description(in locale: Locale) -> String {
    switch self {
    case .defaultSpaceCannotBeDeleted:
      catalogText("The Default Space cannot be deleted.", in: locale)
    case .invalidSpaceOrder:
      catalogText("The Space order no longer matches the stored Spaces.", in: locale)
    case .sharedSpaceRequiresSharingWorkflow:
      catalogText("Use the sharing workflow to stop sharing or leave this Space.", in: locale)
    case .spaceUnavailable:
      catalogText("The Space is no longer available.", in: locale)
    case .workspaceReadOnly:
      catalogText("This shared Space is read-only.", in: locale)
    }
  }

  public static func isReadOnlyRefusal(_ error: any Error) -> Bool {
    switch error {
    case let error as SpacePersistenceError: error == .workspaceReadOnly
    case let error as DatabaseError: error.message == SyncEngine.writePermissionError
    default: false
    }
  }
}

public nonisolated struct SpacePersistenceClient: Sendable {
  public var deletePersonalSpace: @Sendable (UUID) throws -> [Space]
  public var reloadSpaces: @Sendable () throws -> [Space]
  public var reloadSpaceThemes: @Sendable () throws -> [UUID: Data]
  public var reorderSpacePreferences: @Sendable ([UUID]) throws -> [Space]
  public var saveActiveSpaceId: @Sendable (UUID) throws -> Void
  public var saveSpaceMetadata: @Sendable (Space) throws -> Space
  public var saveSpaceTheme: @Sendable (Data?, UUID) throws -> Data?
  public var createPersonalSpace: @Sendable (Space, Data) throws -> Space

  public init(
    deletePersonalSpace: @escaping @Sendable (UUID) throws -> [Space],
    reloadSpaces: @escaping @Sendable () throws -> [Space],
    reloadSpaceThemes: @escaping @Sendable () throws -> [UUID: Data],
    reorderSpacePreferences: @escaping @Sendable ([UUID]) throws -> [Space],
    saveActiveSpaceId: @escaping @Sendable (UUID) throws -> Void,
    saveSpaceMetadata: @escaping @Sendable (Space) throws -> Space,
    saveSpaceTheme: @escaping @Sendable (Data?, UUID) throws -> Data?,
    createPersonalSpace: @escaping @Sendable (Space, Data) throws -> Space = { space, _ in space },
  ) {
    self.deletePersonalSpace = deletePersonalSpace
    self.reloadSpaces = reloadSpaces
    self.reloadSpaceThemes = reloadSpaceThemes
    self.reorderSpacePreferences = reorderSpacePreferences
    self.saveActiveSpaceId = saveActiveSpaceId
    self.saveSpaceMetadata = saveSpaceMetadata
    self.saveSpaceTheme = saveSpaceTheme
    self.createPersonalSpace = createPersonalSpace
  }

  public static var noop: Self {
    Self(
      deletePersonalSpace: { _ in [.makeDefault()] },
      reloadSpaces: { [.makeDefault()] },
      reloadSpaceThemes: { [:] },
      reorderSpacePreferences: { _ in [.makeDefault()] },
      saveActiveSpaceId: { _ in },
      saveSpaceMetadata: { $0 },
      saveSpaceTheme: { data, _ in data },
    )
  }
}

extension SpacePersistenceClient: TestDependencyKey {
  public static var previewValue: SpacePersistenceClient {
    .noop
  }

  public static var testValue: SpacePersistenceClient {
    .noop
  }
}

extension DependencyValues {
  public nonisolated var spacePersistence: SpacePersistenceClient {
    get { self[SpacePersistenceClient.self] }
    set { self[SpacePersistenceClient.self] = newValue }
  }
}
