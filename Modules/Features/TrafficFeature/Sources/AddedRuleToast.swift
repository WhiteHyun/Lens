import ComposableArchitecture
import Foundation
import RuleEditorFeature
import RulesClient
import TransactionDetailUI

struct AddedRuleToast: Equatable {
  enum Action: Equatable {
    case show
    case turnOn
  }

  let message: String
  let action: Action
  let ruleID: UUID

  init(_ rule: AddedRule, ahead: String? = nil) {
    ruleID = rule.id
    switch rule {
    case .breakpoint(_, isArmed: true):
      message = String(localized: "Breakpoint added")
      action = .show

    case .breakpoint(_, isArmed: false):
      message = String(localized: "Breakpoint added. Breakpoints are off")
      action = .turnOn

    case let .mapLocal(_, switchedOff):
      message = Self.mapLocalAdded(switchedOff: Array(switchedOff.values), ahead: ahead)
      action = .show

    case .rewrite:
      message = String(localized: "Rewrite rule added")
      action = .show

    case let .savedMapLocal(_, switchedOff):
      message = Self.mapLocalSaved(switchedOff: Array(switchedOff.values), ahead: ahead)
      action = .show
    }
  }

  private static func mapLocalAdded(switchedOff: [String], ahead: String?) -> String {
    if let ahead {
      return String(localized: "Map Local rule added. “\(shortened(ahead))” answers first")
    }
    if switchedOff.count > 1 {
      return String(localized: "Map Local rule added. \(String(switchedOff.count)) others are off now")
    }
    if let name = switchedOff.first {
      return String(localized: "Map Local rule added. “\(shortened(name))” is off now")
    }
    return String(localized: "Map Local rule added")
  }

  private static func mapLocalSaved(switchedOff: [String], ahead: String?) -> String {
    if let ahead {
      return String(localized: "Map Local rule saved. “\(shortened(ahead))” answers first")
    }
    if switchedOff.count > 1 {
      return String(localized: "Map Local rule saved. \(String(switchedOff.count)) others are off now")
    }
    if let name = switchedOff.first {
      return String(localized: "Map Local rule saved. “\(shortened(name))” is off now")
    }
    return String(localized: "Map Local rule saved")
  }

  private static func shortened(_ name: String) -> String {
    AlertState<RuleExitAnswer>.shortened(name)
  }

  var actionTitle: String {
    switch action {
    case .show: String(localized: "Show")
    case .turnOn: String(localized: "Turn On")
    }
  }

  @MainActor
  func actionTapped(rules: RulesClient?, ruleLinks: RuleLinks?) {
    switch action {
    case .show: ruleLinks?.open(ruleID)
    case .turnOn: rules?.setBreakpointsArmed(true)
    }
  }
}
