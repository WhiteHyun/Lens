import ComposableArchitecture
import EnvironmentsFeature
import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SpaceAccessClient
import SQLiteData

@Reducer
public struct RequestWindowFeature {
  @ObservableState
  public struct State: Equatable {
    private var standalone: RequestEditor.State?
    fileprivate var replacedSend: UUID?
    public var tabs: IdentifiedArrayOf<RequestTab.State> = []
    public var activeTabID: UUID? {
      didSet {
        guard let id = activeTabID, id != oldValue else { return }
        recentTabIDs.removeAll { $0 == id }
        recentTabIDs.insert(id, at: 0)
      }
    }

    var recentTabIDs: [UUID] = []
    public var switcherIDs: [UUID] {
      Array(recentTabIDs.prefix(5))
    }

    var closedTabs: ClosedRequestTabs = .init()

    var keepOnOpen: UUID?
    public var savingTabID: UUID?
    var savingSnapshot: RepeatableRequest?

    public var editor: RequestEditor.State? {
      get { activeTab?.editor ?? standalone }
      set {
        if let id = activeTabID {
          if let newValue {
            tabs[id: id]?.editor = newValue
          } else {
            removeTab(id, showsPrevious: false)
          }
        } else {
          if standalone != nil, newValue == nil {
            variables.closeRows()
          }
          standalone = newValue
        }
      }
    }

    fileprivate var opened: OpenedRequest? {
      get { editor.map(OpenedRequest.init) }
      set { editor = newValue?.editor }
    }

    public mutating func applyRename(id: UUID, name: String, spaceId: UUID) {
      if let tab = tab(for: id) {
        tabs[id: tab.id]?.editor.applyRename(id: id, name: name, spaceId: spaceId)
      } else {
        standalone?.applyRename(id: id, name: name, spaceId: spaceId)
      }
    }

    public var pendingChange: PendingChange?
    @Presents public var alert: AlertState<Alert>?
    public var isAsking: Bool {
      pendingChange != nil || alert != nil
    }

    public var activeSpaceId: UUID?
    public var access: SpaceAccess = .personal
    public var isAwaitingSaveRequest = false
    public var variables = VariablesEditor.State()
    var variablesTabID: UUID?
    public var environments = EnvironmentMenu.State()
    public var saveLocationID: UUID?

    public init() {
    }

    public mutating func takeVariable(typedIn tabID: UUID, of place: Self) -> Bool {
      guard place.variablesTabID == tabID, let draft = place.variables.draft, draft.isTouched else { return true }
      guard variables.canOpenRow, variables.spaceId == place.variables.spaceId else { return false }
      variables.draft = draft
      return true
    }

    public mutating func keepVariable() {
      variablesTabID = nil
    }
  }

  public enum PendingChange: Equatable {
    case open(RequestEditor.State)
    case close
    case closeTabs([UUID], returnsToList: Bool)
  }

  public enum Alert: Equatable, Sendable {
    case discardAllButtonTapped([UUID])
    case reviewButtonTapped(UUID)
  }

  public enum UnsavedChoice: Equatable, Sendable {
    case save
    case discard
    case cancel
  }

  public enum Action: Equatable {
    case alert(PresentationAction<Alert>)
    case editor(RequestEditor.Action)
    case tabs(IdentifiedActionOf<RequestTab>)
    case selectTab(UUID)
    case tabMoved(UUID, to: Int)
    case keepRequest(UUID)
    case showList
    case pickDestination(UUID)
    case duplicate(RepeatableRequest, destination: UUID?)
    case variables(VariablesEditor.Action)
    case environments(EnvironmentMenu.Action)
    case open(RepeatableRequest, savedRequestSpaceId: UUID? = nil, destination: UUID? = nil)
    case curlPasted(CurlCommandParser.Request)
    case adopt(RequestEditor.State)
    case closeButtonTapped
    case closeTabButtonTapped(UUID)
    case closeOtherTabsButtonTapped(UUID)
    case closeTabsToTheRightButtonTapped(UUID)
    case reopenClosedRequestButtonTapped
    case reopenedRequestLoaded(tabID: UUID, was: RepeatableRequest, now: RepeatableRequest?)
    case unsavedChoiceMade(UnsavedChoice)
    case saveRequestFinished(didSave: Bool)
    case requestSaved(sourceID: UUID, savedID: UUID, name: String, spaceId: UUID)
    case activeSpaceChanged(UUID)
    case saveLocationChanged(UUID?)
    case saveLocationPicked
    case workspaceAccessChanged(SpaceAccess)
    case savedRequestSpaceBecameUnavailable(UUID)
    case requestDeleted(UUID)
    case requestsRestored([UUID])
    case requestMoved(UUID)
    case adoptionWithdrawn(UUID)
    case delegate(Delegate)

    @CasePathable
    public enum Delegate: Equatable {
      case saveToCollection(RepeatableRequest, spaceId: UUID)
    }
  }

  @Dependency(\.uuid) var uuid
  @Dependency(\.spaceAccess) var spaceAccess

  private let tabbed: Bool
  public init(tabbed: Bool = false) {
    self.tabbed = tabbed
  }

  public var body: some Reducer<State, Action> {
    Scope(state: \.variables, action: \.variables) {
      VariablesEditor()
    }
    Scope(state: \.environments, action: \.environments) {
      EnvironmentMenu()
    }
    if tabbed {
      events
        .forEach(\.tabs, action: \.tabs) { RequestTab() }
        .ifLet(\.$alert, action: \.alert)
    } else {
      events.ifLet(\.opened, action: \.editor) {
        Scope(state: \.editor, action: \.self) { RequestEditor() }
      }
      Reduce { state, _ in
        guard let id = state.replacedSend else { return .none }
        state.replacedSend = nil
        return .cancel(id: RequestEditor.CancelID.send(id))
      }
    }
  }

  private var events: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case let .tabs(.element(id, .editor(.delegate(event)))):
        guard id == state.activeTabID else { return .none }
        return .send(.editor(.delegate(event)))

      case let .tabs(.element(id, .editor)):
        if let editor = state.tabs[id: id]?.editor, let result = editor.lastSend {
          guard state.tabs[id: id]?.history.entries.last?.result != result else { return .none }
          let env = state.environments.selected?.name
          state.tabs[id: id]?.history.record(result, editor: editor, environment: env)
        }
        return .none

      case .tabs: return .none

      case let .alert(.presented(.discardAllButtonTapped(ids))):
        state.closeTabs(ids.filter { !state.isTabSaving($0) })
        return .none

      case let .alert(.presented(.reviewButtonTapped(id))):
        if state.tabs[id: id] != nil {
          state.activeTabID = id
        }
        return .none

      case .alert: return .none

      case let .selectTab(id):
        guard !state.isAsking, state.tabs[id: id] != nil else { return .none }
        state.activeTabID = id
        return .none

      case let .tabMoved(id, to: index):
        guard let start = state.tabs.index(id: id), state.tabs.indices.contains(index) else { return .none }
        state.tabs.move(fromOffsets: [start], toOffset: index > start ? index + 1 : index)
        return .none

      case let .keepRequest(id):
        if let tab = state.tab(for: id) {
          state.tabs[id: tab.id]?.isPreview = false
        } else {
          state.keepOnOpen = id
        }
        return .none

      case .showList:
        if !state.isAsking {
          state.activeTabID = nil
        }
        return .none

      case let .duplicate(original, destination):
        let copy = RepeatableRequest(
          id: uuid(),
          source: .new,
          name: String(localized: "Copy of \(original.name)"),
          method: original.method,
          urlString: original.urlString,
          headers: original.headers,
          body: original.body,
          captures: original.captures,
          auth: original.auth,
          unchecked: original.unchecked,
        )
        var editor = RequestEditor.State(request: copy)
        if original.source == .transaction {
          editor.followsSaveLocation = false
        }
        prepare(&editor, state: state)
        editor.saveLocationID = destination ?? state.saveLocationID
        requestChange(.open(editor), state: &state)
        return .none

      case let .pickDestination(id):
        state.editor?.saveLocationID = id
        state.editor?.followsSaveLocation = true
        return .none

      case .variables(.loaded):
        let values = state.variables.values
        for id in state.tabs.ids {
          state.tabs[id: id]?.editor.variableValues = values
        }
        state.editor?.variableValues = values
        return .none

      case .variables(.addButtonTapped), .variables(.editButtonTapped), .variables(.setForEnvironmentButtonTapped),
           .variables(.setValueButtonTapped), .variables(.binding(\.draft)):
        state.variablesTabID = state.activeTabID
        return .none

      case .variables, .environments:
        return .none

      case let .editor(.delegate(.changesSaved(didSave))):
        guard let change = state.pendingChange else { return .none }
        if didSave, !tabbed || state.editor?.hasUnsavedChanges != true {
          apply(change, to: &state)
        } else {
          state.pendingChange = nil
        }
        return .none

      case let .editor(.delegate(.saveToCollection(request))):
        return saveToCollection(request, state: &state)

      case let .editor(event):
        guard tabbed, let id = state.activeTabID else { return .none }
        return .send(.tabs(.element(id: id, action: .editor(event))))

      case let .open(request, savedRequestSpaceId, destination):
        var editor = RequestEditor.State(request: request, savedRequestSpaceId: savedRequestSpaceId)
        editor.saveLocationID = destination
        prepare(&editor, state: state)
        requestChange(.open(editor), state: &state)
        return .none

      case let .curlPasted(curl):
        var editor = RequestEditor.State(curl: curl)
        prepare(&editor, state: state)
        requestChange(.open(editor), state: &state)
        return .none

      case let .adopt(moved):
        var editor = moved.leavingItsPlace
        prepare(&editor, state: state)
        requestChange(.open(editor), state: &state)
        return .none

      case .closeButtonTapped:
        if tabbed {
          guard let id = state.activeTabID, !state.isTabSaving(id), !state.isAsking else { return .none }
        }
        requestChange(.close, state: &state)
        return .none

      case let .closeTabButtonTapped(id):
        requestClose([id], state: &state)
        return .none

      case let .closeOtherTabsButtonTapped(id):
        requestClose(state.tabs.ids.filter { $0 != id }, state: &state)
        return .none

      case let .closeTabsToTheRightButtonTapped(id):
        guard let index = state.tabs.index(id: id) else { return .none }
        requestClose(Array(state.tabs.ids.dropFirst(index + 1)), state: &state)
        return .none

      case .reopenClosedRequestButtonTapped:
        guard !state.isAsking, state.access != .unavailable else { return .none }
        let now = state
        guard let id = state.reopenClosedTab(preparing: { prepare(&$0, state: now) }) else { return .none }
        return readReopenedRequest(of: id, state: &state)

      case let .reopenedRequestLoaded(id, was, now):
        guard state.tabs[id: id]?.isReopening == true else { return .none }
        state.tabs[id: id]?.isReopening = false
        guard state.tabs[id: id]?.editor.originalRequest == was else { return .none }
        if let now {
          state.tabs[id: id]?.editor.savedRequestReloaded(now)
        } else {
          state.tabs[id: id]?.editor.becomeUnsaved()
        }
        return .none

      case let .unsavedChoiceMade(choice):
        guard let change = state.pendingChange else { return .none }
        switch choice {
        case .cancel:
          state.pendingChange = nil
          return .none

        case .discard:
          apply(change, to: &state)
          return .none

        case .save:
          guard let editor = state.editor else {
            apply(change, to: &state)
            return .none
          }
          if editor.isEditingSavedRequest {
            return .send(.editor(.saveChangesButtonTapped))
          }
          return saveToCollection(editor.request, state: &state)
        }

      case let .saveRequestFinished(didSave):
        state.isAwaitingSaveRequest = false
        let saving = state.savingTabID
        state.savingTabID = nil
        state.savingSnapshot = nil
        if tabbed, saving != state.activeTabID {
          return .none
        }
        guard let change = state.pendingChange else { return .none }
        if didSave, !tabbed || state.editor?.hasUnsavedChanges != true {
          apply(change, to: &state)
        } else {
          state.pendingChange = nil
        }
        return .none

      case let .requestSaved(sourceID, savedID, name, spaceId):
        if tabbed, let id = state.savingTabID, state.tabs[id: id]?.editor.id == sourceID {
          let snapshot = state.savingSnapshot
          state.tabs[id: id]?.editor.markSaved(as: savedID, name: name, in: spaceId, snapshot: snapshot)
          return .none
        }
        guard state.editor?.id == sourceID else { return .none }
        state.editor?.markSaved(as: savedID, name: name, in: spaceId)
        return .none

      case let .activeSpaceChanged(spaceId):
        if tabbed, let old = state.activeSpaceId, old != spaceId {
          state.closeTabs(Array(state.tabs.ids))
          state.keepOnOpen = nil
          state.pendingChange = nil
          state.alert = nil
        }
        state.activeSpaceId = spaceId
        state.variables.showSpace(spaceId)
        state.environments.showSpace(spaceId)
        state.editor?.variablesSpaceId = spaceId
        let values = state.variables.values
        state.editor?.variableValues = values
        if let savedIn = state.editor?.savedRequestSpaceId, savedIn != spaceId {
          requestChange(.close, state: &state)
        }
        return .none

      case let .saveLocationChanged(id):
        state.saveLocationID = id
        if !tabbed {
          state.editor?.saveLocationID = id
        }
        return .none

      case .saveLocationPicked:
        state.editor?.followsSaveLocation = true
        return .none

      case let .workspaceAccessChanged(access):
        state.access = access
        state.variables.canEditSources = access.canPersistWorkspaceChanges
        state.environments.allowEditing(access.canPersistWorkspaceChanges)
        for id in state.tabs.ids {
          state.tabs[id: id]?.editor.access = access
        }
        state.editor?.access = access
        if access == .unavailable, state.editor != nil {
          requestChange(.close, state: &state)
        }
        return .none

      case let .savedRequestSpaceBecameUnavailable(spaceId):
        if tabbed {
          state.alert = nil
          state.closedTabs.removeAll(in: spaceId)
          for id in Array(state.tabs.ids) where state.tabs[id: id]?.editor.savedRequestSpaceId == spaceId {
            state.removeTab(id, showsPrevious: false)
          }
        } else if state.editor?.savedRequestSpaceId == spaceId {
          apply(.close, to: &state)
        }
        return .none

      case let .adoptionWithdrawn(id):
        if case let .open(waiting) = state.pendingChange, waiting.id == id {
          state.pendingChange = nil
        }
        return .none

      case let .requestDeleted(id):
        if tabbed, let tab = state.tab(for: id) {
          if tab.isReopening {
            state.tabs[id: tab.id]?.isReopening = false
            state.tabs[id: tab.id]?.editor.becomeUnsaved()
          } else {
            state.closeDeletedTab(tab.id)
          }
        } else if state.editor?.id == id {
          if state.editor?.hasUnsavedChanges == true {
            state.editor?.becomeUnsaved()
          } else {
            apply(.close, to: &state)
          }
        }
        return .none

      case let .requestsRestored(ids):
        guard tabbed, state.access != .unavailable else { return .none }
        let now = state
        state.restoreDeletedTabs(of: ids) { prepare(&$0, state: now) }
        return .none

      case let .requestMoved(id):
        if tabbed, let tab = state.tab(for: id) {
          state.removeTab(tab.id, showsPrevious: false)
        } else if state.editor?.id == id {
          apply(.close, to: &state)
        }
        return .none

      case .delegate:
        return .none
      }
    }
  }

  private func saveToCollection(_ request: RepeatableRequest, state: inout State) -> Effect<Action> {
    guard let spaceId = state.activeSpaceId else {
      state.pendingChange = nil
      return .none
    }
    guard state.access.canPersistWorkspaceChanges else {
      let error = WorkspaceMutationError(access: state.access)
      state.editor?.alert = .savingRequestFailed(error.localizedDescription)
      state.pendingChange = nil
      return .run { [spaceAccess] _ in await spaceAccess.requestRefresh(spaceId) }
    }
    if tabbed {
      guard !state.isAwaitingSaveRequest else { return .none }
      state.savingTabID = state.activeTabID
      state.savingSnapshot = request
    }
    state.isAwaitingSaveRequest = true
    return .send(.delegate(.saveToCollection(request, spaceId: spaceId)))
  }

  private func prepare(_ editor: inout RequestEditor.State, state: State) {
    editor.access = state.access
    editor.variablesSpaceId = state.activeSpaceId
    editor.variableValues = state.variables.values
    editor.saveLocationID = tabbed ? (editor.saveLocationID ?? state.saveLocationID) : state.saveLocationID
  }

  private func requestClose(_ ids: [UUID], state: inout State) {
    guard !state.isAsking else { return }
    let ids = ids.filter { state.tabs[id: $0] != nil && !state.isTabSaving($0) }
    let edited = ids.compactMap { state.tabs[id: $0] }.filter(\.editor.needsConfirmation)
    guard let first = edited.first else {
      state.closeTabs(ids)
      return
    }
    if edited.count == 1 {
      state.pendingChange = .closeTabs(ids, returnsToList: state.activeTabID == nil)
      state.activeTabID = first.id
    } else {
      state.alert = .unsavedRequests(edited.map(\.title), closing: ids, first: first.id)
    }
  }

  private func readReopenedRequest(of tabID: UUID, state: inout State) -> Effect<Action> {
    guard
      let editor = state.tabs[id: tabID]?.editor, case let .saved(id) = editor.source,
      let spaceID = editor.savedRequestSpaceId
    else { return .none }
    state.tabs[id: tabID]?.isReopening = true
    let known = editor.originalRequest
    return .run { send in
      @Dependency(\.defaultDatabase) var database
      let request = try await database.read { db in try RepeatableRequest.saved(id, in: spaceID, db: db) }
      await send(.reopenedRequestLoaded(tabID: tabID, was: known, now: request))
    } catch: { _, send in
      await send(.reopenedRequestLoaded(tabID: tabID, was: known, now: known))
    }
  }

  private func requestChange(_ change: PendingChange, state: inout State) {
    if tabbed, case let .open(next) = change {
      guard !state.isAsking else { return }
      state.showTab(next)
      return
    }
    if (tabbed ? state.editor?.needsConfirmation : state.editor?.hasUnsavedChanges) == true {
      state.pendingChange = change
    } else {
      apply(change, to: &state)
    }
  }

  private func apply(_ change: PendingChange, to state: inout State) {
    state.pendingChange = nil
    switch change {
    case var .open(next):
      next.saveLocationID = state.saveLocationID
      state.replacedSend = state.editor?.sendingID
      if let shown = state.editor, shown.id == next.id {
        next.takePlace(of: shown)
      }
      state.editor = next

    case .close:
      if let id = state.activeTabID {
        state.closeTabs([id])
      } else {
        state.editor = nil
      }

    case let .closeTabs(ids, returnsToList):
      state.closeTabs(ids)
      if returnsToList {
        state.activeTabID = nil
      }
    }
  }
}

private struct OpenedRequest: Identifiable {
  var editor: RequestEditor.State

  var id: UUID {
    editor.openedID
  }
}

extension AlertState where Action == RequestWindowFeature.Alert {
  static func unsavedRequests(_ titles: [String], closing ids: [UUID], first: UUID) -> Self {
    AlertState {
      TextState("Unsaved Requests")
    } actions: {
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
      ButtonState(role: .destructive, action: .discardAllButtonTapped(ids)) {
        TextState("Discard All")
      }
      ButtonState(action: .reviewButtonTapped(first)) {
        TextState("Review Requests")
      }
    } message: {
      TextState(titles.joined(separator: ", "))
    }
  }
}
