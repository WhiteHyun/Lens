import Foundation

public struct RuleEditorNavigation<Rule: Identifiable & Equatable & Sendable>: Equatable, Sendable
  where Rule.ID == UUID {
  public struct Context: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let spaceId: UUID
    public var rule: Rule?
  }

  public var context: Context?
  public var hasChanges = false
  public var isSaving = false

  public init() {
  }

  public var openRuleID: UUID? {
    context.map { $0.rule?.id ?? $0.id }
  }
}
