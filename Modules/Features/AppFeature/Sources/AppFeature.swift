import AccountSettingsFeature
import AppShellClient
import CaptureSettingsFeature
import CollectionsFeature
import ComposableArchitecture
import DeviceStatusFeature
import Foundation
import GeneralSettingsFeature
import HTTPSSettingsFeature
import LensFoundation
import ManageSpacesFeature
import MCPSettingsFeature
import RequestWindowFeature
import RulesFeature
import SaveRequestFeature
import SessionsFeature
import SettingsFeature
import SpacesFeature
import TrafficFeature
import UpdateNoticeFeature

@Reducer
public struct AppFeature {
  @ObservableState
  public struct State: Equatable {
    public var requestWindow = RequestWindowFeature.State()
    public var collectionsRequest = RequestWindowFeature.State()
    public var collections = CollectionsFeature.State()
    public var sessions = SessionsFeature.State()
    public var settings = SettingsFeature.State()
    public var accountSettings = AccountSettingsFeature.State()
    public var generalSettings = GeneralSettings.State()
    public var captureSettings = CaptureSettingsFeature.State()
    public var httpsSettings = HTTPSSettingsFeature.State()
    public var mcpSettings = MCPSettingsFeature.State()
    public var deviceStatus = DeviceStatusFeature.State()
    public var updateNotice = UpdateNotice.State()
    public var spaces = SpaceFeature.State()
    public var manageSpaces = ManageSpaces.State()
    public var spaceMenu = SpaceEditing.State()
    public var rules = RulesFeature.State()
    public var traffic = TrafficFeature.State()
    public var saveRequest = SaveRequestFeature.State()
    public var collectionsPageRequest: UUID?
    public var access: SpaceAccess = .personal

    public init() {
    }

    public var activeSpaceId: UUID {
      spaces.activeSpaceId
    }
  }

  public enum Action: Equatable {
    case requestWindow(RequestWindowFeature.Action)
    case collectionsRequest(RequestWindowFeature.Action)
    case openInNewWindowButtonTapped
    case openTabInNewWindowButtonTapped(UUID)
    case reopenClosedRequestButtonTapped
    case collections(CollectionsFeature.Action)
    case sessions(SessionsFeature.Action)
    case settings(SettingsFeature.Action)
    case accountSettings(AccountSettingsFeature.Action)
    case generalSettings(GeneralSettings.Action)
    case captureSettings(CaptureSettingsFeature.Action)
    case httpsSettings(HTTPSSettingsFeature.Action)
    case mcpSettings(MCPSettingsFeature.Action)
    case deviceStatus(DeviceStatusFeature.Action)
    case updateNotice(UpdateNotice.Action)
    case spaces(SpaceFeature.Action)
    case manageSpaces(ManageSpaces.Action)
    case spaceMenu(SpaceEditing.Action)
    case rules(RulesFeature.Action)
    case traffic(TrafficFeature.Action)
    case saveRequest(SaveRequestFeature.Action)
    case windowAppeared
    case workspaceAccessChanged(SpaceAccess)
  }

  @Dependency(\.uuid) var uuid
  @Dependency(\.appShell) var appShell

  private let workspaceDependencies: @Sendable (inout DependencyValues) -> Void

  private let recordUse: (@MainActor @Sendable (FeatureUse) -> Void)?

  public init(
    recordUse: (@MainActor @Sendable (FeatureUse) -> Void)? = nil,
    workspaceDependencies: @escaping @Sendable (inout DependencyValues) -> Void = { _ in },
  ) {
    self.recordUse = recordUse
    self.workspaceDependencies = workspaceDependencies
  }

  public var body: some Reducer<State, Action> {
    Reduce { _, action in
      guard let recordUse else { return .none }
      let uses = action.featureUses
      guard !uses.isEmpty else { return .none }
      return .run { _ in
        for use in uses {
          await recordUse(use)
        }
      }
    }
    requestWindowScope.transformDependency(\.self, transform: workspaceDependencies)
    collectionsRequestScope.transformDependency(\.self, transform: workspaceDependencies)
    collectionsScope.transformDependency(\.self, transform: workspaceDependencies)
    Scope(state: \.saveRequest, action: \.saveRequest) {
      SaveRequestFeature()
    }.transformDependency(\.self, transform: workspaceDependencies)
      .onChange(of: \.saveRequest.destinationID) { _, id in
        Reduce { _, _ in
          .merge(
            .send(.requestWindow(.saveLocationChanged(id))),
            .send(.collectionsRequest(.saveLocationChanged(id))),
          )
        }
      }
    Scope(state: \.sessions, action: \.sessions) {
      SessionsFeature()
    }
    Scope(state: \.settings, action: \.settings) {
      SettingsFeature()
    }
    Scope(state: \.accountSettings, action: \.accountSettings) {
      AccountSettingsFeature()
    }
    Scope(state: \.generalSettings, action: \.generalSettings) {
      GeneralSettings()
    }
    Scope(state: \.captureSettings, action: \.captureSettings) {
      CaptureSettingsFeature()
    }
    Scope(state: \.httpsSettings, action: \.httpsSettings) {
      HTTPSSettingsFeature()
    }
    Scope(state: \.mcpSettings, action: \.mcpSettings) {
      MCPSettingsFeature()
    }
    Scope(state: \.deviceStatus, action: \.deviceStatus) {
      DeviceStatusFeature()
    }
    Scope(state: \.updateNotice, action: \.updateNotice) {
      UpdateNotice()
    }
    Scope(state: \.spaces, action: \.spaces) {
      SpaceFeature()
    }
    .onChange(of: \.spaces.activeSpaceId) { _, spaceId in
      Reduce { _, _ in
        announceActiveSpace(spaceId)
      }
    }
    Scope(state: \.manageSpaces, action: \.manageSpaces) {
      ManageSpaces()
    }
    Scope(state: \.spaceMenu, action: \.spaceMenu) {
      SpaceEditing()
    }
    Scope(state: \.rules, action: \.rules) {
      RulesFeature()
    }
    Scope(state: \.traffic, action: \.traffic) {
      TrafficFeature()
    }.transformDependency(\.self, transform: workspaceDependencies)
    Reduce { state, action in
      switch action {
      case let .requestWindow(.delegate(.saveToCollection(request, _))):
        return .send(.saveRequest(.saveRequested(request, origin: .requestWindow)))

      case .requestWindow(.open), .requestWindow(.curlPasted), .requestWindow(.adopt):
        return .run { [appShell] _ in await appShell.showRequestWindow() }

      case .requestWindow:
        return .none

      case let .collectionsRequest(.delegate(.saveToCollection(request, _))):
        return .send(.saveRequest(.saveRequested(
          request,
          origin: .collections,
          tabDestination: state.collectionsRequest.editor?.saveLocationID,
        )))

      case .collectionsRequest:
        return .none

      case .collections(.libraryLoaded):
        state.noteCollections()
        guard
          state.collections.selection == nil,
          let id = state.collectionsRequest.editor?.id, state.collections.request(id) != nil
        else { return .none }
        return selectRequestInView(state)

      case .openInNewWindowButtonTapped:
        return state.collectionsRequest.activeTabID.map { moveToWindow(tab: $0, state) } ?? .none

      case let .openTabInNewWindowButtonTapped(id):
        return moveToWindow(tab: id, state)

      case .reopenClosedRequestButtonTapped:
        guard let id = state.collectionsRequest.nextClosedRequestID else { return .none }
        if state.requestWindow.editor?.id == id {
          state.collectionsRequest.forgetClosedRequest(id)
          return .run { [appShell] _ in await appShell.showRequestWindow() }
        }
        state.collectionsPageRequest = uuid()
        return .send(.collectionsRequest(.reopenClosedRequestButtonTapped))

      case let .collections(.delegate(.openRequest(request, savedRequestSpaceId, destination))):
        if state.collectionsRequest.editor?.id == request.id {
          return .none
        }
        if state.requestWindow.editor?.id == request.id {
          return state.collectionsRequest.editor == nil ? .none : .send(.collectionsRequest(.showList))
        }
        return .send(.collectionsRequest(.open(
          request,
          savedRequestSpaceId: savedRequestSpaceId,
          destination: destination,
        )))

      case let .collections(.delegate(.duplicate(request, destination, space))):
        guard state.activeSpaceId == space, state.access.canPersistWorkspaceChanges else { return .none }
        return .send(.collectionsRequest(.duplicate(request, destination: destination)))

      case let .collections(.delegate(.openCurl(curl))):
        return .send(.collectionsRequest(.curlPasted(curl)))

      case let .collections(.delegate(.openRequestInWindow(request, savedRequestSpaceId))):
        if state.requestWindow.editor?.id == request.id {
          return .run { [appShell] _ in await appShell.showRequestWindow() }
        }
        if let tab = state.collectionsRequest.tab(for: request.id) {
          return moveToWindow(tab: tab.id, state)
        }
        return .send(.requestWindow(.open(request, savedRequestSpaceId: savedRequestSpaceId)))

      case .collections(.backButtonTapped):
        return state.collectionsRequest.editor == nil ? .none : .send(.collectionsRequest(.showList))

      case let .collections(.delegate(.requestRenamed(id, name, spaceId))):
        state.collectionsRequest.applyRename(id: id, name: name, spaceId: spaceId)
        state.requestWindow.applyRename(id: id, name: name, spaceId: spaceId)
        return .none

      case let .collections(.delegate(.requestDeleted(id))):
        return .merge(
          .send(.requestWindow(.requestDeleted(id))),
          .send(.collectionsRequest(.requestDeleted(id))),
        )

      case let .collections(.delegate(.requestsRestored(ids))):
        return .send(.collectionsRequest(.requestsRestored(ids)))

      case .collections(.delegate(.collectionRevealed)):
        var effects = [Effect<Action>]()
        if let editor = state.collectionsRequest.editor, !editor.isEditingSavedRequest {
          effects.append(.send(.collectionsRequest(.showList)))
        }
        if
          state.requestWindow.editor?.inheritsFromSaveLocation == true,
          let destination = state.saveRequest.destinationID {
          effects.append(.send(.saveRequest(.destinationChosen(destination))))
        }
        return .merge(effects)

      case let .traffic(.delegate(.curlPasted(curl))):
        return .send(.requestWindow(.curlPasted(curl)))

      case let .traffic(.delegate(.editAndRepeat(request))):
        return .send(.requestWindow(.open(request)))

      case let .traffic(.delegate(.openInCollections(request, space))):
        guard
          state.activeSpaceId == space, state.access != .unavailable,
          !state.collectionsRequest.isAsking
        else { return .none }
        state.collectionsPageRequest = uuid()
        return .send(.collectionsRequest(.duplicate(request, destination: nil)))

      case let .traffic(.delegate(.saveRequest(request))):
        return .send(.saveRequest(.saveRequested(request, origin: .traffic)))

      case let .sessions(.spacesChanged(spaces)):
        state.collectionsRequest.forgetClosedRequests(exceptIn: Set(spaces.keys))
        return .none

      case let .traffic(.delegate(.newCollectionFromSelection(requests))):
        return .send(.saveRequest(.selectionSaveRequested(requests)))

      case .accountSettings, .captureSettings, .collections, .deviceStatus, .generalSettings, .httpsSettings, .mcpSettings,
           .rules,
           .sessions,
           .manageSpaces, .settings, .spaceMenu, .spaces, .traffic, .updateNotice:
        return .none

      case let .saveRequest(.delegate(.finished(origin, didSave))):
        let place: (RequestWindowFeature.Action) -> Action
        switch origin {
        case .requestWindow: place = Action.requestWindow
        case .collections: place = Action.collectionsRequest
        case .traffic, .trafficSelection: return .none
        }
        guard didSave, let saved = state.saveRequest.lastSaved, saved.origin == origin else {
          return .send(place(.saveRequestFinished(didSave: didSave)))
        }
        var effects: [Effect<Action>] = [
          .send(place(.requestSaved(
            sourceID: saved.sourceRequestID,
            savedID: saved.requestID,
            name: saved.requestName,
            spaceId: state.saveRequest.spaceId,
          ))),
          .send(place(.saveRequestFinished(didSave: true))),
        ]
        if
          origin == .collections, state.collectionsRequest.pendingChange == nil,
          state.collectionsRequest.editor?.id == saved.sourceRequestID {
          effects.append(.send(.collections(.focusSavedRequest(saved.requestID))))
        }
        return .concatenate(effects)

      case let .saveRequest(.delegate(.collectionCreated(id))):
        state.collectionsPageRequest = uuid()
        return .send(.collections(.nameNewCollection(id)))

      case .saveRequest(.delegate(.newCollectionRequested)):
        state.collectionsPageRequest = uuid()
        return .send(.collections(.newCollectionButtonTapped))

      case .saveRequest:
        return .none

      case .windowAppeared:
        return announceActiveSpace(state.activeSpaceId)

      case let .workspaceAccessChanged(access):
        state.access = access
        var effects = [Effect<Action>]()
        if access == .unavailable {
          effects.append(.send(.requestWindow(.savedRequestSpaceBecameUnavailable(state.activeSpaceId))))
          effects.append(.send(.collectionsRequest(.savedRequestSpaceBecameUnavailable(state.activeSpaceId))))
        }
        effects += [
          .send(.requestWindow(.workspaceAccessChanged(access))),
          .send(.collectionsRequest(.workspaceAccessChanged(access))),
          .send(.collections(.workspaceAccessChanged(access))),
          .send(.rules(.workspaceAccessChanged(access))),
          .send(.traffic(.workspaceAccessChanged(access))),
          .send(.saveRequest(.workspaceAccessChanged(access))),
        ]
        return .merge(effects)
      }
    }
  }

  @ReducerBuilder<State, Action>
  private var requestWindowScope: some Reducer<State, Action> {
    Scope(state: \.requestWindow, action: \.requestWindow) {
      RequestWindowFeature()
    }
    .onChange(of: \.requestWindow.isClosed) { (_: Bool, isClosed: Bool) in
      Reduce<State, Action> { _, _ in
        isClosed ? .run { [appShell] _ in await appShell.closeRequestWindow() } : .none
      }
    }
    .onChange(of: \.requestWindow.isAsking) { (_: Bool, isAsking: Bool) in
      Reduce<State, Action> { _, _ in
        isAsking ? .run { [appShell] _ in await appShell.showRequestWindow() } : .none
      }
    }
    .onChange(of: \.requestWindow.requestID) { (old: UUID?, new: UUID?) in
      Reduce<State, Action> { state, _ in windowRequestChanged(from: old, to: new, state: &state) }
    }
  }

  @ReducerBuilder<State, Action>
  private var collectionsRequestScope: some Reducer<State, Action> {
    Scope(state: \.collectionsRequest, action: \.collectionsRequest) {
      RequestWindowFeature(tabbed: true)
    }
    .onChange(of: \.collectionsRequest.requestID) { (old: UUID?, _: UUID?) in
      Reduce<State, Action> { state, action in requestInViewChanged(from: old, by: action, state) }
    }
    .onChange(of: \.collectionsRequest.openRequestIDs) { (old: [UUID], new: [UUID]) in
      Reduce<State, Action> { state, _ in openRequestsChanged(from: old, to: new, state: &state) }
    }
    .onChange(of: \.collectionsRequest.pendingChange) { (old: PendingChange?, new: PendingChange?) in
      Reduce<State, Action> { state, _ in collectionsQuestionChanged(from: old, to: new, state: &state) }
    }
  }

  @ReducerBuilder<State, Action>
  private var collectionsScope: some Reducer<State, Action> {
    Scope(state: \.collections, action: \.collections) {
      CollectionsFeature()
    }
    .onChange(of: \.collections.selection) { (_: CollectionsSelection?, selection: CollectionsSelection?) in
      Reduce<State, Action> { state, action in
        collectionsSelectionChanged(to: selection, by: action, state: &state)
      }
    }
    .onChange(of: \.collections.selectedCollectionID) { (_: UUID?, id: UUID?) in
      Reduce<State, Action> { _, _ in .send(.saveRequest(.selectedCollectionChanged(id))) }
    }
  }

  private typealias PendingChange = RequestWindowFeature.PendingChange

  private func windowRequestChanged(from old: UUID?, to new: UUID?, state: inout State) -> Effect<Action> {
    var effects = [Effect<Action>]()
    if let new, let here = state.collectionsRequest.tab(for: new) {
      state.requestWindow.editor?.take(here.editor)
      if !state.requestWindow.takeVariable(typedIn: here.id, of: state.collectionsRequest) {
        state.collectionsRequest.keepVariable()
      }
      effects.append(.send(.collectionsRequest(.requestMoved(new))))
    }
    if let old, old != new, state.collections.selection == .request(old), state.collections.access != .unavailable {
      effects.append(.send(.collections(.openRequestButtonTapped(old))))
    }
    return .merge(effects)
  }

  private func requestInViewChanged(from old: UUID?, by action: Action, _ state: State) -> Effect<Action> {
    switch action {
    case .collectionsRequest(.duplicate), .collectionsRequest(.selectTab), .collectionsRequest(.closeButtonTapped),
         .collectionsRequest(.closeTabButtonTapped), .collectionsRequest(.closeOtherTabsButtonTapped),
         .collectionsRequest(.closeTabsToTheRightButtonTapped), .collectionsRequest(.alert(.presented)),
         .collectionsRequest(.reopenClosedRequestButtonTapped), .collectionsRequest(.reopenedRequestLoaded),
         .collectionsRequest(.requestDeleted),
         .collectionsRequest(.unsavedChoiceMade(.discard)), .collectionsRequest(.saveRequestFinished),
         .collectionsRequest(.editor(.delegate(.changesSaved))):
      guard state.collectionsRequest.pendingChange == nil else { return .none }
      if state.collectionsRequest.editor == nil, let old, state.collections.selection == .request(old) {
        return .send(.collections(.selectionRestored(nil)))
      }
      return selectRequestInView(state)

    default:
      return .none
    }
  }

  private func openRequestsChanged(from old: [UUID], to new: [UUID], state: inout State) -> Effect<Action> {
    state.noteCollections()
    guard
      case let .open(waiting) = state.requestWindow.pendingChange,
      old.contains(waiting.id), !new.contains(waiting.id)
    else { return .none }
    return .send(.requestWindow(.adoptionWithdrawn(waiting.id)))
  }

  private func moveToWindow(tab id: UUID, _ state: State) -> Effect<Action> {
    guard !state.collectionsRequest.isTabBusy(id), let editor = state.collectionsRequest.tabs[id: id]?.editor else {
      return .none
    }
    return .send(.requestWindow(.adopt(editor)))
  }

  private func selectRequestInView(_ state: State) -> Effect<Action> {
    guard let editor = state.collectionsRequest.editor else { return .none }
    let selection: CollectionsSelection? =
      editor.isEditingSavedRequest ? .request(editor.id) : editor.saveLocationID.map { .collection($0) }
    guard selection != state.collections.selection else { return .none }
    return .send(.collections(.selectionRestored(selection)))
  }

  private func collectionsQuestionChanged(
    from old: PendingChange?,
    to new: PendingChange?,
    state: inout State,
  ) -> Effect<Action> {
    if old == nil, new != nil {
      state.collectionsPageRequest = uuid()
      return .none
    }
    guard old != nil, new == nil, let editor = state.collectionsRequest.editor else { return .none }
    if case .request = state.collections.selection {
      return selectRequestInView(state)
    }
    return editor.isEditingSavedRequest ? selectRequestInView(state) : .none
  }

  private func collectionsSelectionChanged(
    to selection: CollectionsSelection?,
    by action: Action,
    state: inout State,
  ) -> Effect<Action> {
    switch action {
    case .collections(.activeSpaceChanged), .collections(.backButtonTapped),
         .collections(.newRequestButtonTapped), .collections(.newRequestInsideButtonTapped),
         .collections(.curlPasted), .collections(.selectionRestored):
      return .none

    case .collections(.libraryLoaded) where selection == nil:
      return .none

    default:
      break
    }
    if case .request = selection {
      return .none
    }
    return state.collectionsRequest.editor == nil ? .none : .send(.collectionsRequest(.showList))
  }

  private func announceActiveSpace(_ spaceId: UUID) -> Effect<Action> {
    .merge(
      .send(.requestWindow(.activeSpaceChanged(spaceId))),
      .send(.collectionsRequest(.activeSpaceChanged(spaceId))),
      .send(.collections(.activeSpaceChanged(spaceId))),
      .send(.sessions(.activeSpaceChanged(spaceId))),
      .send(.rules(.activeSpaceChanged(spaceId))),
      .send(.traffic(.activeSpaceChanged(spaceId))),
      .send(.saveRequest(.activeSpaceChanged(spaceId))),
    )
  }
}

extension AppFeature.State {
  fileprivate mutating func noteCollections() {
    let list = collections
    collectionsRequest.noteCollections { list.request($0)?.collectionId }
  }
}

extension RequestWindowFeature.State {
  fileprivate var requestID: UUID? {
    editor?.id
  }

  fileprivate var openRequestIDs: [UUID] {
    tabs.map(\.editor.id)
  }

  fileprivate var isClosed: Bool {
    editor == nil
  }
}
