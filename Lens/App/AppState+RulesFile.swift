import APISpecKit
import Foundation
import LensCoreKit
import LensFoundation
import LensMCPServer
import ModelCodeKit
import ProxyEngine
import SpacesFeature

extension AppState {
  func rulesFile(folderID: UUID? = nil) -> LensRulesFile? {
    let rules = activeRules
    return LensRulesFile(
      tree: ruleTree,
      breakpoints: rules.breakpoints,
      mapLocal: rules.mapLocal,
      rewrite: rules.rewrite,
      folderID: folderID,
    )
  }

  func importRulesFile(_ file: LensRulesFile, named name: String, inFolder parentID: UUID? = nil) async -> UUID? {
    let spaceID = activeSpaceId
    return await RuleImport(
      createFolder: { id, name, parent in await self.createRuleFolder(id: id, name: name, parentFolderID: parent) },
      setFolderEnabled: { id, isEnabled in await self.setRuleFolderEnabled(id: id, isEnabled: isEnabled) },
      rules: { RuleLists(self) },
      save: { lists, kinds in
        for kind in kinds {
          let saved =
            switch kind {
            case .breakpoint: await self.replaceBreakpointRules(lists.breakpoints, forSpace: spaceID)
            case .mapLocal: await self.replaceMapLocalRules(lists.mapLocal, forSpace: spaceID)
            case .rewrite: await self.replaceRewriteRules(lists.rewrite, forSpace: spaceID)
            }
          guard saved else { return false }
        }
        return true
      },
      itemCount: { self.ruleTree.items(in: $0).count },
      moveRule: { ruleID, folderID, index in await self.moveRuleTreeItem(.rule(ruleID), toFolder: folderID, at: index) },
      limitToDevices: { await self.setRuleDevices([], for: $0) },
      placeRules: { placements in
        guard self.activeSpaceId == spaceID else { return false }
        return await self.placeRules(placements)
      },
    )
    .run(file, named: name, inFolder: parentID)
  }

  func applySpecImport(
    _ changes: APISpecImportChanges,
    inSpace spaceID: UUID,
    progress: @escaping @Sendable (APISpecImportProgress) async -> Void = { _ in },
  ) async -> String? {
    let isSameSpace = { self.activeSpaceId == spaceID }
    guard isSameSpace() else { return String(localized: "The Space changed before the import was written.") }
    let succeeded = await APISpecImportRunner(
      folderExists: { self.ruleTree.folder($0) != nil },
      createFolder: { id, name, parent in
        guard isSameSpace() else { return false }
        return await self.createRuleFolder(id: id, name: name, parentFolderID: parent)
      },
      rules: { self.activeRules.mapLocal },
      save: { rules in
        guard isSameSpace() else { return false }
        return await self.replaceMapLocalRules(rules, forSpace: spaceID)
      },
      itemCount: { self.ruleTree.items(in: $0).count },
      moveRule: { ruleID, folderID, index in
        guard isSameSpace() else { return false }
        return await self.moveRuleTreeItem(.rule(ruleID), toFolder: folderID, at: index)
      },
      deleteFolder: { id in
        guard isSameSpace() else { return false }
        return await self.deleteRuleFolder(id: id)
      },
      progress: { await progress($0) },
      placeRules: { placements in
        guard isSameSpace() else { return false }
        return await self.placeRules(placements.map { RulePlacement(ruleID: $0.ruleID, folderID: $0.folderID) })
      },
      saveSchemas: { schemas in
        guard isSameSpace() else { return false }
        return self.saveMapLocalSchemas(schemas, inSpace: spaceID)
      },
    )
    .run(changes)
    guard succeeded else {
      guard isSameSpace() else { return String(localized: "The Space changed before the import was written.") }
      return workspaceMutationNotice?.message ?? String(localized: "Lens couldn't import the rules.")
    }
    return nil
  }
}
