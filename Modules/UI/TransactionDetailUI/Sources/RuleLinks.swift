import DesignTokens
import ProxyEngine
import SwiftUI

public nonisolated struct RuleLinks: Sendable {
  public enum Place: Equatable, Sendable {
    case activeSpace
    case otherSpace
    case deleted
  }

  public nonisolated struct Switch: Sendable {
    public let isOn: Binding<Bool>
    public let blockedReason: String?

    public init(isOn: Binding<Bool>, blockedReason: String? = nil) {
      self.isOn = isOn
      self.blockedReason = blockedReason
    }

    @MainActor
    func press() {
      guard blockedReason == nil else { return }
      isOn.wrappedValue.toggle()
    }
  }

  public let places: @MainActor @Sendable (Set<UUID>) -> [UUID: Place]
  public let open: @MainActor @Sendable (UUID) -> Void
  public let ruleSwitch: @MainActor @Sendable (UUID) -> Switch?

  public init(
    places: @escaping @MainActor @Sendable (Set<UUID>) -> [UUID: Place],
    open: @escaping @MainActor @Sendable (UUID) -> Void,
    ruleSwitch: @escaping @MainActor @Sendable (UUID) -> Switch? = { _ in nil },
  ) {
    self.places = places
    self.open = open
    self.ruleSwitch = ruleSwitch
  }
}

extension EnvironmentValues {
  @Entry public var ruleLinks: RuleLinks?
}

public nonisolated struct RuleLink: Identifiable, Equatable, Sendable {
  public enum ID: Hashable, Sendable {
    case acted(Int)
    case current(UUID)
  }

  public let id: ID
  public let ruleID: UUID
  public let kind: AppliedRule.Kind
  public let name: String
  public let place: RuleLinks.Place?

  public init(id: ID, ruleID: UUID, kind: AppliedRule.Kind, name: String, place: RuleLinks.Place?) {
    self.id = id
    self.ruleID = ruleID
    self.kind = kind
    self.name = name
    self.place = place
  }

  public var opens: Bool {
    place == .activeSpace
  }

  public var note: String? {
    switch place {
    case .deleted: String(localized: "Deleted")
    case .otherSpace: String(localized: "Not in this Space")
    case .activeSpace, nil: nil
    }
  }
}

@MainActor
extension RuleLink {
  public var title: String {
    name.isEmpty ? kind.label : name
  }

  public func spokenLabel(_ details: [String]) -> String {
    let named = name.isEmpty ? [kind.label] : [name, kind.label]
    return (named + details + [note].compactMap(\.self)).joined(separator: ", ")
  }

  public static func acted(_ rules: [AppliedRule], links: RuleLinks?) -> [Self] {
    let places = links?.places(Set(rules.map(\.ruleID))) ?? [:]
    return rules.enumerated().map { turn, rule in
      Self(id: .acted(turn), ruleID: rule.ruleID, kind: rule.kind, name: rule.ruleName, place: places[rule.ruleID])
    }
  }
}

extension AppliedRule.Phase {
  public nonisolated var label: String {
    self == .request ? String(localized: "Request") : String(localized: "Response")
  }
}
