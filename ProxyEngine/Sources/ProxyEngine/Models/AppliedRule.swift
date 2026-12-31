import Foundation

public struct AppliedRule: Sendable, Codable, Equatable {
  public enum Kind: String, Sendable, Codable {
    case mapLocal
    case rewrite
    case breakpoint
  }

  public enum Phase: String, Sendable, Codable {
    case request
    case response
  }

  public let ruleID: UUID
  public let ruleName: String
  public let kind: Kind
  public let phase: Phase

  public init(ruleID: UUID, ruleName: String, kind: Kind, phase: Phase) {
    self.ruleID = ruleID
    self.ruleName = ruleName
    self.kind = kind
    self.phase = phase
  }
}
