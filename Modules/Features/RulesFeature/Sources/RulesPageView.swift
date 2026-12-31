import AlertUI
import AppKit
import BreakpointEditorFeature
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import FilterToggleUI
import LensFoundation
import MapLocalEditorFeature
import ProxyEngine
import RewriteEditorFeature
import RuleDevicesFeature
import RuleEditorFeature
import RulesClient
import SearchFieldUI
import SwiftUI
import ThemeUI
import TooltipUI
import UniformTypeIdentifiers
import WorkspaceBannerUI
import WorkspaceChromeUI

public struct RulesPageView: View {
  @Bindable var store: StoreOf<RulesFeature>
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.lensThemePalette) private var palette
  @State private var revealedRuleID: UUID?
  @State private var dropTarget: RulesPageModel.DropTarget?
  @State private var draggedItems: [RuleTree.Item] = []
  @State private var selection: Set<UUID> = []
  @State private var selectionAnchor: UUID?
  @State private var shiftRange: Set<UUID> = []

  public init(store: StoreOf<RulesFeature>) {
    self.store = store
  }

  public var body: some View {
    let model = store.model
    VStack(spacing: 0) {
      WorkspaceReadOnlyBanner(access: store.access)
      toolbar(model)
      ruleList(model)
    }
    .lensDialog(
      isPresented: $store.newRuleKind.isPresented,
      onEscape: { store.send(.newRuleCancelled) },
      onReturn: { store.send(.newRuleConfirmed) },
    ) {
      NewRuleDialog(store: store)
    }
    .lensDialog(
      isPresented: $store.scope(state: \.specImport, action: \.specImport).isPresented,
      onEscape: { store.send(.specImport(.presented(.cancelTapped))) },
      onReturn: { store.send(.specImport(.presented(.importTapped))) },
    ) {
      if let store = store.scope(state: \.specImport, action: \.specImport.presented) {
        APISpecImportDialog(store: store)
      }
    }
    .lensAlert($store.scope(state: \.alert, action: \.alert))
    .fileExporter(
      isPresented: $store.exportFile.isPresented,
      document: store.exportFile.map { RulesDocument(data: $0.data) },
      contentType: RulesDocument.contentType,
      defaultFilename: store.exportFile.map { "\($0.name).\(RulesDocument.fileExtension)" },
    ) { exportFinished($0) }
    .fileImporter(isPresented: $store.isImporting, allowedContentTypes: RulesDocument.readableContentTypes) {
      importChosen($0)
    }
    .navigationTitle("Rules")
    .onAppear { store.send(.pageShown) }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      store.send(.pageShown)
    }
    #if DEBUG
    .task(id: store.snapshot.tree.folderIDs.count + store.model.totalRuleCount) { openCaptureEditorIfRequested() }
    #endif
  }

  private func exportFinished(_ result: Result<URL, any Error>) {
    if case let .failure(error) = result {
      store.send(.exportFinished(failure: error.localizedDescription))
    } else {
      store.send(.exportFinished(failure: nil))
    }
  }

  private static let specTypes: [UTType] = [.yaml, .json] + [UTType(filenameExtension: "yml")].compactMap(\.self)

  private func specChosen(_ result: Result<URL, any Error>) {
    read(result, as: { .specLoaded($0, name: $1) }, failed: { .specFailed($0) })
  }

  private func importChosen(_ result: Result<URL, any Error>) {
    read(result, as: { .importLoaded($0, name: $1) }, failed: { .importFinished(.failed($0)) })
  }

  private func read(
    _ result: Result<URL, any Error>,
    as loaded: (Data, String) -> RulesFeature.Action,
    failed: (String) -> RulesFeature.Action,
  ) {
    switch result {
    case let .success(url):
      let accessing = url.startAccessingSecurityScopedResource()
      defer {
        if accessing {
          url.stopAccessingSecurityScopedResource()
        }
      }
      do {
        try store.send(loaded(Data(contentsOf: url), url.deletingPathExtension().lastPathComponent))
      } catch {
        store.send(failed(String(localized: "Lens couldn't read the file: \(error.localizedDescription)")))
      }

    case let .failure(error):
      store.send(failed(String(localized: "Lens couldn't read the file: \(error.localizedDescription)")))
    }
  }

  private func toolbar(_ model: RulesPageModel) -> some View {
    RulesToolbarLayout(spacing: AppLayout.Padding.sm) {
      HStack(spacing: AppLayout.Padding.sm) {
        filters(model)
      }
      searchAndAdd
    }
    .padding(.horizontal, AppLayout.Padding.xl)
    .padding(.vertical, AppLayout.Padding.sm)
    .fileImporter(isPresented: $store.isChoosingSpec, allowedContentTypes: Self.specTypes) { specChosen($0) }
  }

  @ViewBuilder
  private func filters(_ model: RulesPageModel) -> some View {
    if !store.snapshot.breakpoints.isEmpty {
      armControl
      Divider().frame(height: 16)
    }

    FilterToggleButton(
      label: String(localized: "All"),
      identifier: "All",
      isSelected: store.kindFilter == nil,
      color: theme?.palette.fillAccent ?? palette.fillAccent,
      isMonospaced: false,
    ) {
      store.send(.kindFilterTapped(nil))
    }
    ForEach([RuleTree.Kind.breakpoint, .mapLocal, .rewrite], id: \.self) { kind in
      FilterToggleButton(
        label: kind.appliedKind.label,
        isSelected: store.kindFilter == kind,
        color: kind.appliedKind.tint,
        isMonospaced: false,
      ) {
        store.send(.kindFilterTapped(kind))
      }
    }

    if model.isFiltering {
      Text("\(model.visibleRuleCount) of \(model.totalRuleCount)")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
  }

  private var searchAndAdd: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      LensSearchField(placeholder: "Search rules", text: $store.searchText, minWidth: 100, idealWidth: 180, maxWidth: 220)
        .pageSearch(.rules, text: $store.searchText)

      if store.canEdit {
        addControls
      }
    }
  }

  private var addControls: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Button { store.send(.newFolderTapped(parentID: nil)) } label: {
        Image(systemName: "folder.badge.plus")
          .frame(width: 18)
      }
      .buttonStyle(.lensQuiet)
      .lensTooltip("New Folder")
      .accessibilityLabel("New Folder")

      Menu {
        Button("Import Rules…", systemImage: "square.and.arrow.down") { store.send(.importTapped) }
        Button("Export Rules…", systemImage: "square.and.arrow.up") { store.send(.exportTapped(folderID: nil)) }
        Divider()
        Button("Import API Spec…", systemImage: "doc.text.magnifyingglass") { store.send(.importSpecTapped) }
      } label: {
        Image(systemName: "ellipsis")
          .frame(width: 18)
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .buttonStyle(.lensQuiet)
      .fixedSize()
      .accessibilityLabel("More")

      Button("New Rule", systemImage: "plus") { store.send(.addTapped) }
        .buttonStyle(.lensQuiet)
        .lensTooltip("New Rule", shortcut: "⇧⌘N")
    }
    .disabled(store.isSaving)
  }

  private var armControl: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Toggle(
        "Breakpoints Armed",
        isOn: $store.snapshot.isBreakpointArmed.sending(\.armToggled),
      )
      .toggleStyle(.lensSwitch)
      .controlSize(.small)
      .labelsHidden()
      .accessibilityIdentifier("breakpointArmToggle")
      Text(store.snapshot.isBreakpointArmed ? "Breakpoints armed" : "Breakpoints off")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
    .lensTooltip(store.snapshot.isBreakpointArmed
      ? "Armed — matching requests will pause"
      : "Off — traffic flows uninterrupted")
  }

  private func ruleList(_ model: RulesPageModel) -> some View {
    let rows = model.rows
    let canReorder = model.canReorder(canEdit: store.canEdit, isEditing: store.isEditing || store.isSaving)
    let spaceID = store.snapshot.spaceId
    return RuleListScrollView(
      arrangement: .init(rows: rows.map(\.item), openRuleID: store.openRuleID, reveal: store.reveal),
      offset: store.listOffsets[spaceID] ?? 0,
      onDisappear: { store.send(.listDisappeared(spaceID: spaceID, offset: $0)) },
    ) { scroller in
      VStack(spacing: AppLayout.Padding.sm) {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          rowView(row, model: model, canReorder: canReorder)
            .padding(.leading, CGFloat(row.depth) * 20)
            .overlay { insertionIndicator(for: row) }
            .modifier(RuleDropModifier(
              row: row.item,
              isEnabled: canReorder,
              target: $dropTarget,
              resolve: { location, size in
                model.dropTarget(
                  over: row,
                  next: rows.indices.contains(index + 1) ? rows[index + 1] : nil,
                  fraction: size.height > 0 ? location.y / size.height : 0.5,
                  indent: Int(max(location.x, 0) / 20),
                  moving: draggedItems,
                )
              },
              perform: drop,
              didDrop: { draggedItems = [] },
            ))
            .modifier(RuleListRow(item: row.item, reveal: store.reveal, scroller: scroller))
        }
        if canReorder, !rows.isEmpty {
          endDropZone(model)
        }
      }
      .padding(.horizontal, AppLayout.Padding.xl)
      .padding(.vertical, AppLayout.Padding.sm)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: rows.map(\.id))
    .id(spaceID)
    .overlay {
      if rows.isEmpty {
        emptyState(model)
      }
    }
    .onChange(of: store.snapshot.tree) { _, tree in
      selection = selection.filter { tree.rule($0) != nil }
      shiftRange.formIntersection(selection)
      if let anchor = selectionAnchor, tree.rule(anchor) == nil {
        selectionAnchor = nil
      }
    }
    .onChange(of: store.reveal) { _, reveal in
      if let reveal, reveal.isSelected, case let .rule(id) = reveal.row {
        clearSelection()
        toggleSelection(id)
      }
    }
  }

  @ViewBuilder
  private func rowView(
    _ row: RulesPageModel.Row,
    model: RulesPageModel,
    canReorder: Bool,
  ) -> some View {
    let tree = store.snapshot.tree
    switch row.item {
    case let .folder(folderID):
      if let folder = tree.folder(folderID) {
        RuleFolderRow(
          folder: folder,
          ruleCount: row.ruleCount,
          isAgentFolder: folderID == tree.agentFolderID,
          isExpanded: row.isExpanded,
          isHeldOpen: model.isFiltering,
          isUnderOffFolder: row.isUnderOffFolder,
          devices: store.state.devices(of: row.item),
          deviceChoices: store.deviceChoices,
          canEdit: store.canEdit && !store.isSaving,
          canSwitch: store.canSwitch && !store.isSaving,
          canChooseDevices: store.state.canChooseDevices(ofFolder: folderID),
          isRenaming: store.renamingFolderID == folderID,
          renameText: $store.renameText,
          onToggleExpanded: { store.send(.folderDisclosureTapped(folderID)) },
          isEnabled: $store[isFolderOn: folderID],
          onBeginRename: { store.send(.renameTapped(folderID)) },
          onCommitRename: { store.send(.renameCommitted(folderID)) },
          onCancelRename: { store.send(.renameCancelled) },
          onNewFolder: { store.send(.newFolderTapped(parentID: folderID)) },
          onChooseDevices: { store.send(.folderDevicesTapped(folderID)) },
          onExport: { store.send(.exportTapped(folderID: folderID)) },
          onDelete: { store.send(.deleteFolderTapped(folderID)) },
        ) {
          moveMenu(for: row.item, model: model, canReorder: canReorder)
        } deviceList: {
          if store.folderDevices?.item == row.item {
            FolderDeviceList(store: store)
          }
        }
        .onDrag {
          folderID == tree.agentFolderID ? NSItemProvider() : dragStarted(row.item, model: model)
        }
      }

    case let .rule(ruleID):
      ruleCard(ruleID, isUnderOffFolder: row.isUnderOffFolder) {
        RuleMenu(ruleID: ruleID, store: store, model: model, canReorder: canReorder)
      }
      .contextMenu {
        RuleMenu(
          ruleID: ruleID,
          store: store,
          model: model,
          canReorder: canReorder,
          selectedCount: selection.contains(ruleID) ? selection.count : nil,
          onNewFolder: { newFolderFromSelectionTapped() },
        )
      }
      .accessibilityAction(named: selection.contains(ruleID) ? "Remove from Selection" : "Add to Selection") {
        if canReorder {
          toggleSelection(ruleID)
        }
      }
      .accessibilityActions {
        if store.state.isOpen(ruleID), store.state.canDeleteRule(ruleID) {
          Button("Delete Rule") { store.send(.deleteRuleTapped(ruleID)) }
        }
      }
      .onDrag { dragStarted(row.item, model: model) }
    }
  }

  @ViewBuilder
  private func moveMenu(for item: RuleTree.Item, model: RulesPageModel, canReorder: Bool) -> some View {
    if canReorder {
      if let move = model.moveUp(item) {
        Button("Move Up") { store.send(.moveRequested(item, move)) }
      }
      if let move = model.moveDown(item) {
        Button("Move Down") { store.send(.moveRequested(item, move)) }
      }
      Menu("Move to Folder") {
        FolderMoves(item: item, store: store, model: model)
      }
      if case let .folder(id) = item, id != store.snapshot.tree.agentFolderID, !store.snapshot.tree.items(in: id).isEmpty {
        Button("Ungroup") { store.send(.ungroupTapped(id)) }
      }
    }
  }

  @ViewBuilder
  private func emptyState(_ model: RulesPageModel) -> some View {
    if model.totalRuleCount == 0, store.snapshot.tree.folderIDs.isEmpty {
      ContentUnavailableView {
        Label("No Rules", systemImage: "slider.horizontal.3")
      } description: {
        Text("Pause, mock or rewrite traffic. Rules apply from top to bottom; folders switch groups on and off.")
      } actions: {
        if store.canEdit {
          Button("New Rule", systemImage: "plus") { store.send(.addTapped) }
            .buttonStyle(.lensPrimary)
        }
      }
    } else {
      ContentUnavailableView {
        Label("No Matching Rules", systemImage: "magnifyingglass")
      } description: {
        Text(store.searchText.isEmpty ? "No rules of this kind." : "No rules match \"\(store.searchText)\".")
      } actions: {
        Button("Show All Rules") { store.send(.showAllRulesTapped) }
          .buttonStyle(.lensQuiet)
      }
    }
  }

  @ViewBuilder
  private func ruleCard(
    _ ruleID: UUID,
    isUnderOffFolder: Bool,
    @ViewBuilder menu: @escaping () -> some View,
  ) -> some View {
    let isOpen = store.state.isOpen(ruleID)
    let matchesLeft = matchesLeft(ruleID)
    RuleCard(isExpanded: isOpen, isSelected: !isOpen && selection.contains(ruleID)) {
      if isOpen {
        openEditor
          .onExitCommand(perform: escapePressed)
      } else if let summary = summary(of: ruleID, isUnderOffFolder: isUnderOffFolder) {
        RuleSummaryRow(
          title: summary.title,
          shortTitle: summary.shortTitle,
          summary: summary.text,
          fullSummary: summary.fullText,
          method: summary.method,
          status: summary.status,
          systemImage: summary.systemImage,
          isEnabled: $store[isRuleOn: ruleID],
          canEdit: summary.canEdit,
          onOpen: { ruleClicked(ruleID) },
          isAgentCreated: store.snapshot.tree.agentRuleIDs.contains(ruleID),
          matchesLeft: matchesLeft,
          devices: store.state.devices(of: .rule(ruleID)),
          deviceChoices: store.deviceChoices,
          menuItems: menu,
        )
        .disabled(store.isSaving)
      }
    }
    .opacity((isUnderOffFolder || matchesLeft == 0) && !isOpen ? 0.5 : 1)
    .ruleSwipeToDelete(
      id: ruleID,
      isEnabled: !isOpen && !store.isEditing && store.state.canDeleteRule(ruleID),
      revealedID: $revealedRuleID,
    ) {
      store.send(.deleteRuleTapped(ruleID))
    }
  }

  private func matchesLeft(_ ruleID: UUID) -> Int? {
    store.snapshot.mapLocal.first { $0.id == ruleID }.flatMap { store.snapshot.matchesLeft(for: $0) }
  }

  private struct Summary {
    var title: String
    var shortTitle: String
    var text: String
    var fullText: String
    var method: String?
    var status: Int?
    var systemImage: String
    var canEdit: Bool
  }

  private func summary(of ruleID: UUID, isUnderOffFolder: Bool) -> Summary? {
    let snapshot = store.snapshot
    let folderTitle = snapshot.tree.parent(of: .rule(ruleID)).flatMap { snapshot.tree.folder($0)?.name }
    func make(
      title: String,
      method: String?,
      status: Int? = nil,
      pattern: String?,
      mode: MatchMode,
      effect: String,
      systemImage: String,
      canEdit: Bool,
    ) -> Summary {
      let method = method.map { $0.uppercased() }
      let full = RuleMatchSummary.displayText(method, pattern, mode, readable: false)
      return Summary(
        title: title,
        shortTitle: RuleRowTitle.short(title, folderTitle: folderTitle, method: method, status: status),
        text: Self.summary("\(RuleMatchSummary.displayPatternText(pattern, mode: mode)) → \(effect)", isUnderOffFolder),
        fullText: Self.summary("\(full) → \(status.map { "\($0) · " } ?? "")\(effect)", isUnderOffFolder),
        method: method,
        status: status,
        systemImage: systemImage,
        canEdit: canEdit,
      )
    }
    if let rule = snapshot.breakpoints.first(where: { $0.id == ruleID }) {
      return make(
        title: BreakpointRuleSummary.displayName(for: rule),
        method: rule.matchMethod,
        pattern: rule.matchPattern,
        mode: rule.matchMode,
        effect: BreakpointRuleSummary.effect(rule),
        systemImage: AppliedRule.Kind.breakpoint.outlineGlyph,
        canEdit: store.canSwitch && !store.isSaving,
      )
    }
    if let rule = snapshot.mapLocal.first(where: { $0.id == ruleID }) {
      let requiresLocalFile = rule.responseSource == .localFile
      let hasLocalFile = !rule.localPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      let isLocallyAvailable = !requiresLocalFile || hasLocalFile
      let source = requiresLocalFile
        ? (hasLocalFile ? URL(fileURLWithPath: rule.localPath).lastPathComponent : String(localized: "Choose a local file"))
        : (rule.responseContentType ?? String(localized: "Inline body"))
      return make(
        title: MapLocalRuleSummary.displayName(for: rule),
        method: rule.matchMethod,
        status: rule.statusCode,
        pattern: rule.matchPattern,
        mode: rule.matchMode,
        effect: source,
        systemImage: AppliedRule.Kind.mapLocal.outlineGlyph,
        canEdit: store.canSwitch && isLocallyAvailable && !store.isSaving,
      )
    }
    if let rule = snapshot.rewrite.first(where: { $0.id == ruleID }) {
      return make(
        title: RewriteRuleSummary.displayName(for: rule),
        method: rule.matchMethod,
        pattern: rule.matchPattern,
        mode: rule.matchMode,
        effect: RewriteRuleSummary.displayAction(rule),
        systemImage: AppliedRule.Kind.rewrite.outlineGlyph,
        canEdit: store.canSwitch && !store.isSaving,
      )
    }
    return nil
  }

  @ViewBuilder
  private var openEditor: some View {
    if let editorStore = store.scope(state: \.editor, action: \.editor) {
      switch editorStore.case {
      case let .breakpoint(store):
        BreakpointEditorView(store: store).id(store.id)

      case let .mapLocal(editor):
        let ruleID = editor.draft.ruleID
        let saved = store.snapshot.mapLocal.first { $0.id == ruleID }
        MapLocalEditorView(
          store: editor,
          matchesUsed: saved.flatMap { rule in
            rule.matchLimit.map { (used: store.snapshot.matchesUsed(by: rule), limit: $0) }
          },
          onResetMatchCount: { store.send(.resetMatchCountTapped(ruleID)) },
        )
        .id(editor.id)

      case let .rewrite(store):
        RewriteEditorView(store: store).id(store.id)
      }
    }
  }

  private func escapePressed() {
    if let editor = store.editor {
      store.send(.editor(editor.closeTapped))
    }
  }

  static func summary(_ text: String, _ isUnderOffFolder: Bool) -> String {
    isUnderOffFolder ? String(localized: "\(text) · folder off") : text
  }

  private func dragStarted(_ item: RuleTree.Item, model: RulesPageModel) -> NSItemProvider {
    var items = [item]
    if case let .rule(id) = item, selection.contains(id), selection.count > 1 {
      items = model.outermost(selection.map(RuleTree.Item.rule))
    }
    draggedItems = items
    return NSItemProvider(object: RuleDragToken.token(items) as NSString)
  }

  private var drop: @MainActor @Sendable (RulesPageModel.DropTarget, String) -> Void {
    { [store] target, token in
      let items = RuleDragToken.items(token)
      guard !items.isEmpty else { return }
      store.send(.moveItemsRequested(items, folderID: target.folderID, index: target.index))
    }
  }

  private func endDropZone(_ model: RulesPageModel) -> some View {
    Color.clear
      .frame(height: 44)
      .contentShape(Rectangle())
      .overlay(alignment: .top) {
        if let dropTarget, dropTarget.row == nil {
          RuleInsertionLine().offset(y: -8)
        }
      }
      .modifier(RuleDropModifier(
        row: nil,
        isEnabled: true,
        target: $dropTarget,
        resolve: { _, _ in model.dropTargetAtEnd(moving: draggedItems) },
        perform: drop,
        didDrop: { draggedItems = [] },
      ))
  }

  @ViewBuilder
  private func insertionIndicator(for row: RulesPageModel.Row) -> some View {
    if let dropTarget, dropTarget.row == row.item {
      let gap = AppLayout.Padding.sm / 2 + 4
      switch dropTarget.position {
      case .into:
        RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous)
          .strokeBorder(Color.accentColor, lineWidth: 2)
          .padding(.leading, CGFloat(row.depth) * 20)
          .allowsHitTesting(false)

      case .before:
        RuleInsertionLine()
          .padding(.leading, CGFloat(dropTarget.depth) * 20 - 4)
          .frame(maxHeight: .infinity, alignment: .top)
          .offset(y: -gap)

      case .after:
        RuleInsertionLine()
          .padding(.leading, CGFloat(dropTarget.depth) * 20 - 4)
          .frame(maxHeight: .infinity, alignment: .bottom)
          .offset(y: gap)
      }
    }
  }

  private func ruleClicked(_ ruleID: UUID) {
    let model = store.model
    let flags = NSApp.currentEvent?.modifierFlags ?? []
    guard model.canReorder(canEdit: store.canEdit, isEditing: store.isEditing || store.isSaving) else {
      clearSelection()
      store.send(.ruleTapped(ruleID))
      return
    }
    if flags.contains(.command) {
      toggleSelection(ruleID)
    } else if flags.contains(.shift), let anchor = selectionAnchor {
      let ruleIDs = model.rows.compactMap { row -> UUID? in
        if case let .rule(id) = row.item {
          return id
        }
        return nil
      }
      if let from = ruleIDs.firstIndex(of: anchor), let to = ruleIDs.firstIndex(of: ruleID) {
        selection.subtract(shiftRange.subtracting([anchor]))
        shiftRange = Set(ruleIDs[min(from, to) ... max(from, to)])
        selection.formUnion(shiftRange)
      }
    } else {
      clearSelection()
      selectionAnchor = ruleID
      store.send(.ruleTapped(ruleID))
    }
  }

  private func toggleSelection(_ ruleID: UUID) {
    if selection.remove(ruleID) == nil {
      selection.insert(ruleID)
    }
    selectionAnchor = ruleID
    shiftRange = []
  }

  private func clearSelection() {
    selection = []
    shiftRange = []
  }

  private func newFolderFromSelectionTapped() {
    store.send(.newFolderFromSelectionTapped(Array(selection)))
    clearSelection()
  }

  #if DEBUG
  private func openCaptureEditorIfRequested() {
    let env = ProcessInfo.processInfo.environment
    guard env["LENS_FIGMA_CAPTURE"] == "1", !store.isEditing else { return }
    let snapshot = store.snapshot
    let id: UUID? =
      switch env["LENS_FIGMA_RULE_EDITOR"] {
      case "breakpoints": snapshot.breakpoints.first?.id
      case "map-local": snapshot.mapLocal.first?.id
      case "rewrite": snapshot.rewrite.first?.id
      default: nil
      }
    if let id {
      store.send(.ruleTapped(id))
    }
  }
  #endif
}

extension RuleTree.Kind {
  public var appliedKind: AppliedRule.Kind {
    switch self {
    case .breakpoint: .breakpoint
    case .mapLocal: .mapLocal
    case .rewrite: .rewrite
    }
  }
}

struct RulesDocument: FileDocument {
  static let fileExtension = "lensrules"
  static let contentType = UTType(filenameExtension: fileExtension, conformingTo: .json) ?? .json
  static var readableContentTypes: [UTType] {
    [UTType(filenameExtension: fileExtension)].compactMap(\.self) + [contentType, .json]
  }

  var data: Data

  init(data: Data) {
    self.data = data
  }

  init(configuration: ReadConfiguration) throws {
    data = configuration.file.regularFileContents ?? Data()
  }

  func fileWrapper(configuration _: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

private struct RulesToolbarLayout: Layout {
  var spacing: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
    guard subviews.count == 2 else { return .zero }
    let filters = subviews[0].sizeThatFits(.unspecified)
    let search = subviews[1].sizeThatFits(.unspecified)
    let oneRow = filters.width + spacing + search.width
    let width = proposal.width ?? oneRow
    let height = oneRow <= width ? max(filters.height, search.height) : filters.height + spacing + search.height
    return CGSize(width: width, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
    guard subviews.count == 2 else { return }
    let filters = subviews[0].sizeThatFits(.unspecified)
    let search = subviews[1].sizeThatFits(.unspecified)
    if filters.width + spacing + search.width <= bounds.width {
      subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(filters))
      subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(search))
    } else {
      subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(filters))
      subviews[1].place(
        at: CGPoint(x: bounds.maxX, y: bounds.minY + filters.height + spacing),
        anchor: .topTrailing,
        proposal: ProposedViewSize(search),
      )
    }
  }
}

private struct FolderDeviceList: View {
  @Bindable var store: StoreOf<RulesFeature>

  var body: some View {
    Color.clear
      .popover(item: $store.scope(state: \.folderDevices, action: \.folderDevices), arrowEdge: .bottom) {
        RuleDevicePickerView(store: $0)
      }
  }
}
