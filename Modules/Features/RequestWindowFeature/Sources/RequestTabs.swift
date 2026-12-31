import ComposableArchitecture
import Foundation
import LensFoundation

@Reducer
public struct RequestTab {
  @ObservableState
  public struct State: Identifiable, Equatable {
    public let id: UUID
    public var editor: RequestEditor.State
    public var isPreview: Bool
    public var history: RequestHistory = .init()
    var isReopening = false

    init(id: UUID? = nil, editor: RequestEditor.State, preview: Bool) {
      self.id = id ?? editor.id
      self.editor = editor
      isPreview = preview
    }

    var closed: Self {
      var tab = self
      tab.editor = editor.leavingItsPlace
      tab.editor.alert = nil
      if let result = tab.editor.lastSend, result.transactionID == history.entries.last?.id {
        tab.history.record(result, editor: tab.editor, environment: nil)
      }
      return tab
    }

    func renewed() -> Self {
      @Dependency(\.uuid) var uuid
      var tab = Self(id: uuid(), editor: editor, preview: isPreview)
      tab.history = history
      tab.isReopening = isReopening
      return tab
    }

    public var title: String {
      editor.title
    }
  }

  public enum Action: Equatable {
    case editor(RequestEditor.Action)
    case history(RequestHistory.Action)
  }

  public var body: some ReducerOf<Self> {
    Scope(state: \.editor, action: \.editor) { RequestEditor() }
    Reduce { state, action in
      if case let .history(change) = action {
        state.history.apply(change)
      }
      if state.isPreview, state.editor.hasUnsavedChanges || state.editor.isBusy || state.editor.lastSend != nil {
        state.isPreview = false
      }
      return .none
    }
  }
}

extension RequestEditor.State {
  public var title: String {
    if !requestName.isEmpty {
      return requestName
    }
    return urlString == "https://" || urlString.isEmpty ? String(localized: "Untitled Request") : defaultName
  }

  public var isBusy: Bool {
    isSaving || canCancelSend
  }

  public var canCancelSend: Bool {
    isSending || isStartingProxy
  }

  public var needsConfirmation: Bool {
    hasUnsavedChanges || (source == .new && (urlString != "https://" || !requestName.isEmpty || hasBody || !headers.isEmpty))
  }
}

extension RequestWindowFeature.State {
  public func tab(for requestID: UUID) -> RequestTab.State? {
    tabs.first { $0.editor.id == requestID }
  }

  public var activeTab: RequestTab.State? {
    activeTabID.flatMap { tabs[id: $0] }
  }

  public func isTabBusy(_ id: UUID) -> Bool {
    tabs[id: id]?.editor.isBusy == true || id == savingTabID
  }

  public func isTabSaving(_ id: UUID) -> Bool {
    tabs[id: id]?.editor.isSaving == true || id == savingTabID
  }

  public mutating func noteCollections(_ collection: (UUID) -> UUID?) {
    for tab in tabs {
      guard let id = tab.editor.newCollection(collection) else { continue }
      tabs[id: tab.id]?.editor.savedRequestCollectionId = id
    }
    closedTabs.noteCollections(collection, in: activeSpaceId)
  }

  mutating func showTab(_ next: RequestEditor.State) {
    if let existing = tab(for: next.id) {
      activeTabID = existing.id
      return
    }
    let preview = next.isEditingSavedRequest && next.id != keepOnOpen
    keepOnOpen = nil
    let tab = distinct(RequestTab.State(editor: next, preview: preview))
    if preview, let index = tabs.firstIndex(where: \.isPreview) {
      let removed = tabs.remove(at: index)
      recentTabIDs.removeAll { $0 == removed.id }
      tabs.insert(tab, at: index)
      if variablesTabID == removed.id {
        variablesTabID = tab.id
      }
    } else {
      tabs.append(tab)
    }
    activeTabID = tab.id
  }

  func distinct(_ tab: RequestTab.State) -> RequestTab.State {
    tabs[id: tab.id] == nil ? tab : tab.renewed()
  }

  mutating func removeTab(_ id: UUID, showsPrevious: Bool) {
    guard tabs.remove(id: id) != nil else { return }
    if id == variablesTabID {
      if variables.isPresented, let shown = activeTabID, shown != id {
        variablesTabID = shown
      } else {
        variables.closeRows()
      }
    }
    recentTabIDs.removeAll { $0 == id }
    if activeTabID == id {
      activeTabID = showsPrevious ? recentTabIDs.first : nil
      pendingChange = nil
    }
  }
}
