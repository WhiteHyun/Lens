import AppKit
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import EnvironmentsFeature
import LensDatabase
import LensFoundation
import MethodBadgeUI
import OAuthTokenFeature
import ProxyControlClient
import ProxyEngine
import SearchFieldUI
import SharedHeadersUI
import SidebarUI
import SpaceAccessClient
import SwiftUI
import TabStripUI
import ToastUI
import TooltipUI
import VariableFieldUI
import WorkspaceBannerUI
import WorkspaceChromeUI

public struct CollectionsView<Editor: View, Tabs: View>: View {
  @Bindable var store: StoreOf<CollectionsFeature>
  let showsEditor: Bool
  let requestInWindow: UUID?
  let onShowWindow: () -> Void
  let onShowCollection: (UUID) -> Void
  let editor: () -> Editor
  let tabs: () -> Tabs
  let importFile: () -> Void
  @State private var sharedHeaderRows: FieldRows<HeaderField> = .init()

  public init(
    store: StoreOf<CollectionsFeature>,
    showsEditor: Bool,
    requestInWindow: UUID? = nil,
    onShowWindow: @escaping () -> Void = {
    },
    onShowCollection: @escaping (UUID) -> Void,
    importFile: @escaping () -> Void = {
    },
    @ViewBuilder tabs: @escaping () -> Tabs = { EmptyView() },
    @ViewBuilder editor: @escaping () -> Editor,
  ) {
    self.store = store
    self.showsEditor = showsEditor
    self.requestInWindow = requestInWindow
    self.onShowWindow = onShowWindow
    self.onShowCollection = onShowCollection
    self.editor = editor
    self.tabs = tabs
    self.importFile = importFile
  }

  private var access: SpaceAccess {
    store.access
  }

  public var body: some View {
    VStack(spacing: 0) {
      WorkspaceReadOnlyBanner(access: access)
      tabs()
      if store.library.collections.isEmpty, store.draftCollection == nil, !showsEditor {
        startScreen("No Collections")
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("emptyCollectionsState")
      } else {
        ZStack {
          editor()
          if !showsEditor {
            selectionDetail
          }
        }
      }
    }
    #if DEBUG
    .task(id: store.library.requests.map(\.id)) {
        guard
          ProcessInfo.processInfo.environment["LENS_FIGMA_CAPTURE"] == "1",
          ProcessInfo.processInfo.environment["LENS_FIGMA_COLLECTION_DETAIL"] == "1",
          let request = store.library.requests.first,
          store.selection != .request(request.id)
        else { return }
        store.send(.focusSavedRequest(request.id))
      }
    #endif
  }

  private func startScreen(_ title: LocalizedStringKey) -> some View {
    CollectionsStartView(
      title: title,
      access: access,
      newRequest: { store.send(.newRequestButtonTapped) },
      pasteCurl: { pasteCurl(into: store) },
      newCollection: { store.send(.newCollectionButtonTapped) },
      importFile: importFile,
    )
  }
}

@MainActor
private func pasteCurl(into store: StoreOf<CollectionsFeature>) {
  do {
    try store.send(.curlPasted(CurlPaste.request(from: NSPasteboard.general.string(forType: .string))))
  } catch {
    ToastCenter.shared.show(error.localizedDescription, kind: .failure)
  }
}

public struct CollectionsSidebar<SearchBadge: View, EmptyAreaMenu: View>: View {
  @Bindable var store: StoreOf<CollectionsFeature>
  let acceptCapture: ((CapturedRequestDrag, UUID) -> Bool)?
  let activeRequestID: UUID?
  @State private var scrollTarget: UUID?
  let requestBeingSent: UUID?
  let keepRequest: (UUID) -> Void
  let importFile: () -> Void
  let searchBadge: SearchBadge
  let emptyAreaMenu: () -> EmptyAreaMenu
  @SharedReader(.proxyStatus) private var proxyStatus
  @State private var hoveredCollectionID: UUID?
  @FocusState private var isSearching: Bool
  @FocusState private var isListFocused: Bool
  @State private var previewCandidate: UUID?
  @State private var previewID: UUID?
  @State private var hoveringPreview = false
  @State private var springLoaded: Set<UUID> = []
  @State private var dragging: OutlineDragController = .init()

  public init(
    store: StoreOf<CollectionsFeature>,
    acceptCapture: ((CapturedRequestDrag, UUID) -> Bool)? = nil,
    activeRequestID: UUID? = nil,
    requestBeingSent: UUID? = nil,
    keepRequest: @escaping (UUID) -> Void = { _ in },
    importFile: @escaping () -> Void = {
    },
    @ViewBuilder searchBadge: () -> SearchBadge = { EmptyView() },
    @ViewBuilder emptyAreaMenu: @escaping () -> EmptyAreaMenu = { EmptyView() },
  ) {
    self.store = store
    self.acceptCapture = acceptCapture
    self.activeRequestID = activeRequestID
    self.requestBeingSent = requestBeingSent
    self.keepRequest = keepRequest
    self.importFile = importFile
    self.searchBadge = searchBadge()
    self.emptyAreaMenu = emptyAreaMenu
  }

  private var access: SpaceAccess {
    store.access
  }

  public var body: some View {
    VStack(spacing: 0) {
      listHead
      if
        let activeRequestID, !store.searchText.isEmpty, let request = store.state.request(activeRequestID),
        !store.outline.rows.contains(where: { $0.item == .request(activeRequestID) }) {
        Button { reveal(activeRequestID) } label: {
          Label(request.name, systemImage: "scope").lineLimit(1).font(.appBody)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, AppLayout.Padding.lg)
        .lensTooltip("Reveal Current Request")
        .accessibilityIdentifier("revealFilteredRequest")
      }
      ScrollViewReader { proxy in
        collectionOutline
          .task(id: scrollTarget) {
            guard let id = scrollTarget else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            proxy.scrollTo(CollectionTree.Item.request(id), anchor: .center)
            scrollTarget = nil
          }
          .task(id: store.rowToShow) { await showSelectedRow(in: proxy) }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("collectionsSidebar")
    .task(id: springLoaded.isEmpty) {
      guard !springLoaded.isEmpty else { return }
      while NSEvent.pressedMouseButtons & 1 != 0 || dragging.isDragging {
        try? await Task.sleep(for: .milliseconds(80))
        guard !Task.isCancelled else { return }
      }
      try? await Task.sleep(for: .milliseconds(250))
      if !Task.isCancelled {
        springLoaded.removeAll()
      }
    }
    .onChange(of: store.spaceId) {
      previewID = nil
      springLoaded.removeAll()
      dragging.finish()
    }
    .onChange(of: dragging.isDragging) {
      previewID = nil
      previewCandidate = nil
    }
    .onChange(of: store.alert != nil) { _, isPresented in
      if isPresented {
        dragging.moveFailed()
      }
    }
    .onChange(of: store.completedDrop) { _, id in
      if let id {
        scrollTarget = id
      }
    }
    .onChange(of: store.collectionEditor?.id) { previewID = nil }
    .onChange(of: store.searchText) { previewID = nil }
  }

  private var listHead: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      LensSearchField(
        placeholder: "Search",
        text: $store.searchText,
        idealWidth: 200,
        maxWidth: .infinity,
      )
      .pageSearch(.collections, text: $store.searchText)
      .focused($isSearching)
      .background {
        if isSearching {
          OutsideFieldClick { Task { isSearching = false } }
        }
      }
      .accessibilityIdentifier("collectionsSearch")
      .sidebarTileBadge(lift: 7) { searchBadge }

      if access != .unavailable {
        Menu {
          Button("New Request", systemImage: "plus.square") {
            store.send(.newRequestButtonTapped)
          }
          Button("Paste cURL", systemImage: "doc.on.clipboard") {
            pasteCurl(into: store)
          }
          if access.canPersistWorkspaceChanges {
            Button("New Collection", systemImage: "folder.badge.plus") {
              store.send(.newCollectionButtonTapped)
            }
            Divider()
            Button("Import Collection or Environment…", systemImage: "square.and.arrow.down", action: importFile)
          }
        } label: {
          Label("New", systemImage: "plus")
            .labelStyle(.iconOnly)
        }
        .menuStyle(.button)
        .buttonStyle(.lensQuiet)
        .menuIndicator(.hidden)
        .fixedSize()
        .lensTooltip("New")
        .accessibilityIdentifier("collectionsNewMenu")
      }
    }
    .padding(.horizontal, SidebarMetrics.edgeInset)
    .padding(.top, 7)
  }

  private func reveal(_ id: UUID) {
    store.send(.focusSavedRequest(id))
    scrollTarget = id
  }

  private func showSelectedRow(in list: ScrollViewProxy) async {
    guard let selection = store.rowToShow else { return }
    await Task.yield()
    guard !Task.isCancelled, let row = store.outline.rows.first(where: { $0.selection == selection }) else { return }
    list.scrollTo(row.id)
  }

  private func listEntered(_ rows: [CollectionsOutline.Row]) {
    guard let first = rows.first, !rows.contains(where: { $0.selection == store.selection }) else { return }
    store.send(.selectionChanged(first.selection))
  }

  private var collectionOutline: some View {
    var expanded = store.outline
    expanded.expandedCollections.formUnion(springLoaded)
    let outline = expanded
    let rows = outline.rows
    let canReorder = outline.canReorder(canEdit: access.canPersistWorkspaceChanges)
    return List(selection: $store.selection.sending(\.selectionChanged)) {
      ForEach(rows) { row in
        outlineRow(row, outline: outline, canReorder: canReorder)
          .background { CollectionTableStyle(controller: dragging) }
          .modifier(OutlineListRow(row: row, isSelected: store.selection == row.selection, controller: dragging))
          .sidebarGroup(expanded: row.isOnCard, first: row.startsGroup, last: row.closesGroup)
          .contentShape(Rectangle())
          .allowsWindowActivationEvents()
          .listRowInsets(EdgeInsets())
          .listRowSeparator(.hidden)
      }
    }
    .contextMenu(forSelectionType: CollectionsSelection.self) { items in
      if items.isEmpty {
        emptyAreaMenu()
      } else if items.count == 1, let item = items.first {
        rowMenu(item, outline: outline, canReorder: canReorder)
      }
    } primaryAction: { items in
      guard items.count == 1, let item = items.first, store.collectionEditor == nil else { return }
      switch item {
      case let .collection(id):
        if access.canPersistWorkspaceChanges {
          store.send(.renameCollectionButtonTapped(id))
        }

      case let .request(id):
        keepRequest(id)
        if access.canPersistWorkspaceChanges {
          store.send(.renameRequestButtonTapped(id))
        } else {
          store.send(.openRequestButtonTapped(id))
        }
      }
    }
    .onDeleteCommand {
      guard
        access.canPersistWorkspaceChanges, store.collectionEditor == nil,
        store.alert == nil, let selection = store.selection,
        rows.contains(where: { $0.selection == selection })
      else { return }
      switch selection {
      case let .collection(id): store.send(.deleteCollectionButtonTapped(id))
      case let .request(id): store.send(.deleteRequestButtonTapped(id))
      }
    }
    .focused($isListFocused)
    .pageList(.collections, focus: $isListFocused) { listEntered(rows) }
    .listStyle(.inset)
    .scrollContentBackground(.hidden)
    .padding(.horizontal, SidebarMetrics.edgeInset - 16)
    .scrollIndicators(.never)
    .modifier(OutlineDragging(
      controller: dragging,
      outline: .init(rows: rows, tree: outline.tree, canReorder: canReorder),
      selection: store.selection,
      moved: { [store] in store.send(.moveRequested($0, $1)) },
      opened: { [$springLoaded] in $springLoaded.wrappedValue.insert($0) },
      picture: { rowPicture($0, outline: outline) },
    ))
    .overlay {
      if rows.isEmpty, !store.searchText.isEmpty {
        ContentUnavailableView.search(text: store.searchText)
          .allowsHitTesting(false)
      }
    }
  }

  @ViewBuilder
  private func outlineRow(
    _ row: CollectionsOutline.Row,
    outline: CollectionsOutline,
    canReorder: Bool,
  ) -> some View {
    switch row.item {
    case let .collection(id):
      if let collection = store.state.collection(id) {
        collectionRow(collection, row: row, outline: outline, canReorder: canReorder)
          .modifier(CapturedRequestDropTarget {
            if !row.isExpanded, !outline.tree.items(in: id).isEmpty {
              springLoaded.insert(id)
            }
          } accept: { drag in
            acceptCapture?(drag, id) ?? false
          })
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("collectionRow-\(id.uuidString)")
          .tag(CollectionsSelection.collection(id))
      }

    case let .request(id):
      if let request = store.state.request(id) {
        requestRow(request, matchedAddress: row.matchedAddress)
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("savedRequestRow-\(id.uuidString)")
          .tag(CollectionsSelection.request(id))
      }
    }
  }

  private func collectionRow(
    _ collection: SavedRequestCollection,
    row: CollectionsOutline.Row,
    outline: CollectionsOutline,
    canReorder: Bool,
  ) -> some View {
    HStack(spacing: AppLayout.Padding.xs) {
      HStack(spacing: 0) {
        folderLabel(row) {
          if let editor = store.collectionEditor, editor.selection == row.selection, !editor.isSaving {
            nameField(editor)
          } else {
            let name = displayedName(of: collection)
            let hasPreview = !row.isExpanded && row.requestCount > 0 && !outline.isFiltering
            folderName(collection, row: row)
              .lensTooltip(verbatim: hasPreview ? "" : name)
          }
        }
        .contentShape(Rectangle())
        .onHover { updatePreviewCandidate(collection.id, hovering: $0) }

        Button { store.send(.disclosureButtonTapped(collection.id)) } label: {
          SidebarDisclosure(expanded: row.isExpanded)
        }
        .buttonStyle(.plain)
        .background { OutlineButtonMark() }
        .disabled(outline.isFiltering)
        .accessibilityLabel(row.isExpanded ? "Collapse \(collection.name)" : "Expand \(collection.name)")
      }

      Spacer(minLength: 0)
        .frame(maxHeight: .infinity)
        .layoutPriority(-1)
        .contentShape(Rectangle())
        .onHover { updatePreviewCandidate(collection.id, hovering: $0) }
      if let activeRequestID = requestHidden(in: row, outline: outline) {
        SidebarRevealButton { reveal(activeRequestID) }
          .background { OutlineButtonMark() }
          .accessibilityLabel("Reveal Current Request")
          .lensTooltip("Reveal Current Request")
          .accessibilityIdentifier("revealActiveRequest")
      }
      if access.canPersistWorkspaceChanges, store.collectionEditor?.selection != row.selection {
        let showsMenu = hoveredCollectionID == collection.id || store.selection == .collection(collection.id)
        Menu {
          collectionMenu(collection, outline: outline, canReorder: canReorder)
        } label: {
          Image(systemName: "ellipsis")
            .foregroundStyle(.secondary)
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .background {
          if showsMenu {
            OutlineButtonMark()
          }
        }
        .accessibilityLabel("Actions for \(collection.name)")
        .opacity(showsMenu ? 1 : 0)
      }
      folderCount(row)
    }
    .sidebarRowContent()
    .onHover { isInside in
      if isInside {
        hoveredCollectionID = collection.id
      } else if hoveredCollectionID == collection.id {
        hoveredCollectionID = nil
      }
    }
    .task(id: previewCandidate == collection.id && !row.isExpanded && row.requestCount > 0) {
      guard previewCandidate == collection.id, !row.isExpanded, row.requestCount > 0 else { return }
      try? await Task.sleep(for: .milliseconds(500))
      guard
        !Task.isCancelled, previewID == nil, store.collectionEditor == nil,
        NSEvent.pressedMouseButtons == 0, NSApp.isActive, NSApp.keyWindow?.firstResponder is NSText == false,
        !outline.isFiltering, store.alert == nil
      else { return }
      previewID = collection.id
    }
    .popover(isPresented: Binding(
      get: { previewID == collection.id },
      set: {
        if !$0, previewID == collection.id {
          previewID = nil; hoveringPreview = false
        }
      },
    ), arrowEdge: .leading) {
      folderPreview(collection, outline: outline)
        .onHover { hoveringPreview = $0 }
        .task(id: hoveringPreview || hoveredCollectionID == collection.id) {
          guard !hoveringPreview, hoveredCollectionID != collection.id else { return }
          try? await Task.sleep(for: .milliseconds(300))
          if !Task.isCancelled, previewID == collection.id {
            previewID = nil
          }
        }
    }
  }

  private func folderLabel(_ row: CollectionsOutline.Row, @ViewBuilder name: () -> some View) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: "folder")
        .font(.system(size: 12))
        .foregroundStyle(SidebarInk.row)
        .frame(width: SidebarMetrics.markWidth)
      name()
    }
    .font(.system(size: 13, weight: row.depth == 0 ? .semibold : .medium))
  }

  private func folderName(_ collection: SavedRequestCollection, row: CollectionsOutline.Row) -> some View {
    SidebarTitle(displayedName(of: collection))
      .foregroundStyle(store.selection == row.selection ? SidebarInk.selected : SidebarInk.title)
  }

  private func folderCount(_ row: CollectionsOutline.Row) -> some View {
    Text("\(row.requestCount)").font(.appCaption).foregroundStyle(SidebarInk.quiet).monospacedDigit()
      .fixedSize()
  }

  private func requestHidden(in row: CollectionsOutline.Row, outline: CollectionsOutline) -> UUID? {
    guard
      let activeRequestID, !row.isExpanded,
      let folder = outline.collapsedAncestor(of: activeRequestID), row.item == .collection(folder)
    else { return nil }
    return activeRequestID
  }

  @ViewBuilder
  private func rowPicture(_ row: CollectionsOutline.Row, outline: CollectionsOutline) -> some View {
    switch row.item {
    case let .collection(id):
      if let collection = store.state.collection(id) {
        HStack(spacing: AppLayout.Padding.xs) {
          HStack(spacing: 0) {
            folderLabel(row) { folderName(collection, row: row) }
            SidebarDisclosure(expanded: row.isExpanded)
          }
          Spacer(minLength: 0)
          if requestHidden(in: row, outline: outline) != nil {
            SidebarRevealButton {
            }
          }
          if access.canPersistWorkspaceChanges {
            Image(systemName: "ellipsis")
              .foregroundStyle(.secondary)
              .frame(width: 20, height: 20)
              .opacity(store.selection == row.selection ? 1 : 0)
          }
          folderCount(row)
        }
        .sidebarRowContent()
      }

    case let .request(id):
      if let request = store.state.request(id) {
        requestLabel(request) { SidebarTitle(request.outlineName) }
      }
    }
  }

  private func updatePreviewCandidate(_ id: UUID, hovering: Bool) {
    if hovering {
      previewCandidate = id
    } else if previewCandidate == id {
      previewCandidate = nil
    }
  }

  private func folderPreview(_ folder: SavedRequestCollection, outline: CollectionsOutline) -> some View {
    let ids = outline.tree.requestIDs(in: folder.id)
    return VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
      Text(folder.name).font(.appHeadline).lineLimit(1)
        .padding(.horizontal, AppLayout.Padding.sm)
      Divider()
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(ids, id: \.self) { id in
            if let request = store.state.request(id) {
              Button {
                previewID = nil
                hoveringPreview = false
                reveal(id)
              } label: {
                HStack(spacing: AppLayout.Padding.sm) {
                  MethodBadge(method: request.method)
                  Text(request.outlineName).font(.appBody).lineLimit(1).truncationMode(.middle)
                  Spacer(minLength: 0)
                  if request.collectionId != folder.id, let parent = outline.tree.collection(request.collectionId) {
                    Text(parent.name).font(.appCaption).foregroundStyle(.secondary).lineLimit(1)
                  }
                }
                .padding(.horizontal, AppLayout.Padding.sm)
                .frame(height: 30)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .hoverHighlight()
              .accessibilityIdentifier("previewRequest-\(id)")
            }
          }
        }
      }
      .frame(height: CGFloat(min(ids.count, 8)) * 30)
    }
    .padding(AppLayout.Padding.sm)
    .frame(width: 282)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("folderPreview")
  }

  private func displayedName(of collection: SavedRequestCollection) -> String {
    guard let editor = store.collectionEditor, editor.selection == .collection(collection.id) else { return collection.name }
    return editor.name
  }

  @ViewBuilder
  private func rowMenu(
    _ item: CollectionsSelection,
    outline: CollectionsOutline,
    canReorder: Bool,
  ) -> some View {
    switch item {
    case let .collection(id):
      if
        access.canPersistWorkspaceChanges, store.collectionEditor?.selection != item,
        let collection = store.state.library.collections.first(where: { $0.id == id }) {
        collectionMenu(collection, outline: outline, canReorder: canReorder)
      }

    case let .request(id):
      if let request = store.state.request(id) {
        requestMenu(request, outline: outline, canReorder: canReorder)
      }
    }
  }

  private func nameField(_ editor: CollectionEditor) -> some View {
    OutlineNameField(editor: editor) { name in
      store.send(.collectionNameCommitted(id: editor.id, name: name))
    } onCancel: {
      store.send(.collectionNameCancelled(id: editor.id))
    }
  }

  @ViewBuilder
  private func collectionMenu(
    _ collection: SavedRequestCollection,
    outline: CollectionsOutline,
    canReorder: Bool,
  ) -> some View {
    Button("New Request") { store.send(.newRequestInsideButtonTapped(collection.id)) }
    Button("New Collection Inside") { store.send(.newCollectionInsideButtonTapped(collection.id)) }
    Button("Rename") { store.send(.renameCollectionButtonTapped(collection.id)) }
    moveMenu(for: .collection(collection.id), outline: outline, canReorder: canReorder)
    Divider()
    Button("Delete", role: .destructive) { store.send(.deleteCollectionButtonTapped(collection.id)) }
  }

  private func requestRow(_ request: SavedRequestSummary, matchedAddress: String?) -> some View {
    requestLabel(request) {
      if let editor = store.collectionEditor, editor.selection == .request(request.id) {
        if editor.isSaving {
          SidebarTitle(editor.name)
        } else {
          nameField(editor)
        }
      } else if let matchedAddress {
        MatchedRequestName(name: request.outlineName, address: matchedAddress)
          .lensTooltip(verbatim: "\(request.outlineName)\n\(matchedAddress)")
      } else {
        SidebarTitle(request.outlineName)
          .lensTooltip(verbatim: request.outlineName)
      }
    }
  }

  private func requestLabel(_ request: SavedRequestSummary, @ViewBuilder name: () -> some View) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      MethodBadge(method: request.method)
      name()
    }
    .font(.system(size: 13))
    .foregroundStyle(store.selection == .request(request.id) ? SidebarInk.selected : SidebarInk.row)
    .sidebarRowContent()
  }

  @ViewBuilder
  private func requestMenu(
    _ request: SavedRequestSummary,
    outline: CollectionsOutline,
    canReorder: Bool,
  ) -> some View {
    if access != .unavailable {
      Button("Keep Open") { keepRequest(request.id); store.send(.openRequestButtonTapped(request.id)) }
      Button("Open in New Window") { store.send(.openInNewWindowButtonTapped(request.id)) }
        .disabled(requestBeingSent == request.id)
      Button(proxyStatus == .running ? "Send" : "Start Proxy and Send") { sendButtonTapped(request.id) }
        .disabled(store.sendingRequestID == request.id || proxyStatus == .starting)
      Button("Copy as cURL") { store.send(.copyAsCURLButtonTapped(request.id)) }
        .disabled(!RepeatableRequest.hasAddress(request.urlString))
    }
    if access.canPersistWorkspaceChanges {
      if store.collectionEditor?.selection != .request(request.id) {
        Button("Rename") { store.send(.renameRequestButtonTapped(request.id)) }
      }
      Button(String(localized: "collection.duplicate", defaultValue: "Duplicate")) {
        store.send(.duplicateRequest(request.id))
      }
      moveMenu(for: .request(request.id), outline: outline, canReorder: canReorder)
      Divider()
      Button("Delete", role: .destructive) { store.send(.deleteRequestButtonTapped(request.id)) }
    }
  }

  private func sendButtonTapped(_ id: UUID) {
    store.send(proxyStatus == .running ? .sendButtonTapped(id) : .startProxyAndSendButtonTapped(id))
  }

  @ViewBuilder
  private func moveMenu(for item: CollectionTree.Item, outline: CollectionsOutline, canReorder: Bool) -> some View {
    if canReorder {
      if let move = outline.moveUp(item) {
        Button("Move Up") { apply(move, to: item) }
      }
      if let move = outline.moveDown(item) {
        Button("Move Down") { apply(move, to: item) }
      }
      Menu("Move to Collection") {
        if case .collection = item, outline.tree.parent(of: item) != nil, let move = outline.move(item, into: nil) {
          Button("Top Level") { apply(move, to: item) }
        }
        ForEach(collectionChoices(excluding: item, in: outline.tree), id: \.id) { choice in
          if let move = outline.move(item, into: choice.id) {
            Button(choice.title) { apply(move, to: item) }
          }
        }
      }
    }
  }

  private struct CollectionChoice {
    var id: UUID
    var title: String
  }

  private func collectionChoices(excluding item: CollectionTree.Item, in tree: CollectionTree) -> [CollectionChoice] {
    var choices = [CollectionChoice]()
    func visit(_ parent: UUID?, depth: Int) {
      for case let .collection(id) in tree.items(in: parent) {
        if case let .collection(moving) = item, tree.collection(id, isInside: moving) {
          continue
        }
        let name = tree.collection(id)?.name ?? String(localized: "Collection")
        choices.append(CollectionChoice(id: id, title: String(repeating: "   ", count: depth) + name))
        visit(id, depth: depth + 1)
      }
    }
    visit(nil, depth: 0)
    return choices.filter { tree.parent(of: item) != $0.id }
  }

  private func apply(_ move: CollectionsOutline.Move, to item: CollectionTree.Item) {
    store.send(.moveRequested(item, move))
  }
}

extension CollectionsView {
  @ViewBuilder
  private var selectionDetail: some View {
    if case let .request(id) = store.selection, let request = store.state.request(id) {
      SavedRequestNote(request: request, onShowWindow: requestInWindow == id ? onShowWindow : nil)
        .templateVariables(store.library.templateVariables)
    } else if
      let id = store.selectedCollectionID,
      let collection = store.state.collection(id) {
      ScrollView {
        VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
          HStack(alignment: .firstTextBaseline, spacing: AppLayout.Padding.sm) {
            Label(collection.name, systemImage: "folder")
              .font(.title2.weight(.semibold))
            Spacer(minLength: AppLayout.Padding.sm)
            EnvironmentMenuButton(store: store.scope(state: \.environments, action: \.environments))
              .environmentMenu(store.scope(state: \.environments, action: \.environments))
              .layoutPriority(1)
          }
          let count = store.tree.requestIDs(in: id).count
          Text(count == 1 ? "\(String(count)) saved request" : "\(String(count)) saved requests")
            .foregroundStyle(.secondary)
          if access.canPersistWorkspaceChanges {
            HStack {
              Button("New Request", systemImage: "plus") { store.send(.newRequestButtonTapped) }
                .buttonStyle(.lensPrimary)
              Button("New Collection Inside") {
                store.send(.newCollectionInsideButtonTapped(collection.id))
              }
              .buttonStyle(.lensQuiet)
            }
          }
          if store.headersCollectionID == id {
            VStack(alignment: .leading, spacing: 0) {
              LensTabStrip(
                items: CollectionDetailTab.allCases,
                selection: $store.detailTab,
                title: \.title,
                identifierPrefix: "collectionTab",
              ) { store.state.badge(of: $0) }
            }
            switch store.detailTab {
            case .auth:
              authSetting(of: collection)
                .templateVariables(store.library.templateVariables)

            case .headers:
              sharedHeaders(of: collection)
                .templateVariables(store.library.templateVariables)

            case .refresh:
              refreshRequest(of: collection)
            }
          }
        }
        .padding(AppLayout.Padding.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollBounceBehavior(.basedOnSize)
      .modifier(SharedHeaderRowsSource(store: store, rows: sharedHeaderRows))
    } else {
      startScreen("Select a Request")
    }
  }
}

extension CollectionDetailTab {
  fileprivate var title: String {
    switch self {
    case .auth: String(localized: "Auth")
    case .headers: String(localized: "Headers")
    case .refresh: String(localized: "Refresh Request")
    }
  }
}

extension CollectionsView {
  private func authSetting(of collection: SavedRequestCollection) -> some View {
    let above = store.state.inheritedAuth(aboveCollection: collection.id)
    let own = store.authDraft.auth
    return VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text("Every request in this collection is sent with this, unless a collection inside it or the request has its own.")
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      RequestAuthEditor(
        draft: $store.authDraft,
        inherited: above.map {
          AuthSource(
            kind: RequestAuthDraft($0.auth).kind,
            collectionID: $0.collectionID,
            collectionName: store.state.collection($0.collectionID)?.name ?? "",
          )
        },
        canEdit: access.canPersistWorkspaceChanges,
        onShowCollection: onShowCollection,
      ) {
        if let setting = store.state.oauth2(ofCollection: collection.id) {
          OAuthTokenView(
            store: store.scope(state: \.oauthToken, action: \.oauthToken),
            setting: setting,
            spaceID: collection.spaceId,
          )
        }
      }
      if let own, own != RequestAuth.none, own.isComplete, store.authDraft.reservedHeaderName == nil {
        let count = store.state.requestCount(withAuthOf: collection.id)
        Text(
          count == 1
            ? String(localized: "Sent with \(String(count)) request")
            : String(localized: "Sent with \(String(count)) requests")
        )
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("collectionAuthRequestCount")
      }
    }
    .frame(maxWidth: 560, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("collectionAuth")
  }

  private func authSource(_ effective: EffectiveAuth) -> AuthSource {
    AuthSource(
      effective,
      collectionName: effective.collectionID.flatMap { store.state.collection($0)?.name } ?? "",
    )
  }
}

extension CollectionsView {
  private func sharedHeaders(of collection: SavedRequestCollection) -> some View {
    let canEdit = access.canPersistWorkspaceChanges
    let auth = store.state.effectiveAuth(inCollection: collection.id)
    let above = store.tree.parent(of: .collection(collection.id)).map {
      inheritedRows(inCollection: $0, overriddenBy: store.headerList.map(\.name), auth: auth)
    } ?? []
    return VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text("Every request in this collection is sent with these, unless it names the same header itself.")
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      if let auth, let header = auth.header {
        AuthHeaderRow(
          name: header.name,
          value: header.value,
          source: authSource(auth),
          onShowCollection: onShowCollection,
        )
        .padding(.top, AppLayout.Padding.xs)
      }
      if !above.isEmpty {
        InheritedHeaderRows(rows: above, onShowCollection: onShowCollection)
          .padding(.vertical, AppLayout.Padding.xs)
      }
      if canEdit {
        SharedHeaderRows(store: store, rows: sharedHeaderRows)
        Button {
          sharedHeaderRows.add()
        } label: {
          Label("Add Header", systemImage: "plus")
            .font(.appCaption)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .accessibilityIdentifier("collectionAddHeader")
      } else {
        ForEach(store.headerRows) { header in
          HStack(alignment: .firstTextBaseline, spacing: AppLayout.Padding.sm) {
            Text(VariableHighlight.text(header.name, variables: store.library.templateVariables))
              .fontWeight(.medium)
            Text(VariableHighlight.text(header.value, variables: store.library.templateVariables))
              .foregroundStyle(.secondary).truncationMode(.middle)
          }
          .font(.appMono)
          .lineLimit(1)
        }
        if store.headerRows.isEmpty, above.isEmpty, auth?.header == nil {
          Text("No shared headers").font(.appCaption).foregroundStyle(.secondary)
        }
      }
      if !store.headerList.isEmpty {
        let count = store.tree.requestIDs(in: collection.id).count
        Text(
          count == 1
            ? String(localized: "Sent with \(String(count)) request")
            : String(localized: "Sent with \(String(count)) requests")
        )
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("collectionHeadersRequestCount")
      }
    }
    .frame(maxWidth: 560, alignment: .leading)
  }

  private func refreshRequest(of collection: SavedRequestCollection) -> some View {
    let own = store.refreshPick
    let above = own == nil ? refreshRow(forRequest: nil, inCollection: collection.id) : nil
    return VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text("When a request in this collection gets a 401, Lens sends this request, then sends the first one again.")
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      if access.canPersistWorkspaceChanges {
        Picker("Refresh Request", selection: $store.refreshPick.sending(\.refreshRequestPicked)) {
          RefreshChoices(groups: store.refreshChoices)
        }
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier("collectionRefreshRequest")
      } else if let own, let request = store.state.request(own) {
        Text(verbatim: request.name)
          .font(.appBody)
      } else if above == nil {
        Text("No refresh request").font(.appCaption).foregroundStyle(.secondary)
      }
      if let above {
        InheritedRefreshRow(row: above, onShowCollection: onShowCollection)
      }
      if let own {
        noRulesWarning(for: own)
          .accessibilityIdentifier("collectionRefreshNoRules")
        loginRequest
          .padding(.top, AppLayout.Padding.md)
      }
    }
    .frame(maxWidth: 560, alignment: .leading)
  }

  @ViewBuilder
  private var loginRequest: some View {
    let login = store.loginPick
    if access.canPersistWorkspaceChanges || login != nil {
      VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
        Text(
          "If that brings no new value, as when the refresh token has expired, Lens sends this request too. Pick the one that logs in."
        )
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        if access.canPersistWorkspaceChanges {
          Picker("Login Request", selection: $store.loginPick.sending(\.loginRequestPicked)) {
            RefreshChoices(groups: store.loginChoices)
          }
          .labelsHidden()
          .fixedSize()
          .accessibilityIdentifier("collectionLoginRequest")
        } else if let login, let request = store.state.request(login) {
          Text(verbatim: request.name)
            .font(.appBody)
        }
        if let login {
          noRulesWarning(for: login)
            .accessibilityIdentifier("collectionLoginNoRules")
        }
      }
    }
  }

  @ViewBuilder
  private func noRulesWarning(for requestID: UUID) -> some View {
    if !store.library.requestsWithCaptures.contains(requestID) {
      Text("This request has no Save from Response rules, so sending it changes nothing.")
        .font(.appCaption)
        .foregroundStyle(Color.lensTextWarning)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func refreshRow(forRequest requestID: UUID?, inCollection collectionID: UUID) -> InheritedRefresh? {
    guard
      let target = store.state.refresh(forRequest: requestID, inCollection: collectionID),
      let request = store.state.request(target.requestID)
    else { return nil }
    return InheritedRefresh(
      requestName: request.name,
      loginName: target.loginID.flatMap { store.state.request($0)?.name },
      collectionID: target.collectionID,
      collectionName: store.state.collection(target.collectionID)?.name ?? "",
    )
  }

  private func inheritedRows(
    inCollection collectionID: UUID,
    overriddenBy names: [String],
    auth: EffectiveAuth?,
  ) -> [InheritedHeaderRow] {
    store.state.inheritedHeaders(inCollection: collectionID).enumerated().map { index, header in
      InheritedHeaderRow(
        id: index,
        name: header.name,
        value: header.value,
        collectionID: header.collectionID,
        collectionName: store.state.collection(header.collectionID)?.name ?? "",
        isOverridden: SharedHeaders.isOverridden(header.name, by: names),
        isReplacedByAuth: auth?.replaces(header: header.name) ?? false,
      )
    }
  }
}

private struct CollectionTableStyle: NSViewRepresentable {
  let controller: OutlineDragController

  final class Probe: NSView {
    weak var controller: OutlineDragController?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      var ancestor = superview
      while let view = ancestor {
        if let table = view as? NSTableView {
          table.selectionHighlightStyle = .none
          controller?.table = table
          return
        }
        ancestor = view.superview
      }
    }
  }

  func makeNSView(context _: Context) -> Probe {
    let probe = Probe()
    probe.controller = controller
    return probe
  }

  func updateNSView(_: Probe, context _: Context) {
  }
}

public struct OutlineNameField: View {
  @State private var finished = false
  private let savesWhenGone: Bool
  let isRequest: Bool
  let onCommit: (String) -> Void
  let onCancel: () -> Void

  @State private var name: String
  @State private var composed: String?
  @FocusState private var isFocused: Bool

  init(editor: CollectionEditor, onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
    savesWhenGone = false
    isRequest = editor.mode == .renameRequest
    self.onCommit = onCommit
    self.onCancel = onCancel
    _name = State(initialValue: editor.name)
  }

  public init(requestName: String, onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
    savesWhenGone = true
    isRequest = true
    self.onCommit = onCommit
    self.onCancel = onCancel
    _name = State(initialValue: requestName)
  }

  private func finish(cancel: Bool = false) {
    guard !finished else { return }
    finished = true
    if cancel {
      onCancel()
    } else {
      onCommit(composed ?? name)
    }
  }

  public var body: some View {
    TextField(isRequest ? "Request Name" : "Untitled Collection", text: $name)
      .textFieldStyle(.roundedBorder)
      .focused($isFocused)
      .onSubmit { finish() }
      .onKeyPress(.escape) {
        finish(cancel: true)
        return .handled
      }
      .onChange(of: isFocused) { _, focused in
        if !focused {
          finish()
        }
      }
      .task {
        await Task.yield()
        guard !Task.isCancelled else { return }
        isFocused = true
      }
      .background { OutsideFieldClick { finish() } }
      .background { ComposedName { composed = $0 } }
      .onDisappear {
        if savesWhenGone {
          finish()
        }
      }
      .accessibilityIdentifier(isRequest ? "savedRequestNameField" : "collectionNameField")
  }
}

private struct ComposedName: NSViewRepresentable {
  let changed: (String?) -> Void

  final class Listener: NSView {
    var changed: ((String?) -> Void)?

    override init(frame: NSRect) {
      super.init(frame: frame)
      let name = NSText.didChangeNotification
      NotificationCenter.default.addObserver(self, selector: #selector(textChanged), name: name, object: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    @objc
    private func textChanged(_ notification: Notification) {
      guard
        let window, let editor = notification.object as? NSTextView,
        editor.isFieldEditor, editor.window === window
      else { return }
      changed?(editor.hasMarkedText() ? editor.string : nil)
    }
  }

  func makeNSView(context _: Context) -> Listener {
    Listener()
  }

  func updateNSView(_ view: Listener, context _: Context) {
    view.changed = changed
  }
}

private struct OutsideFieldClick: NSViewRepresentable {
  let clicked: () -> Void

  final class Anchor: NSView {
    var clicked: (() -> Void)?
    private var monitor: Any?

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stop()
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
        guard
          let self, let window, event.window === window,
          !bounds.contains(convert(event.locationInWindow, from: nil))
        else { return event }
        clicked?()
        return event
      }
    }

    func stop() {
      if let monitor {
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
      }
    }

    isolated deinit {
      stop()
    }
  }

  func makeNSView(context _: Context) -> Anchor {
    Anchor()
  }

  func updateNSView(_ anchor: Anchor, context _: Context) {
    anchor.clicked = clicked
  }

  static func dismantleNSView(_ anchor: Anchor, coordinator _: ()) {
    anchor.stop()
    anchor.clicked = nil
  }
}

private struct OutlineListRow: ViewModifier {
  let row: CollectionsOutline.Row
  let isSelected: Bool
  let controller: OutlineDragController

  func body(content: Content) -> some View {
    content.sidebarRow(
      depth: row.depth,
      selected: isSelected,
      alone: !row.isOnCard,
      pressed: controller.pressed == row.item,
    )
  }
}

private struct OutlineDragging<Picture: View>: ViewModifier {
  let controller: OutlineDragController
  let outline: OutlineDragController.Outline
  let selection: CollectionsSelection?
  let moved: (CollectionTree.Item, CollectionsOutline.Move) -> Void
  let opened: (UUID) -> Void
  @ViewBuilder let picture: (CollectionsOutline.Row) -> Picture

  func body(content: Content) -> some View {
    content
      .opacity(controller.isDragging ? 0 : 1)
      .overlay { OutlineDragScene(controller: controller, selection: selection, content: picture) }
      .overlay {
        OutlineGrip(controller: controller, outline: outline, moved: moved, opened: opened)
          .accessibilityHidden(true)
      }
      .onChange(of: outline.rows) { controller.outlineChanged(outline) }
      .onChange(of: outline.canReorder) { controller.outlineChanged(outline) }
  }
}

private struct CapturedRequestDropTarget: ViewModifier {
  let open: () -> Void
  let accept: (CapturedRequestDrag) -> Bool
  @State private var isTargeted = false

  func body(content: Content) -> some View {
    content
      .dropDestination(for: CapturedRequestDrag.self) { drags, _ in
        guard drags.count == 1, let drag = drags.first else { return false }
        return accept(drag)
      } isTargeted: { isTargeted = $0 }
      .background {
        if isTargeted {
          RoundedRectangle(cornerRadius: SidebarMetrics.rowRadius, style: .continuous).fill(SidebarFill.hovered)
        }
      }
      .task(id: isTargeted) {
        guard isTargeted else { return }
        try? await Task.sleep(for: .milliseconds(500))
        if !Task.isCancelled {
          open()
        }
      }
  }
}

private struct RefreshChoices: View {
  let groups: [CollectionsFeature.RefreshChoiceGroup]

  var body: some View {
    Text("None").tag(UUID?.none)
    ForEach(groups) { group in
      Section(group.title) {
        ForEach(group.requests) { request in
          Text(verbatim: request.name).tag(UUID?.some(request.id))
        }
      }
    }
  }
}
