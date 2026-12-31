import APISpecKit
import AppFeature
import AppKit
import ComposableArchitecture
import DesignTokens
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPServer
import LensPersistence
import Observation
import ProxyEngine
import RulesClient
import RulesFeature
import SpacesFeature
import Synchronization
import ToastUI

extension RulesClient {
  static func live(_ owner: WeakAppState) -> Self {
    RulesClient(
      snapshots: {
        AsyncStream { continuation in
          let stop = RulesSnapshotStop()
          Task { @MainActor in followRulesSnapshot(owner, into: continuation, until: stop) }
          continuation.onTermination = { _ in stop.flag.store(true, ordering: .relaxed) }
        }
      },
      setBreakpointsArmed: { owner.appState?.core.setBreakpointsArmed($0) },
      setRuleEnabled: { id, isEnabled, spaceId in
        guard let appState = owner.appState else { return }
        await finishing { await appState.setRuleEnabled(id, isEnabled, inSpace: spaceId) }
      },
      saveRule: { draft, isNew, spaceId in
        await finishing { await owner.appState?.saveRule(draft, isNew: isNew, inSpace: spaceId) }
      },
      mapLocalRule: { id, spaceId in
        guard
          let appState = owner.appState, appState.activeSpaceId == spaceId,
          appState.ruleTree.foldersAreOn(above: id)
        else { return nil }
        return appState.activeRules.mapLocal.first { $0.id == id }
      },
      mapLocalRuleAhead: {
        owner.appState?.rulesSnapshot.mapLocalRule(ahead: $0, url: $1, method: $2, sentBy: $3)
      },
      delete: { item, spaceId in
        await finishing { await owner.appState?.deleteRules(item, inSpace: spaceId) ?? false }
      },
      duplicateRule: { id, spaceId in
        await finishing { await owner.appState?.duplicateRule(id, inSpace: spaceId) }
      },
      setMapLocalFile: { owner.appState?.setMapLocalFileBinding($0, forRule: $1, inSpace: $2) ?? false },
      createFolder: { await owner.appState?.createRuleFolder(id: $0, name: $1, parentFolderID: $2) ?? false },
      renameFolder: { await owner.appState?.renameRuleFolder(id: $0, name: $1) ?? false },
      setFolderEnabled: { await owner.appState?.setRuleFolderEnabled(id: $0, isEnabled: $1) ?? false },
      setDevices: { devices, item in
        await finishing { await owner.appState?.chooseRuleDevices(devices, for: item) ?? false }
      },
      deviceChoices: {
        let roster = owner.appState?.coordinator.trafficStore.clientRoster
        return await RuleDeviceChoices.onThisMac(clients: (roster?.clients ?? []) + (roster?.simulators ?? []))
      },
      deleteFolder: { await owner.appState?.deleteRuleFolder(id: $0) ?? false },
      move: { await owner.appState?.moveRuleTreeItem($0, toFolder: $1, at: $2) ?? false },
      resetMatchCounts: { owner.appState?.core.resetMapLocalMatchCounts($0) },
      chooseLocalFile: {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose")
        guard panel.runModal() == .OK else { return nil }
        return panel.url?.path
      },
      exportFile: { folderID in
        guard let appState = owner.appState, let file = appState.rulesFile(folderID: folderID) else { return nil }
        let name = folderID.flatMap { appState.ruleTree.folder($0)?.name } ?? appState.activeSpace?.name ?? "Rules"
        return (try? file.encoded()).map { RulesFile(name: name, data: $0) }
      },
      importFile: { data, name in
        guard let appState = owner.appState else {
          return .failed(String(localized: "Lens isn't ready. Try again in a moment."))
        }
        return await appState.importRules(data, named: name)
      },
      mapLocalSchemas: { owner.appState?.mapLocalSchemas(inSpace: $0) ?? [:] },
      mapLocalSchema: { owner.appState?.mapLocalSchema(forRule: $0) },
      applySpecImport: { changes, spaceID, progress in
        guard let appState = owner.appState else {
          return String(localized: "Lens isn't ready. Try again in a moment.")
        }
        return await appState.applySpecImport(changes, inSpace: spaceID, progress: progress)
      },
      leave: { owner.appState?.openRuleAnswered(before: $0) },
      stay: { owner.appState?.openRuleStays(before: $0) },
      showPage: { owner.appState?.showRulesPage(before: $0) },
    )
  }
}

@MainActor
private func finishing<Answer: Sendable>(_ write: @escaping @MainActor () async -> Answer) async -> Answer {
  await Task { await write() }.value
}

extension AppState {
  var rulesSnapshot: RulesSnapshot {
    let rules = activeRules
    return RulesSnapshot(
      spaceId: activeSpaceId,
      localSwitches: teamWorkspace != nil,
      breakpoints: rules.breakpoints,
      mapLocal: rules.mapLocal,
      rewrite: rules.rewrite,
      inactiveRuleIDs: rules.inactiveIDs,
      isBreakpointArmed: usesInProcessCore ? coordinator.breakpointEngine.isArmed : breakpointMirror.isArmed,
      tree: ruleTree,
      mapLocalMatchCounts: mapLocalMatchCounts,
    )
  }

  func importRules(_ data: Data, named name: String) async -> RulesImport {
    let file: LensRulesFile
    do {
      file = try LensRulesFile.decode(data)
    } catch {
      return .failed(error.description)
    }
    guard file.ruleCount > 0 else { return .failed(String(localized: "The file holds no rules.")) }
    guard let folderID = await importRulesFile(file, named: name) else {
      return .failed(workspaceMutationNotice?.message ?? String(localized: "Lens couldn't import the rules."))
    }
    return .imported(folderID: folderID)
  }
}

@MainActor
private func followRulesSnapshot(
  _ owner: WeakAppState,
  into continuation: AsyncStream<RulesSnapshot>.Continuation,
  until stop: RulesSnapshotStop,
) {
  guard !stop.flag.load(ordering: .relaxed) else { return }
  let snapshot = withObservationTracking {
    owner.appState?.rulesSnapshot ?? RulesSnapshot()
  } onChange: {
    Task { @MainActor in followRulesSnapshot(owner, into: continuation, until: stop) }
  }
  continuation.yield(snapshot)
}

private final nonisolated class RulesSnapshotStop: Sendable {
  let flag: Atomic = .init(false)
}

extension AppState {
  func setRuleEnabled(_ id: UUID, _ isEnabled: Bool, inSpace spaceId: UUID) async {
    guard activeSpaceId == spaceId else { return }
    var rules = rulesSnapshot
    switch rules.setRuleEnabled(id, isEnabled) {
    case .breakpoint: await replaceBreakpointRules(rules.breakpoints, forSpace: spaceId)
    case .mapLocal: await replaceMapLocalRules(rules.mapLocal, forSpace: spaceId)
    case .rewrite: await replaceRewriteRules(rules.rewrite, forSpace: spaceId)
    case nil: break
    }
  }

  func chooseRuleDevices(_ devices: [RuleDevice]?, for item: RuleTree.Item) async -> Bool {
    let isSaved = await setRuleDevices(devices, for: item)
    if let use = FeatureUse.choosingDevices(devices, for: item, isSaved: isSaved) {
      AppTelemetry.record(use)
    }
    guard isSaved else { return false }
    if case let .rule(id) = item, !ruleTree.contains(item) {
      devicesChosenAhead[id] = devices
    }
    return true
  }

  func saveRule(
    _ draft: RuleDraft,
    isNew: Bool,
    inSpace spaceId: UUID,
    switchesRivalsOff: Bool = true,
  ) async -> SavedRule? {
    guard activeSpaceId == spaceId, spaceAccess(for: spaceId).canPersistWorkspaceChanges else { return nil }
    switch isNew ? draft : draft.keepingSwitch(in: rulesSnapshot) {
    case let .breakpoint(rule):
      guard
        let rules = RuleDraft.upserting(rule, into: activeRules.breakpoints, isNew: isNew),
        await replaceBreakpointRules(rules, forSpace: spaceId)
      else { return nil }
      if isNew {
        AppTelemetry.record(.breakpointCreated)
      }
      return SavedRule()

    case let .mapLocal(rule):
      guard var rules = RuleDraft.upserting(rule, into: activeRules.mapLocal, isNew: isNew) else { return nil }
      let rivals = switchesRivalsOff
        ? rulesSnapshot.rivalsSwitchedOff(bySaving: rule, chosenAhead: devicesChosenAhead[rule.id])
        : []
      var saved = SavedRule()
      for index in rules.indices where rivals.contains(rules[index].id) {
        rules[index].isEnabled = false
        saved.switchedOff[rules[index].id] = MapLocalRuleSummary.displayName(for: rules[index])
      }
      guard
        await replaceMapLocalRules(rules, forSpace: spaceId),
        setMapLocalFileBinding(
          rule.responseSource == .localFile ? rule.localPath : nil,
          forRule: rule.id,
          inSpace: spaceId,
        )
      else { return nil }
      if isNew {
        AppTelemetry.record(.mapLocalCreated)
      }
      return saved

    case let .rewrite(rule):
      guard
        let rules = RuleDraft.upserting(rule, into: activeRules.rewrite, isNew: isNew),
        await replaceRewriteRules(rules, forSpace: spaceId)
      else { return nil }
      if isNew {
        AppTelemetry.record(.rewriteCreated)
      }
      return SavedRule()
    }
  }

  func deleteRules(_ item: RuleTree.Item, inSpace spaceId: UUID) async -> Bool {
    guard activeSpaceId == spaceId, spaceAccess(for: spaceId).canPersistWorkspaceChanges else { return false }
    let message = deletedRulesMessage(item)
    guard let restore = await takeOutRules(item, inSpace: spaceId) else { return false }
    let actionName =
      switch item {
      case .folder: String(localized: "Delete Folder")
      case .rule: String(localized: "Delete Rule")
      }
    rulesUndo.deleted(in: spaceId, message, actionName: actionName, restore: restore) { [weak self] in
      await self?.takeOutRules(item, inSpace: spaceId)
    }
    return true
  }

  private func takeOutRules(_ item: RuleTree.Item, inSpace spaceId: UUID) async -> DeletionUndo.Restore? {
    guard activeSpaceId == spaceId, let removed = rulesToRemove(item), await changeRuleTree(.delete(item)) else {
      return nil
    }
    return { [weak self] in await self?.restoreRules(removed) ?? false }
  }

  private func restoreRules(_ removed: RemovedRules) async -> Bool {
    guard activeSpaceId == removed.spaceID, await changeRuleTree(.restore(removed)) else { return false }
    appStore.send(.rules(.snapshotLoaded(rulesSnapshot)))
    appStore.send(.rules(.restored(removed.item)))
    return true
  }

  func duplicateRule(_ id: UUID, inSpace spaceId: UUID) async -> UUID? {
    guard activeSpaceId == spaceId, spaceAccess(for: spaceId).canPersistWorkspaceChanges else { return nil }
    let copyID = UUID()
    let name = String(localized: "Copy of \(ruleTitle(id))")
    guard
      let copy = rulesToRemove(.rule(id))?.copyOfRule(id: copyID, name: name),
      await changeRuleTree(.insert(copy))
    else { return nil }
    let undone = UndoneDuplicate()
    let takeBack: DeletionUndo.Restore = { [weak self] in
      await self?.takeBackDuplicate(copyID, inSpace: spaceId, keptIn: undone) ?? false
    }
    rulesUndo.deleted(in: spaceId, nil, actionName: String(localized: "Duplicate Rule"), restore: takeBack) {
      guard let putBack = undone.putBack, await putBack() else { return nil }
      return takeBack
    }
    return copyID
  }

  private func takeBackDuplicate(_ id: UUID, inSpace spaceId: UUID, keptIn undone: UndoneDuplicate) async -> Bool {
    guard activeSpaceId == spaceId else { return false }
    undone.putBack = nil
    guard ruleTree.rule(id) != nil else { return true }
    let page = appStore.rules
    guard !(page.isOpen(id) && page.holdsExit) else { return false }
    undone.putBack = await takeOutRules(.rule(id), inSpace: spaceId)
    return undone.putBack != nil
  }

  private func deletedRulesMessage(_ item: RuleTree.Item) -> String {
    switch item {
    case let .rule(id):
      return String(localized: "Deleted “\(ruleTitle(id))”")

    case let .folder(id):
      let name = ruleTree.folder(id)?.name ?? ""
      let rules = ruleTree.ruleIDs(inFolder: id).count
      return switch rules {
      case 0: String(localized: "Deleted “\(name)”")
      case 1: String(localized: "Deleted “\(name)” and 1 rule")
      default: String(localized: "Deleted “\(name)” and \(String(rules)) rules")
      }
    }
  }

  private func ruleTitle(_ id: UUID) -> String {
    let rules = activeRules
    return rules.mapLocal.first { $0.id == id }.map { MapLocalRuleSummary.displayName(for: $0) }
      ?? rules.rewrite.first { $0.id == id }.map { RewriteRuleSummary.displayName(for: $0) }
      ?? rules.breakpoints.first { $0.id == id }.map { BreakpointRuleSummary.displayName(for: $0) }
      ?? String(localized: "Rule")
  }
}

private final class UndoneDuplicate {
  var putBack: DeletionUndo.Restore?
}

extension RemovedRules {
  func copyOfRule(id copyID: UUID, name: String) -> RemovedRules {
    var copy = RemovedRules(
      item: .rule(copyID),
      spaceID: spaceID,
      parentFolderID: parentFolderID,
      index: index + 1,
      files: files.map { MapLocalFileBindingRecord(id: copyID, localPath: $0.localPath) },
      schemas: schemas.map { MapLocalRuleSchemaRecord(id: copyID, schemaData: $0.schemaData) },
      devices: devices.map { RuleDeviceRecord(id: copyID, devicesData: $0.devicesData) },
    )
    let limitsToDevices = (breakpoints.map(\.limitsToDevices) + mapLocal.map(\.limitsToDevices)
      + rewrite.map(\.limitsToDevices)).contains(true) ? true : nil
    var rules: [AnyRule] = breakpoints.map { .breakpoint($0.toBreakpointRule()) }
    rules += mapLocal.map { .mapLocal($0.toMapLocalRule()) }
    rules += rewrite.map { .rewrite($0.toRewriteRule()) }
    for rule in rules {
      switch rule.withID(copyID) {
      case var .breakpoint(rule):
        rule.name = name
        rule.isEnabled = false
        var record = BreakpointRuleRecord(from: rule, sortOrder: copy.index, spaceId: spaceID)
        record.limitsToDevices = limitsToDevices
        copy.breakpoints.append(record)

      case var .mapLocal(rule):
        rule.name = name
        rule.isEnabled = false
        var record = MapLocalRuleRecord(from: rule, sortOrder: copy.index, spaceId: spaceID)
        record.limitsToDevices = limitsToDevices
        copy.mapLocal.append(record)

      case var .rewrite(rule):
        rule.name = name
        rule.isEnabled = false
        var record = RewriteRuleRecord(from: rule, sortOrder: copy.index, spaceId: spaceID)
        record.limitsToDevices = limitsToDevices
        copy.rewrite.append(record)
      }
    }
    return copy
  }
}
