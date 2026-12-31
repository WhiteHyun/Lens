import Foundation

public nonisolated struct Space: Identifiable, Hashable, Codable, Sendable {
  public let id: UUID
  public var name: String
  public var colorHex: String
  public var sortOrder: Int
  public let createdAt: Date
  public var isShared: Bool

  public init(
    id: UUID = UUID(),
    name: String,
    colorHex: String = Space.defaultColorHex,
    sortOrder: Int = 0,
    createdAt: Date = Date(),
    isShared: Bool = false,
  ) {
    self.id = id
    self.name = name
    self.colorHex = colorHex
    self.sortOrder = sortOrder
    self.createdAt = createdAt
    self.isShared = isShared
  }
}

nonisolated extension Space {
  // swiftformat:disable:next propertyTypes — mangles `UUID(uuidString:)!` into a broken `(uuidString:)!`.
  public static let defaultID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

  public static let defaultColorHex = "#3D5BF2"

  public static func makeDefault() -> Space {
    Space(id: defaultID, name: "Default", colorHex: defaultColorHex, sortOrder: 0)
  }

  public var isDefault: Bool {
    id == Space.defaultID
  }
}
