import Foundation

public enum OnboardingStep: Int, CaseIterable, Comparable, Sendable {
  case intro
  case certificate
  case systemProxy
  case devicesSelect
  case devicesGuide
  case theme
  case welcome

  public static func < (lhs: OnboardingStep, rhs: OnboardingStep) -> Bool {
    lhs.rawValue < rhs.rawValue
  }

  public var next: OnboardingStep {
    OnboardingStep(rawValue: rawValue + 1) ?? .welcome
  }

  public var previous: OnboardingStep {
    OnboardingStep(rawValue: rawValue - 1) ?? .intro
  }

  public var isLast: Bool {
    self == .welcome
  }

  public var isFullBleed: Bool {
    self == .intro
  }

  public var isSkippable: Bool {
    switch self {
    case .systemProxy, .devicesSelect, .devicesGuide, .theme:
      true
    default:
      false
    }
  }
}
