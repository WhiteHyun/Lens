import Foundation
import LensCoreKit
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import SpaceAccessClient
import SpacesFeature

extension MCPRuleControl {
  func setRuleDevices(_ devices: [RuleDevice]?, for item: RuleTreeRef, client: ClientIdentity?)
    async throws(ControlFailure) {
    try await perform("Choose the devices of \(item.label)", client: client) { appState throws(ControlFailure) in
      let treeItem = item.treeItem
      if devices == nil || appState.ruleTree.ownDevices(of: treeItem) == nil {
        try Self.requireEditableTree(appState)
      }
      guard appState.ruleTree.contains(treeItem) else {
        throw ControlFailure("The active Space has no \(item.label). Call list_rules for current ids.")
      }
      guard await appState.setRuleDevices(devices, for: treeItem) else { throw Self.treeFailure(appState) }
    }
  }

  func createFolder(
    name: String,
    parentID: UUID?,
    devices: [RuleDevice]?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RuleFolderInfo {
    try await perform("Create folder “\(name)”", client: client) { appState throws(ControlFailure) in
      try Self.requireEditableTree(appState)
      let id = UUID()
      guard await appState.createRuleFolder(id: id, name: name, parentFolderID: parentID) else {
        throw Self.treeFailure(appState)
      }
      if let devices {
        guard await appState.setRuleDevices(devices, for: .folder(id)) else { throw Self.treeFailure(appState) }
      }
      return try Self.folderInfo(id, in: appState.ruleTree)
    }
  }

  func updateFolder(
    id: UUID,
    name: String?,
    enabled: Bool?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RuleFolderInfo {
    let label = appState?.ruleTree.folder(id).map { "“\($0.name)”" } ?? id.uuidString
    return try await perform("Update folder \(label)", client: client) { appState throws(ControlFailure) in
      try Self.requireEditableTree(appState)
      _ = try Self.folderInfo(id, in: appState.ruleTree)
      if let name, name != appState.ruleTree.folder(id)?.name {
        guard await appState.renameRuleFolder(id: id, name: name) else { throw Self.treeFailure(appState) }
      }
      if let enabled, enabled != appState.ruleTree.folder(id)?.isEnabled {
        guard await appState.setRuleFolderEnabled(id: id, isEnabled: enabled) else { throw Self.treeFailure(appState) }
      }
      return try Self.folderInfo(id, in: appState.ruleTree)
    }
  }

  func moveItem(_ item: RuleTreeRef, toFolder folderID: UUID?, index: Int?, client: ClientIdentity?)
    async throws(ControlFailure) {
    try await perform("Move \(item.label)", client: client) { appState throws(ControlFailure) in
      try Self.requireEditableTree(appState)
      let tree = appState.ruleTree
      let treeItem = item.treeItem
      let siblings = tree.items(in: folderID).filter { $0 != treeItem }.count
      guard await appState.moveRuleTreeItem(treeItem, toFolder: folderID, at: min(index ?? siblings, siblings)) else {
        throw Self.treeFailure(appState)
      }
    }
  }

  func deleteFolder(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedFolder {
    let label = appState?.ruleTree.folder(id).map { "“\($0.name)”" } ?? id.uuidString
    return try await perform("Delete folder \(label)", client: client) { appState throws(ControlFailure) in
      try Self.requireEditableTree(appState)
      let folder = try Self.folderInfo(id, in: appState.ruleTree)
      let ruleCount = appState.ruleTree.ruleIDs(inFolder: id).count
      guard await appState.deleteRuleFolder(id: id) else { throw Self.treeFailure(appState) }
      return DeletedFolder(folder: folder, ruleCount: ruleCount)
    }
  }

  private static func folderInfo(_ id: UUID, in tree: RuleTree) throws(ControlFailure) -> RuleFolderInfo {
    try tree.folderInfo(id)
  }

  private static func requireEditableTree(_ appState: AppState) throws(ControlFailure) {
    guard appState.spaceAccess(for: appState.activeSpaceId).canPersistWorkspaceChanges else {
      throw ControlFailure(
        "The Space “\(appState.activeSpace?.name ?? "Space")” is read-only for you, so Lens can't change its folders."
      )
    }
  }

  private static func treeFailure(_ appState: AppState) -> ControlFailure {
    ControlFailure(appState.workspaceMutationNotice?.englishMessage ?? "Lens couldn't change the Rules folders.")
  }
}

extension RuleTreeRef {
  fileprivate var treeItem: RuleTree.Item {
    switch self {
    case let .rule(id): .rule(id)
    case let .folder(id): .folder(id)
    }
  }

  fileprivate var label: String {
    switch self {
    case let .rule(id): "rule \(id.uuidString)"
    case let .folder(id): "folder \(id.uuidString)"
    }
  }
}

extension MCPRuleControl {
  func exportRules(folderID: UUID?) async throws(ControlFailure) -> LensRulesFile {
    guard let appState else { throw ControlFailure("Lens is not ready. Try again in a moment.") }
    guard let file = appState.rulesFile(folderID: folderID) else {
      throw ControlFailure("No folder in the active Space has id \(folderID?.uuidString ?? ""). Call list_rules for current ids.")
    }
    return file
  }

  func importRules(_ file: LensRulesFile, name: String, client: ClientIdentity?) async throws(ControlFailure)
    -> ImportedRules {
    try await perform("Import \(file.ruleCount) rules from “\(name)”", client: client) { appState throws(ControlFailure) in
      try Self.requireEditableTree(appState)
      guard
        let agentFolder = await appState.ensureAgentFolder(),
        let folderID = await appState.importRulesFile(file, named: name, inFolder: agentFolder)
      else { throw Self.treeFailure(appState) }
      let localFiles = file.rules.compactMap { rule -> String? in
        guard case let .mapLocal(rule) = rule, rule.responseSource == .localFile else { return nil }
        return rule.name
      }
      return try ImportedRules(
        folder: Self.folderInfo(folderID, in: appState.ruleTree),
        ruleCount: file.ruleCount,
        localFileRules: localFiles,
      )
    }
  }
}
