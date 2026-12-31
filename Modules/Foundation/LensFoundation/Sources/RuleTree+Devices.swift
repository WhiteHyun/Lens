import Foundation
import ProxyEngine

nonisolated extension RuleTree {
  public func devices(of item: Item) -> [RuleDevice]? {
    if let folder = folderChoosingDevices(above: item) {
      return folder.devices
    }
    return ownDevices(of: item)
  }

  public func ownDevices(of item: Item) -> [RuleDevice]? {
    switch item {
    case let .folder(id): folder(id)?.devices
    case let .rule(id): rule(id)?.devices
    }
  }

  public func folderChoosingDevices(above item: Item) -> Folder? {
    var chosen: Folder?
    var current = parent(of: item)
    while let id = current {
      if let folder = folder(id), folder.devices != nil {
        chosen = folder
      }
      current = parent(of: .folder(id))
    }
    return chosen
  }

  public var chosenDevices: Set<TrafficClientID> {
    let folders = folderIDs.map(Item.folder)
    let rules = [Kind.breakpoint, .mapLocal, .rewrite].flatMap(appliedRules).map { Item.rule($0.id) }
    return Set((folders + rules).flatMap { ownDevices(of: $0) ?? [] }.map(\.id))
  }

  public var ruleDevices: [UUID: [RuleDevice]] {
    var devices = [UUID: [RuleDevice]]()
    for kind in [Kind.breakpoint, .mapLocal, .rewrite] {
      for rule in appliedRules(kind) {
        devices[rule.id] = self.devices(of: .rule(rule.id))
      }
    }
    return devices
  }
}
