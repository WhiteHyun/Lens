import Foundation

public struct RewriteRule: Identifiable, Codable, Sendable, Equatable {
  public let id: UUID
  public var isEnabled: Bool
  public var name: String
  public var matchPattern: String?
  public var matchMethod: String?
  public var matchMode: MatchMode
  public var actions: [RewriteAction]

  public init(
    id: UUID = UUID(),
    isEnabled: Bool = true,
    name: String = "",
    matchPattern: String? = nil,
    matchMethod: String? = nil,
    matchMode: MatchMode = .glob,
    actions: [RewriteAction] = [],
  ) {
    self.id = id
    self.isEnabled = isEnabled
    self.name = name
    self.matchPattern = matchPattern
    self.matchMethod = matchMethod
    self.matchMode = matchMode
    self.actions = actions
  }
}
