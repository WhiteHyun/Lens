import Foundation
import LensDatabase
import LensPersistence
import ProxyEngine
import RulesClient
import SpaceAccessClient
import SQLiteData
import SwiftUI
import ToastUI
import TransactionDetailUI

extension AppState {
  var ruleLinks: RuleLinks {
    RuleLinks(
      places: { [weak self] in self?.rulePlaces($0) ?? [:] },
      open: { [weak self] in self?.openLinkedRule($0) },
      ruleSwitch: { [weak self] in self?.ruleSwitch($0) },
    )
  }

  func rulePlaces(_ ids: Set<UUID>) -> [UUID: RuleLinks.Place] {
    let rules = activeRules
    let here = ids.intersection(rules.breakpoints.map(\.id) + rules.mapLocal.map(\.id) + rules.rewrite.map(\.id))
    let elsewhere = rulesOfOtherSpaces(among: ids.subtracting(here))
    return Dictionary(uniqueKeysWithValues: ids.map { id in
      (id, here.contains(id) ? .activeSpace : elsewhere.contains(id) ? .otherSpace : .deleted)
    })
  }

  func ruleSwitch(_ id: UUID) -> RuleLinks.Switch? {
    let rules = rulesSnapshot
    guard rules.isRuleOn(id) != nil else { return nil }
    let access = spaceAccess(for: activeSpaceId)
    var blockedReason: String?
    if !rules.canSwitch(with: access) {
      blockedReason = WorkspaceMutationError(access: access).localizedDescription
    } else if rules.mapLocal.contains(where: { $0.id == id && $0.needsLocalFile }) {
      blockedReason = String(localized: "Choose a local file")
    }
    return RuleLinks.Switch(isOn: Bindable(self)[isRuleOn: id], blockedReason: blockedReason)
  }

  subscript(isRuleOn id: UUID) -> Bool {
    get { rulesSnapshot.isRuleOn(id) ?? false }
    set {
      let spaceId = activeSpaceId
      Task { await setRuleEnabled(id, newValue, inSpace: spaceId) }
    }
  }

  private func rulesOfOtherSpaces(among ids: Set<UUID>) -> Set<UUID> {
    guard !ids.isEmpty else { return [] }
    guard listedTeams.union(openedTeams).isSubset(of: [activeSpaceId]) else { return ids }
    guard let database = persistence?.database else { return [] }
    do {
      return try database.read { try RuleReads.ruleIDs(among: ids, db: $0) }
    } catch {
      return ids
    }
  }

  private func openLinkedRule(_ id: UUID) {
    guard rulePlaces([id])[id] == .activeSpace else {
      ToastCenter.shared.show(String(localized: "The rule isn't in this Space"), kind: .info)
      return
    }
    showRule(id)
  }
}
