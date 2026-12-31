import APISpecKit
import BreakpointEditorFeature
import ComposableArchitecture
import Foundation
import LensFoundation
import MapLocalEditorFeature
import ModelCodeKit
import ProxyConfigClient
import ProxyEngine
import RewriteEditorFeature
import RuleDevicesFeature
import RuleEditorFeature
import RuleEditorUI
import RulesClient

@Reducer
public struct RulesFeature {
  @ObservableState
  public struct State: Equatable {
    public var spaceId: UUID = Space.defaultID
    public var access: SpaceAccess = .personal
    public var snapshot: RulesSnapshot = .init()
    public var searchText = ""
    public var kindFilter: RuleTree.Kind?
    public var collapsedFolders: Set<UUID> = []
    public var breakpointEditor: RuleEditorNavigation<BreakpointRule> = .init()
    public var mapLocalEditor: RuleEditorNavigation<MapLocalRule> = .init()
    public var rewriteEditor: RuleEditorNavigation<RewriteRule> = .init()
    public var editor: RuleEditor.State?
    public var pendingExit: RuleEditorExit?
    @ObservationStateIgnored var exitGoneOn: SpaceExit?
    @Presents public var exitQuestion: AlertState<ExitAnswer>?
    public var reveal: Reveal?
    @ObservationStateIgnored var listOffsets: [UUID: CGFloat] = [:]
    public var renamingFolderID: UUID?
    public var renameText = ""
    public var pendingFocus: UUID?
    var pendingRow: AddedRow?
    public var exportFile: RulesFile?
    public var isImporting = false
    public var isChoosingSpec = false
    @Presents public var specImport: APISpecImportFeature.State?
    public var deviceChoices: RuleDeviceChoices = .init()
    @Presents public var folderDevices: RuleDevicePicker.State?
    public var newRuleKind: RuleTree.Kind?
    @Presents public var alert: AlertState<Alert>?
    var requestedSwitch: SwitchRequest?

    public init() {
    }

    enum SwitchRequest: Equatable {
      case rule(UUID)
      case folder(UUID, isEnabled: Bool)
    }

    public struct Reveal: Equatable, Sendable {
      public var row: RuleTree.Item
      public var part: RuleEditorPart?
      public var isSelected = false
      public var count: Int
    }

    struct AddedRow: Equatable {
      var row: RuleTree.Item
      var isSelected = false
    }

    public subscript(isRuleOn id: UUID) -> Bool {
      get { snapshot.isRuleOn(id) ?? false }
      set {
        if newValue != self[isRuleOn: id] {
          requestedSwitch = .rule(id)
        }
      }
    }

    public subscript(isFolderOn id: UUID) -> Bool {
      get { snapshot.tree.folder(id)?.isEnabled ?? false }
      set { requestedSwitch = .folder(id, isEnabled: newValue) }
    }

    public var canSwitch: Bool {
      snapshot.canSwitch(with: access)
    }

    public var canEdit: Bool {
      access.canPersistWorkspaceChanges
    }

    public var isEditing: Bool {
      breakpointEditor.context != nil || mapLocalEditor.context != nil || rewriteEditor.context != nil
    }

    public var isSaving: Bool {
      breakpointEditor.isSaving || mapLocalEditor.isSaving || rewriteEditor.isSaving
    }

    public var openRuleID: UUID? {
      breakpointEditor.openRuleID ?? mapLocalEditor.openRuleID ?? rewriteEditor.openRuleID
    }

    public var modelSource: String? {
      guard case let .mapLocal(editor) = editor else { return nil }
      return editor.modelSource
    }

    public var modelSchema: ModelSchema? {
      guard case let .mapLocal(editor) = editor else { return nil }
      return editor.modelSchema
    }

    public mutating func hideModel() {
      guard case var .mapLocal(mapLocal) = editor, mapLocal.showsModel else { return }
      mapLocal.showsModel = false
      editor = .mapLocal(mapLocal)
    }

    public var model: RulesPageModel {
      RulesPageModel(
        tree: snapshot.tree,
        rules: ruleInfo,
        searchText: searchText,
        kind: kindFilter,
        expandedFolders: Set(snapshot.tree.folderIDs).subtracting(collapsedFolders),
        pinnedRuleID: openRuleID,
      )
    }

    private var ruleInfo: [UUID: RulesPageModel.RuleInfo] {
      var info = [UUID: RulesPageModel.RuleInfo]()
      for rule in snapshot.breakpoints {
        info[rule.id] = .init(
          kind: .breakpoint,
          searchableText: [
            rule.name,
            rule.matchPattern ?? "",
            rule.matchMethod ?? "",
            BreakpointRuleSummary.displayName(for: rule),
          ],
        )
      }
      for rule in snapshot.mapLocal {
        info[rule.id] = .init(
          kind: .mapLocal,
          searchableText: MapLocalRuleSummary.searchableText(rule) + [MapLocalRuleSummary.displayName(for: rule)],
        )
      }
      for rule in snapshot.rewrite {
        info[rule.id] = .init(
          kind: .rewrite,
          searchableText: RewriteRuleSummary.searchableText(rule) + [RewriteRuleSummary.displayName(for: rule)],
        )
      }
      return info
    }

    public var enabledCount: Int {
      let inactive = snapshot.inactiveRuleIDs
      return snapshot.breakpoints.count { $0.isEnabled && !inactive.contains($0.id) }
        + snapshot.mapLocal.count { $0.isEnabled && $0.hasValidResponseSource && !inactive.contains($0.id) }
        + snapshot.rewrite.count { $0.isEnabled && !inactive.contains($0.id) }
    }

    public var subtitle: String {
      let total = model.totalRuleCount
      return total == 1
        ? String(localized: "1 rule · \(String(enabledCount)) enabled")
        : String(localized: "\(String(total)) rules · \(String(enabledCount)) enabled")
    }

    public func kind(of ruleID: UUID) -> RuleTree.Kind? {
      if snapshot.breakpoints.contains(where: { $0.id == ruleID }) {
        return .breakpoint
      }
      if snapshot.mapLocal.contains(where: { $0.id == ruleID }) {
        return .mapLocal
      }
      if snapshot.rewrite.contains(where: { $0.id == ruleID }) {
        return .rewrite
      }
      return nil
    }

    public var hasChanges: Bool {
      breakpointEditor.hasChanges || mapLocalEditor.hasChanges || rewriteEditor.hasChanges
    }

    public var holdsExit: Bool {
      guard let editor else { return false }
      return editor.hasChanges || editor.isBusy || editor.isBeingSaved
    }

    public var heldExit: SpaceExit? {
      guard case let .leaveSpace(exit) = pendingExit else { return nil }
      return exit
    }

    var waitsUnseen: Bool {
      heldExit != nil && exitQuestion == nil
    }

    public func canDeleteRule(_ ruleID: UUID) -> Bool {
      guard kind(of: ruleID) != nil else { return false }
      return canEdit && !isSaving && !(isOpen(ruleID) && hasChanges)
    }

    func canDuplicateRule(_ ruleID: UUID) -> Bool {
      canDeleteRule(ruleID)
    }

    public func isOpen(_ ruleID: UUID) -> Bool {
      openRuleID == ruleID
    }

    public func devices(of item: RuleTree.Item) -> [RuleDevice]? {
      snapshot.tree.folderChoosingDevices(above: item) == nil ? snapshot.tree.ownDevices(of: item) : nil
    }

    public func canChooseDevices(ofFolder id: UUID) -> Bool {
      guard !isSaving, snapshot.tree.folderChoosingDevices(above: .folder(id)) == nil else { return false }
      return canSwitch || snapshot.tree.ownDevices(of: .folder(id)) != nil
    }
  }

  public enum Alert: Equatable, Sendable {
    case deleteFolder(UUID)
  }

  public typealias ExitAnswer = RuleExitAnswer

  public enum Action: BindableAction, Equatable {
    case alert(PresentationAction<Alert>)
    case binding(BindingAction<State>)
    case exitQuestion(PresentationAction<ExitAnswer>)
    case leaveRequested(SpaceExit)
    case listDisappeared(spaceID: UUID, offset: CGFloat)
    case task
    case snapshotLoaded(RulesSnapshot)
    case activeSpaceChanged(UUID)
    case workspaceAccessChanged(SpaceAccess)
    case focusRule(UUID)
    case armToggled(Bool)
    case kindFilterTapped(RuleTree.Kind?)
    case showAllRulesTapped
    case folderDisclosureTapped(UUID)
    case newRuleTapped(RuleTree.Kind)
    case addTapped
    case newRuleKindTapped(RuleTree.Kind)
    case newRuleConfirmed
    case newRuleCancelled
    case ruleTapped(UUID)
    case ruleSwitchTapped(UUID)
    case resetMatchCountTapped(UUID)
    case deleteRuleTapped(UUID)
    case duplicateRuleTapped(UUID)
    case newFolderTapped(parentID: UUID?)
    case folderCreationFailed(UUID)
    case renameTapped(UUID)
    case renameCommitted(UUID)
    case renameCancelled
    case folderSwitchTapped(UUID, isEnabled: Bool)
    case folderDevicesTapped(UUID)
    case folderDevices(PresentationAction<RuleDevicePicker.Action>)
    case deviceChoicesLoaded(RuleDeviceChoices)
    case pageShown
    case deleteFolderTapped(UUID)
    case moveRequested(RuleTree.Item, RulesPageModel.Move)
    case moveItemsRequested([RuleTree.Item], folderID: UUID?, index: Int)
    case ungroupTapped(UUID)
    case newFolderFromSelectionTapped([UUID])
    case exportTapped(folderID: UUID?)
    case exportReady(RulesFile)
    case exportFinished(failure: String?)
    case importTapped
    case importLoaded(Data, name: String)
    case importFinished(RulesImport)
    case importSpecTapped
    case specLoaded(Data, name: String)
    case specFailed(String)
    case specRead(
      APISpec,
      inspectedHosts: [String],
      isInspectionEnabled: Bool,
      existingSchemas: [UUID: ModelSchema] = [:],
    )
    case specImport(PresentationAction<APISpecImportFeature.Action>)
    case chooseLocalFileTapped(UUID)
    case localFileBound(UUID)
    case editor(RuleEditor.Action)
    case modelCloseTapped
    case ruleDeleted(UUID)
    case ruleDuplicated(copyID: UUID)
    case restored(RuleTree.Item)
    case saveTookLong
  }

  enum CancelID {
    case slowSave
    case snapshots
  }

  @Dependency(\.continuousClock) var clock
  @Dependency(\.defaultAppStorage) var defaults
  @Dependency(\.proxyConfig) var proxyConfig
  @Dependency(\.rules) var rules
  @Dependency(\.uuid) var uuid

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      defer { syncEditor(&state) }
      switch action {
      case let .alert(.presented(.deleteFolder(id))):
        return deleteFolder(id, &state)

      case .exitQuestion(.dismiss):
        state.pendingExit = nil
        return .none

      case let .exitQuestion(.presented(answer)):
        guard let exit = state.pendingExit, let editor = state.editor else { return .none }
        switch answer {
        case .discard:
          return close(for: exit, &state)

        case .save:
          guard editor.saveBlockedReason == nil else {
            state.pendingExit = nil
            return .none
          }
          if case .leaveSpace = exit {
            return .send(.editor(editor.saveShortcutPressed))
          }
          return .send(.editor(editor.saveTapped))
        }

      case let .leaveRequested(exit):
        return leave(for: .leaveSpace(exit), &state)

      case .saveTookLong:
        guard state.waitsUnseen, case let .leaveSpace(exit) = state.pendingExit, let editor = state.editor else {
          return .none
        }
        state.exitQuestion = .saving(editor, before: exit)
        return .none

      case let .listDisappeared(spaceID, offset):
        state.listOffsets[spaceID] = offset
        if spaceID == state.snapshot.spaceId {
          state.reveal = nil
        }
        return .none

      case .binding:
        guard let request = state.requestedSwitch else { return .none }
        state.requestedSwitch = nil
        switch request {
        case let .rule(id): return toggle(id, state: state)
        case let .folder(id, isEnabled): return setFolder(id, isEnabled: isEnabled, state: state)
        }

      case .alert:
        return .none

      case .task:
        state.collapsedFolders = loadCollapsed(state.spaceId)
        return .run { [rules] send in
          for await snapshot in await rules.snapshots() {
            await send(.snapshotLoaded(snapshot))
          }
        }
        .cancellable(id: CancelID.snapshots, cancelInFlight: true)

      case let .snapshotLoaded(snapshot):
        let previous = state.snapshot
        state.snapshot = snapshot
        state.editor?.followSwitch(in: snapshot)
        reopenIfChanged(since: previous, &state)
        showPendingRow(&state)
        followDevices(&state)
        return .merge(
          closeIfDeleted(since: previous.tree, &state),
          focus(&state),
          previous.tree.chosenDevices == snapshot.tree.chosenDevices ? .none : loadDevices(state),
        )

      case let .activeSpaceChanged(spaceId):
        guard spaceId != state.spaceId else { return .none }
        state.spaceId = spaceId
        closeEditor(&state)
        state.reveal = nil
        state.pendingRow = nil
        state.searchText = ""
        state.kindFilter = nil
        state.alert = nil
        state.newRuleKind = nil
        state.renamingFolderID = nil
        state.specImport = nil
        state.folderDevices = nil
        state.collapsedFolders = loadCollapsed(spaceId)
        return .none

      case let .workspaceAccessChanged(access):
        state.access = access
        if !access.canPersistWorkspaceChanges {
          closeEditor(&state)
          state.newRuleKind = nil
          state.renamingFolderID = nil
          state.specImport = nil
        }
        if !state.canSwitch {
          state.folderDevices = nil
        }
        return .none

      case let .focusRule(id):
        state.pendingFocus = id
        return focus(&state)

      case let .armToggled(isArmed):
        state.snapshot.isBreakpointArmed = isArmed
        return .run { [rules] _ in await rules.setBreakpointsArmed(isArmed) }

      case let .kindFilterTapped(kind):
        state.kindFilter = kind.flatMap { state.kindFilter == $0 ? nil : $0 }
        return .none

      case .showAllRulesTapped:
        state.searchText = ""
        state.kindFilter = nil
        return .none

      case let .folderDisclosureTapped(id):
        let page = RulesPageModel(tree: state.snapshot.tree, rules: [:], searchText: state.searchText, kind: state.kindFilter)
        guard !page.isFiltering else { return .none }
        if state.collapsedFolders.contains(id) {
          state.collapsedFolders.remove(id)
        } else {
          state.collapsedFolders.insert(id)
        }
        saveCollapsed(state)
        return .none

      case let .newRuleTapped(kind):
        guard state.canEdit else { return .none }
        return leave(for: .newRule(kind), &state)

      case .addTapped:
        guard state.canEdit, !state.isSaving else { return .none }
        state.newRuleKind = state.kindFilter ?? .breakpoint
        return .none

      case let .newRuleKindTapped(kind):
        guard state.newRuleKind != nil, state.canEdit else { return .none }
        state.newRuleKind = kind
        return .none

      case .newRuleConfirmed:
        guard let kind = state.newRuleKind, state.canEdit else { return .none }
        state.newRuleKind = nil
        return leave(for: .newRule(kind), &state)

      case .newRuleCancelled:
        state.newRuleKind = nil
        return .none

      case let .ruleTapped(id):
        if state.isOpen(id) {
          return leave(for: .close, &state)
        }
        guard state.kind(of: id) != nil else { return .none }
        return leave(for: .openRule(id), &state)

      case let .ruleSwitchTapped(id):
        return toggle(id, state: state)

      case let .resetMatchCountTapped(id):
        return .run { [rules] _ in await rules.resetMatchCounts([id]) }

      case let .deleteRuleTapped(id):
        guard state.canDeleteRule(id) else { return .none }
        let spaceId = state.spaceId
        return .run { [rules] send in
          if await rules.delete(.rule(id), spaceId) {
            await send(.ruleDeleted(id))
          }
        }

      case let .duplicateRuleTapped(id):
        guard state.canDuplicateRule(id) else { return .none }
        let spaceId = state.spaceId
        return .run { [rules] send in
          if let copyID = await rules.duplicateRule(id, spaceId) {
            await send(.ruleDuplicated(copyID: copyID))
          }
        }

      case let .newFolderTapped(parentID):
        guard state.canEdit else { return .none }
        let id = uuid()
        let name = String(localized: "New Folder")
        return .merge(
          nameNewFolder(id, name, in: parentID, &state),
          .run { [rules] send in
            if await !rules.createFolder(id, name, parentID) {
              await send(.folderCreationFailed(id))
            }
          },
        )

      case let .folderCreationFailed(id):
        if state.renamingFolderID == id {
          state.renamingFolderID = nil
        }
        return .none

      case let .renameTapped(id):
        guard state.canEdit, state.renamingFolderID != id, let folder = state.snapshot.tree.folder(id) else { return .none }
        return beginRename(id, name: folder.name, &state)

      case let .renameCommitted(id):
        guard state.renamingFolderID == id else { return .none }
        return commitRename(&state)

      case .renameCancelled:
        state.renamingFolderID = nil
        return .none

      case let .folderDevicesTapped(id):
        guard state.canChooseDevices(ofFolder: id), let folder = state.snapshot.tree.folder(id) else { return .none }
        state.folderDevices = RuleDevicePicker.State(
          item: .folder(id),
          chosen: folder.devices,
          choices: state.deviceChoices,
          keepsLimit: !state.canSwitch,
        )
        return .none

      case let .deviceChoicesLoaded(choices), let .folderDevices(.presented(.choicesLoaded(choices))):
        if state.deviceChoices != choices {
          state.deviceChoices = choices
        }
        return .none

      case .folderDevices:
        return .none

      case .pageShown:
        return loadDevices(state)

      case let .folderSwitchTapped(id, isEnabled):
        return setFolder(id, isEnabled: isEnabled, state: state)

      case let .deleteFolderTapped(id):
        guard state.canEdit, state.snapshot.tree.folder(id) != nil else { return .none }
        if state.hasChanges, let open = openRule(inFolder: id, state) {
          state.alert = .deleteFolder(id, editing: open)
          return .none
        }
        return deleteFolder(id, &state)

      case let .moveRequested(item, move):
        guard state.canEdit else { return .none }
        if let folderID = move.folderID, state.collapsedFolders.remove(folderID) != nil {
          saveCollapsed(state)
        }
        return .run { [rules] _ in _ = await rules.move(item, move.folderID, move.index) }

      case let .moveItemsRequested(items, folderID, index):
        guard state.canEdit else { return .none }
        let moves = RulesPageModel(tree: state.snapshot.tree, rules: [:]).placements(items, into: folderID, at: index)
        guard !moves.isEmpty else { return .none }
        if let folderID, state.collapsedFolders.remove(folderID) != nil {
          saveCollapsed(state)
        }
        return .run { [rules] _ in
          for (item, move) in moves {
            guard await rules.move(item, move.folderID, move.index) else { return }
          }
        }

      case let .ungroupTapped(id):
        let tree = state.snapshot.tree
        guard state.canEdit, id != tree.agentFolderID, tree.folder(id) != nil else { return .none }
        let parent = tree.parent(of: .folder(id))
        let index = tree.items(in: parent).firstIndex(of: .folder(id)) ?? 0
        let moves = RulesPageModel(tree: tree, rules: [:]).placements(tree.items(in: id), into: parent, at: index)
        return .run { [rules] _ in
          for (item, move) in moves {
            guard await rules.move(item, move.folderID, move.index) else { return }
          }
          _ = await rules.deleteFolder(id)
        }

      case let .newFolderFromSelectionTapped(ruleIDs):
        let tree = state.snapshot.tree
        let items = RulesPageModel(tree: tree, rules: [:]).outermost(ruleIDs.map(RuleTree.Item.rule))
        guard state.canEdit, let first = items.first else { return .none }
        let parent = tree.parent(of: first)
        let index = tree.items(in: parent).firstIndex(of: first) ?? 0
        let id = uuid()
        let name = String(localized: "New Folder")
        return .merge(
          nameNewFolder(id, name, in: parent, &state),
          .run { [rules] send in
            guard await rules.createFolder(id, name, parent) else {
              await send(.folderCreationFailed(id))
              return
            }
            guard await rules.move(.folder(id), parent, index) else { return }
            for (offset, item) in items.enumerated() {
              guard await rules.move(item, id, offset) else { break }
            }
          },
        )

      case let .exportTapped(folderID):
        return .run { [rules] send in
          guard let file = await rules.exportFile(folderID) else { return }
          await send(.exportReady(file))
        }

      case let .exportReady(file):
        state.exportFile = file
        return .none

      case let .exportFinished(failure):
        state.exportFile = nil
        if let failure {
          state.alert = .exportFailed(String(localized: "Lens couldn't save the rules: \(failure)"))
        }
        return .none

      case .importTapped:
        guard state.canEdit else { return .none }
        state.isImporting = true
        return .none

      case let .importLoaded(data, name):
        state.isImporting = false
        return .run { [rules] send in
          await send(.importFinished(rules.importFile(data, name)))
        }

      case let .importFinished(result):
        state.isImporting = false
        switch result {
        case let .failed(message):
          state.alert = .importFailed(message)

        case let .imported(folderID):
          state.collapsedFolders.insert(folderID)
          saveCollapsed(state)
          state.pendingRow = .init(row: .folder(folderID))
          showPendingRow(&state)
        }
        return .none

      case .importSpecTapped:
        guard state.canEdit else { return .none }
        state.isChoosingSpec = true
        return .none

      case let .specLoaded(data, name):
        state.isChoosingSpec = false
        let spaceID = state.spaceId
        return .run { [proxyConfig, rules] send in
          let spec: APISpec
          do throws(APISpecReadError) {
            spec = try APISpecReader.read(data, fileName: name)
          } catch {
            await send(.specFailed(Self.message(error)))
            return
          }
          let configuration = await proxyConfig.load()
          await send(.specRead(
            spec,
            inspectedHosts: configuration.inspectedHosts,
            isInspectionEnabled: configuration.mitmEnabled,
            existingSchemas: rules.mapLocalSchemas(spaceID),
          ))
        }

      case let .specFailed(message):
        state.alert = .specFailed(message)
        return .none

      case let .specRead(spec, hosts, isInspectionEnabled, existingSchemas):
        guard state.canEdit else { return .none }
        let ledger = APISpecLedgerStore.load(spaceID: state.spaceId, from: defaults)
        let lineage = ScenarioRules.lineage(
          for: spec,
          spaceID: state.spaceId,
          existingRuleIDs: Set(state.snapshot.mapLocal.map(\.id)),
          folderIDs: state.snapshot.tree.folderIDs,
          newFolderID: uuid(),
        )
        let specFolderID = ScenarioRules.specFolderID(spaceID: state.spaceId, specTitle: spec.title, lineage: lineage)
        state.specImport = APISpecImportFeature.State(
          spec: spec,
          spaceID: state.spaceId,
          existingRules: state.snapshot.mapLocal,
          ledger: ledger.specs[specFolderID],
          lineage: lineage,
          replacementSeed: uuid(),
          existingFolderIDs: Set(state.snapshot.tree.folderIDs),
          inspectedHosts: hosts,
          isInspectionEnabled: isInspectionEnabled,
          existingSchemas: existingSchemas,
        )
        return .none

      case .specImport(.presented(.delegate(.cancelled))):
        state.specImport = nil
        return .none

      case let .specImport(.presented(.delegate(.imported(folderID, newFolderIDs)))):
        state.specImport = nil
        if !newFolderIDs.isEmpty {
          state.collapsedFolders.formUnion(newFolderIDs)
          saveCollapsed(state)
        }
        state.pendingRow = .init(row: .folder(folderID))
        showPendingRow(&state)
        guard case let .mapLocal(editor) = state.editor, editor.showsModel, editor.isEditing else { return .none }
        let ruleID = editor.draft.ruleID
        return .run { [rules] send in
          await send(.editor(.mapLocal(.modelSchemaLoaded(rules.mapLocalSchema(ruleID)))))
        }

      case .specImport:
        return .none

      case let .chooseLocalFileTapped(ruleID):
        guard state.access != .unavailable else { return .none }
        let spaceId = state.spaceId
        return .run { [rules] send in
          guard let path = await rules.chooseLocalFile(), await rules.setMapLocalFile(path, ruleID, spaceId) else { return }
          await send(.localFileBound(ruleID))
        }

      case let .localFileBound(ruleID):
        guard state.mapLocalEditor.context?.rule?.id == ruleID, !state.mapLocalEditor.hasChanges else { return .none }
        open(ruleID, &state)
        return .none

      case .editor(.breakpoint(.armToggled(true))):
        state.snapshot.isBreakpointArmed = true
        return .none

      case let .editor(action):
        if action.isSave, let part = state.editor?.blockedPart, let id = state.openRuleID {
          reveal(.rule(id), part: part, &state)
        }
        guard let outcome = action.outcome else { return .none }
        return editorAnswered(outcome, &state)

      case .modelCloseTapped:
        state.hideModel()
        return .none

      case let .ruleDeleted(id):
        if state.isOpen(id) {
          closeEditor(&state)
        }
        return .none

      case let .ruleDuplicated(copyID):
        state.pendingRow = .init(row: .rule(copyID), isSelected: true)
        showPendingRow(&state)
        return .none

      case let .restored(item):
        show(item, &state)
        return .none
      }
    }
    .ifLet(\.editor, action: \.editor) {
      RuleEditor.body
    }
    .ifLet(\.$alert, action: \.alert)
    .ifLet(\.$exitQuestion, action: \.exitQuestion)
    .ifLet(\.$specImport, action: \.specImport) {
      APISpecImportFeature()
    }
    .ifLet(\.$folderDevices, action: \.folderDevices) {
      RuleDevicePicker()
    }
    .onChange(of: \.waitsUnseen) { _, waitsUnseen in
      Reduce { _, _ in
        guard waitsUnseen else { return .cancel(id: CancelID.slowSave) }
        return .run { [clock] send in
          try await clock.sleep(for: .seconds(1))
          await send(.saveTookLong)
        }
        .cancellable(id: CancelID.slowSave, cancelInFlight: true)
      }
    }
    .onChange(of: \.heldExit) { exit, _ in
      exitEnded(exit)
    }
  }

  private func exitEnded(_ exit: SpaceExit?) -> Reduce<State, Action> {
    Reduce { state, _ in
      guard let exit, exit != state.exitGoneOn else { return .none }
      return .run { [rules] _ in await rules.stay(exit) }
    }
  }

  private func syncEditor(_ state: inout State) {
    let snapshot = state.snapshot
    if let context = state.breakpointEditor.context {
      if state.editor?.id != context.id {
        state.editor = .breakpoint(BreakpointEditorFeature.State(
          rule: context.rule,
          spaceId: context.spaceId,
          id: context.id,
          isReadOnly: !state.canEdit,
          canSwitch: state.canSwitch,
          isArmed: snapshot.isBreakpointArmed,
        ))
      }
    } else if let context = state.mapLocalEditor.context {
      if state.editor?.id != context.id {
        state.editor = .mapLocal(MapLocalEditorFeature.State(
          mode: context.rule.map(MapLocalEditorMode.edit) ?? .create(),
          spaceId: context.spaceId,
          id: context.id,
          isReadOnly: !state.canEdit,
          canSwitch: state.canSwitch,
        ))
      }
    } else if let context = state.rewriteEditor.context {
      if state.editor?.id != context.id {
        state.editor = .rewrite(RewriteEditorFeature.State(
          rule: context.rule,
          spaceId: context.spaceId,
          id: context.id,
          isReadOnly: !state.canEdit,
          canSwitch: state.canSwitch,
        ))
      }
    } else if state.editor != nil {
      state.editor = nil
    }
    state.editor?.followSwitch(in: snapshot)

    switch state.editor {
    case var .breakpoint(editor):
      if editor.isArmed != snapshot.isBreakpointArmed {
        editor.isArmed = snapshot.isBreakpointArmed
        state.editor = .breakpoint(editor)
      }
      sync(&state.breakpointEditor, hasChanges: editor.hasChanges, isSaving: editor.isSaving)

    case let .mapLocal(editor):
      sync(&state.mapLocalEditor, hasChanges: editor.hasChanges, isSaving: editor.isSaving)

    case let .rewrite(editor):
      sync(&state.rewriteEditor, hasChanges: editor.hasChanges, isSaving: editor.isSaving)

    case nil:
      break
    }
  }

  private func sync(_ navigation: inout RuleEditorNavigation<some Any>, hasChanges: Bool, isSaving: Bool) {
    if navigation.hasChanges != hasChanges {
      navigation.hasChanges = hasChanges
    }
    if navigation.isSaving != isSaving {
      navigation.isSaving = isSaving
    }
  }

  private func leave(for exit: RuleEditorExit, _ state: inout State) -> Effect<Action> {
    guard let editor = state.editor, state.holdsExit else { return go(exit, &state) }
    state.pendingExit = exit
    state.exitGoneOn = nil
    guard !editor.isBusy, !editor.isSavingInPlace else {
      state.exitQuestion = nil
      return .none
    }
    let question = AlertState.saveChanges(to: editor)
    if state.exitQuestion != question {
      state.exitQuestion = question
    }
    return .none
  }

  private func go(_ exit: RuleEditorExit, _ state: inout State) -> Effect<Action> {
    state.pendingExit = nil
    state.exitQuestion = nil
    switch exit {
    case .close:
      let id = state.openRuleID
      closeEditor(&state)
      if let id, state.kind(of: id) != nil {
        reveal(.rule(id), &state)
      }
      return .none

    case let .openRule(id):
      open(id, &state)
      reveal(.rule(id), &state)
      return .none

    case let .newRule(kind):
      let id = uuid()
      closeEditor(&state)
      open(kind, ruleID: nil, id: id, &state)
      reveal(.rule(id), &state)
      return .none

    case let .leaveSpace(exit):
      state.exitGoneOn = exit
      return .run { [rules] _ in await rules.leave(exit) }
    }
  }

  private func editorAnswered(_ outcome: RuleEditor.Outcome, _ state: inout State) -> Effect<Action> {
    switch outcome {
    case .closeRequested:
      return leave(for: .close, &state)

    case .saved:
      ruleSaved(&state)
      return close(for: state.pendingExit, &state)

    case .savedInPlace:
      ruleSaved(&state)
      guard let exit = state.pendingExit else { return .none }
      return leave(for: exit, &state)

    case .failed:
      if let id = state.openRuleID {
        reveal(.rule(id), part: .saveError, &state)
      }
      guard let exit = state.pendingExit else { return .none }
      state.pendingExit = nil
      state.exitQuestion = nil
      guard case let .leaveSpace(held) = exit else { return .none }
      return .run { [rules] _ in await rules.showPage(held) }
    }
  }

  private func close(for exit: RuleEditorExit?, _ state: inout State) -> Effect<Action> {
    guard let exit, exit != .close else { return go(.close, &state) }
    closeEditor(&state)
    return go(exit, &state)
  }

  private func ruleSaved(_ state: inout State) {
    switch state.editor {
    case let .breakpoint(editor): state.breakpointEditor.context?.rule = editor.baseline
    case let .mapLocal(editor): state.mapLocalEditor.context?.rule = editor.baseline
    case let .rewrite(editor): state.rewriteEditor.context?.rule = editor.baseline
    case nil: break
    }
  }

  private func open(_ ruleID: UUID, _ state: inout State) {
    closeEditor(&state)
    guard let kind = state.kind(of: ruleID) else { return }
    open(kind, ruleID: ruleID, id: uuid(), &state)
  }

  private func open(_ kind: RuleTree.Kind, ruleID: UUID?, id: UUID, _ state: inout State) {
    let snapshot = state.snapshot
    switch kind {
    case .breakpoint:
      let rule = snapshot.breakpoints.first { $0.id == ruleID }
      state.breakpointEditor.context = .init(id: id, spaceId: state.spaceId, rule: rule)

    case .mapLocal:
      let rule = snapshot.mapLocal.first { $0.id == ruleID }
      state.mapLocalEditor.context = .init(id: id, spaceId: state.spaceId, rule: rule)

    case .rewrite:
      let rule = snapshot.rewrite.first { $0.id == ruleID }
      state.rewriteEditor.context = .init(id: id, spaceId: state.spaceId, rule: rule)
    }
  }

  private func closeEditor(_ state: inout State) {
    state.breakpointEditor = .init()
    state.mapLocalEditor = .init()
    state.rewriteEditor = .init()
    state.pendingExit = nil
    state.exitQuestion = nil
  }

  private func closeIfDeleted(since previous: RuleTree, _ state: inout State) -> Effect<Action> {
    guard
      let id = state.openRuleID, previous.rule(id) != nil, state.snapshot.tree.rule(id) == nil
    else { return .none }
    guard !state.holdsExit else {
      reveal(.rule(id), &state)
      return .none
    }
    return close(for: state.pendingExit, &state)
  }

  private func reopenIfChanged(since previous: RulesSnapshot, _ state: inout State) {
    guard
      !state.holdsExit,
      case let .mapLocal(editor) = state.editor,
      let rule = state.snapshot.mapLocal.first(where: { $0.id == editor.draft.ruleID }),
      let before = previous.mapLocal.first(where: { $0.id == rule.id }), before != rule
    else { return }
    var saved = editor.baseline
    if saved.responseSource == .inlineBody {
      saved.localPath = rule.localPath
    }
    guard MapLocalEditorDraft(mode: .edit(rule)).makeRule() != saved else { return }
    open(rule.id, &state)
  }

  private func focus(_ state: inout State) -> Effect<Action> {
    guard let id = state.pendingFocus, state.kind(of: id) != nil else { return .none }
    state.pendingFocus = nil
    openFolders(above: .rule(id), &state)
    guard !state.isOpen(id) else {
      reveal(.rule(id), &state)
      return .none
    }
    return leave(for: .openRule(id), &state)
  }

  private func showPendingRow(_ state: inout State) {
    guard let added = state.pendingRow, state.snapshot.tree.sortOrder(of: added.row) != nil else { return }
    state.pendingRow = nil
    show(added.row, isSelected: added.isSelected, &state)
  }

  private func show(_ row: RuleTree.Item, isSelected: Bool = false, _ state: inout State) {
    openFolders(above: row, &state)
    if !state.model.rows.contains(where: { $0.item == row }) {
      state.searchText = ""
      state.kindFilter = nil
    }
    reveal(row, isSelected: isSelected, &state)
  }

  private func reveal(
    _ row: RuleTree.Item,
    part: RuleEditorPart? = nil,
    isSelected: Bool = false,
    _ state: inout State,
  ) {
    state.reveal = .init(row: row, part: part, isSelected: isSelected, count: (state.reveal?.count ?? 0) + 1)
  }

  private func nameNewFolder(_ id: UUID, _ name: String, in parentID: UUID?, _ state: inout State) -> Effect<Action> {
    state.searchText = ""
    state.kindFilter = nil
    if let parentID {
      openFolders(above: .folder(parentID), and: parentID, &state)
    }
    reveal(.folder(id), &state)
    return beginRename(id, name: name, &state)
  }

  private func beginRename(_ id: UUID, name: String, _ state: inout State) -> Effect<Action> {
    let commit = commitRename(&state)
    state.renameText = name
    state.renamingFolderID = id
    return commit
  }

  private func commitRename(_ state: inout State) -> Effect<Action> {
    guard let id = state.renamingFolderID else { return .none }
    let name = state.renameText.trimmingCharacters(in: .whitespacesAndNewlines)
    state.renamingFolderID = nil
    guard !name.isEmpty, name != state.snapshot.tree.folder(id)?.name else { return .none }
    return .run { [rules] _ in _ = await rules.renameFolder(id, name) }
  }

  private func followDevices(_ state: inout State) {
    guard var picker = state.folderDevices, case let .folder(id) = picker.item else { return }
    guard state.snapshot.tree.folder(id) != nil, state.canChooseDevices(ofFolder: id) || state.isSaving else {
      state.folderDevices = nil
      return
    }
    picker.follow(state.snapshot.tree)
    if picker != state.folderDevices {
      state.folderDevices = picker
    }
  }

  private func loadDevices(_ state: State) -> Effect<Action> {
    guard !state.snapshot.tree.chosenDevices.isEmpty else { return .none }
    return .run { [rules] send in await send(.deviceChoicesLoaded(rules.deviceChoices())) }
  }

  private func setFolder(_ id: UUID, isEnabled: Bool, state: State) -> Effect<Action> {
    guard state.canSwitch else { return .none }
    return .run { [rules] _ in _ = await rules.setFolderEnabled(id, isEnabled) }
  }

  private func toggle(_ id: UUID, state: State) -> Effect<Action> {
    guard let isOn = state.snapshot.isRuleOn(id), state.canSwitch, !state.isSaving else { return .none }
    let spaceId = state.spaceId
    return .run { [rules] _ in await rules.setRuleEnabled(id, !isOn, spaceId) }
  }

  static func message(_ error: APISpecReadError) -> String {
    switch error {
    case .notText:
      String(localized: "The file isn't text.")
    case .tooLarge:
      String(localized: "The file is too large to read as an API spec.")
    case let .syntax(detail):
      String(localized: "The file isn't valid YAML or JSON (\(detail)).")
    case .notASpec:
      String(localized: "The file isn't an OpenAPI spec.")
    case .swagger2:
      String(localized: "Swagger 2.0 specs aren't supported. Convert the spec to OpenAPI 3.")
    case let .unsupportedVersion(version):
      String(localized: "OpenAPI \(version) isn't supported. Lens reads OpenAPI 3.0 and 3.1.")
    case .noOperations:
      String(localized: "The spec has no operations with responses.")
    }
  }

  private func deleteFolder(_ id: UUID, _ state: inout State) -> Effect<Action> {
    guard state.canEdit else { return .none }
    let rename = state.renamingFolderID == id ? commitRename(&state) : .none
    if openRule(inFolder: id, state) != nil {
      closeEditor(&state)
    }
    let spaceId = state.spaceId
    return .concatenate(rename, .run { [rules] _ in _ = await rules.delete(.folder(id), spaceId) })
  }

  private func openRule(inFolder id: UUID, _ state: State) -> RuleEditor.State? {
    guard let ruleID = state.openRuleID, state.snapshot.tree.ruleIDs(inFolder: id).contains(ruleID) else { return nil }
    return state.editor
  }

  private func openFolders(above item: RuleTree.Item, and folder: UUID? = nil, _ state: inout State) {
    var folders = Set([folder].compactMap(\.self))
    var parent = state.snapshot.tree.parent(of: item)
    while let id = parent {
      folders.insert(id)
      parent = state.snapshot.tree.parent(of: .folder(id))
    }
    guard !state.collapsedFolders.isDisjoint(with: folders) else { return }
    state.collapsedFolders.subtract(folders)
    saveCollapsed(state)
  }

  private func collapsedKey(_ spaceId: UUID) -> String {
    "rules.collapsedFolders.\(spaceId.uuidString)"
  }

  private func loadCollapsed(_ spaceId: UUID) -> Set<UUID> {
    Set((defaults.stringArray(forKey: collapsedKey(spaceId)) ?? []).compactMap(UUID.init(uuidString:)))
  }

  private func saveCollapsed(_ state: State) {
    defaults.set(state.collapsedFolders.map(\.uuidString).sorted(), forKey: collapsedKey(state.spaceId))
  }
}

extension AlertState where Action == RulesFeature.Alert {
  static func deleteFolder(_ id: UUID, editing rule: RuleEditor.State) -> Self {
    AlertState {
      TextState("Delete Folder?")
    } actions: {
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
      ButtonState(role: .destructive, action: .deleteFolder(id)) {
        TextState("Delete Folder")
      }
    } message: {
      TextState("“\(rule.title)” in this folder has changes that aren't saved. Undo doesn't bring them back.")
    }
  }

  static func exportFailed(_ message: String) -> Self {
    AlertState {
      TextState("Couldn't Export Rules")
    } message: {
      TextState(message)
    }
  }

  static func importFailed(_ message: String) -> Self {
    AlertState {
      TextState("Couldn't Import Rules")
    } message: {
      TextState(message)
    }
  }

  static func specFailed(_ message: String) -> Self {
    AlertState {
      TextState("Couldn't Read API Spec")
    } message: {
      TextState(message)
    }
  }
}
