import AppShellClient
import ComposableArchitecture
import EnvironmentsFeature
import Foundation
import LensDatabase
import LensFoundation
import OAuthTokenFeature
import ProxyControlClient
import ProxyEngine
import RequestSenderClient
import SpaceAccessClient
import SQLiteData
import WorkspaceStoreClient

@Reducer
public struct CollectionsFeature {
  @ObservableState
  public struct State: Equatable {
    public var spaceId: UUID = Space.defaultID
    public var access: SpaceAccess = .personal
    public var library = CollectionsRequest.Value()
    public var expandedCollectionIDs: Set<UUID> = []
    public var selection: CollectionsSelection?
    public var rowToShow: CollectionsSelection?
    public var searchText = ""
    public var completedDrop: UUID?
    public var detailTab: CollectionDetailTab = .auth
    public var collectionEditor: CollectionEditor?
    @Presents public var alert: AlertState<Alert>?
    public var environments = EnvironmentMenu.State(spaceId: Space.defaultID)
    public var sendingRequestID: UUID?
    public var pendingFocus: UUID?
    var deletedItem: CollectionTree.Item?
    public var pendingRestore: DeletedRequests?
    public var headerRows: [HeaderField] = []
    public var headersCollectionID: UUID?
    public var hasUnsavedHeaders = false
    public var authDraft: RequestAuthDraft = .init()
    public var oauthToken: OAuthToken.State = .init()
    public var hasUnsavedAuth = false
    public var pendingReveal: UUID?

    public init() {
    }

    public var headersTargetID: UUID? {
      guard case let .collection(id) = selection, library.collections.contains(where: { $0.id == id }) else {
        return nil
      }
      return id
    }

    public var headerList: [OrderedRequestHeader] {
      SharedHeaders.cleaned(headerRows.map { OrderedRequestHeader(name: $0.name, value: $0.value) })
        .filter { !SharedHeaders.isReserved($0.name) }
    }

    public func inheritedHeaders(inCollection collectionID: UUID) -> [InheritedHeader] {
      inheritance(inCollection: collectionID).headers
    }

    public func inheritance(inCollection collectionID: UUID) -> RequestInheritance {
      var lists = library.headers
      var auths = library.auths
      if let editing = headersCollectionID {
        lists[editing] = headerList.isEmpty ? nil : headerList
        if let writable = authDraft.writable {
          auths[editing] = writable
        }
      }
      return RequestAuthStore.inheritance(inCollection: collectionID, tree: tree, lists: lists, auths: auths)
    }

    public func effectiveAuth(of request: SavedRequestSummary) -> EffectiveAuth? {
      EffectiveAuth(
        own: library.requestAuths[request.id],
        inherited: inheritance(inCollection: request.collectionId).auth,
        ownHeaderNames: request.headerNames,
      )
    }

    public func effectiveAuth(inCollection collectionID: UUID) -> EffectiveAuth? {
      inheritance(inCollection: collectionID).auth.map {
        EffectiveAuth(
          auth: $0.auth,
          collectionID: $0.collectionID == collectionID ? nil : $0.collectionID,
          isReplacedByHeader: $0.isReplacedByHeader,
        )
      }
    }

    public func requestCount(withAuthOf collectionID: UUID) -> Int {
      let summaries = Dictionary(library.requests.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      var inherited = [UUID: InheritedAuth?]()
      return tree.requestIDs(in: collectionID).count { id in
        guard let request = summaries[id], library.requestAuths[id] == nil else { return false }
        let fromCollections: InheritedAuth?
        if let known = inherited[request.collectionId] {
          fromCollections = known
        } else {
          fromCollections = inheritance(inCollection: request.collectionId).auth
          inherited[request.collectionId] = .some(fromCollections)
        }
        guard let auth = fromCollections, auth.collectionID == collectionID, !auth.isReplacedByHeader else {
          return false
        }
        return auth.auth.headerName.map { !request.writesHeader($0) } ?? true
      }
    }

    public func inheritedAuth(aboveCollection collectionID: UUID) -> InheritedAuth? {
      tree.parent(of: .collection(collectionID)).flatMap { inheritance(inCollection: $0).auth }
    }

    public func oauth2(ofCollection collectionID: UUID) -> RequestAuth.OAuth2? {
      authDraft.kind == .oauth2
        ? authDraft.oauth2
        : EffectiveAuth(own: authDraft.auth, inherited: inheritedAuth(aboveCollection: collectionID), ownHeaderNames: [])?.oauth2
    }

    public func refresh(forRequest requestID: UUID?, inCollection collectionID: UUID) -> UnauthorizedRefresh.Target? {
      let target = UnauthorizedRefresh.target(
        forRequest: requestID,
        path: tree.path(to: collectionID),
        settings: library.refreshRequests,
      )
      guard let target, request(target.requestID) != nil else { return nil }
      return target
    }

    public var refreshPick: UUID? {
      refreshSetting.flatMap { request($0.requestID)?.id }
    }

    public var loginPick: UUID? {
      refreshSetting?.loginID.flatMap { request($0)?.id }
    }

    private var refreshSetting: UnauthorizedRefresh.Setting? {
      headersTargetID.flatMap { library.refreshRequests[$0] }
    }

    public var loginChoices: [RefreshChoiceGroup] {
      refreshChoices.compactMap { group in
        let requests = group.requests.filter { $0.id != refreshPick }
        return requests.isEmpty ? nil : RefreshChoiceGroup(id: group.id, title: group.title, requests: requests)
      }
    }

    public var refreshChoices: [RefreshChoiceGroup] {
      let tree = tree
      let names = Dictionary(library.collections.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
      let summaries = Dictionary(library.requests.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      var groups = [RefreshChoiceGroup]()
      func visit(_ parent: UUID?, names path: [String]) {
        for case let .collection(id) in tree.items(in: parent) {
          guard let name = names[id] else { continue }
          let path = path + [name]
          let requests = tree.items(in: id).compactMap { item -> SavedRequestSummary? in
            guard case let .request(requestID) = item else { return nil }
            return summaries[requestID]
          }
          if !requests.isEmpty {
            groups.append(RefreshChoiceGroup(id: id, title: path.joined(separator: " / "), requests: requests))
          }
          visit(id, names: path)
        }
      }
      visit(nil, names: [])
      return groups
    }

    public func path(toRequest id: UUID) -> CollectionPath? {
      request(id).flatMap {
        CollectionTree(collections: listedCollections, requests: []).namedPath(to: $0.collectionId)
      }
    }

    private var listedCollections: [CollectionTree.Collection] {
      library.collections.map {
        CollectionTree.Collection(
          id: $0.id,
          parentID: $0.parentCollectionId,
          name: $0.name,
          sortOrder: $0.sortOrder,
        )
      }
    }

    public var tree: CollectionTree {
      var collections = listedCollections
      if let draft = draftCollection {
        collections.append(.init(id: draft.id, parentID: draft.parentCollectionId, name: draft.name, sortOrder: .max))
      }
      return CollectionTree(
        collections: collections,
        requests: library.requests.map { .init(id: $0.id, collectionID: $0.collectionId, sortOrder: $0.sortOrder) },
      )
    }

    public var draftCollection: SavedRequestCollection? {
      guard
        let editor = collectionEditor, editor.mode == .create,
        !library.collections.contains(where: { $0.id == editor.id })
      else { return nil }
      return SavedRequestCollection(
        id: editor.id,
        spaceId: spaceId,
        parentCollectionId: editor.parentID,
        name: editor.name,
        sortOrder: .max,
        createdAtTimeInterval: 0,
      )
    }

    public var outline: CollectionsOutline {
      outline(searchText: searchText)
    }

    func outline(searchText: String) -> CollectionsOutline {
      CollectionsOutline(
        tree: tree,
        requests: Dictionary(
          library.requests.map { ($0.id, [$0.name, $0.method, $0.urlString]) },
          uniquingKeysWith: { first, _ in first },
        ),
        searchText: searchText,
        expandedCollections: expandedCollectionIDs,
      )
    }

    public func collection(_ id: UUID) -> SavedRequestCollection? {
      library.collections.first { $0.id == id } ?? draftCollection.flatMap { $0.id == id ? $0 : nil }
    }

    func lists(_ editor: CollectionEditor) -> Bool {
      if editor.mode == .renameRequest {
        return request(editor.id)?.name == editor.name
      }
      guard let collection = library.collections.first(where: { $0.id == editor.id }) else { return false }
      return editor.mode == .create || collection.name == editor.name
    }

    func lists(_ item: CollectionTree.Item) -> Bool {
      switch item {
      case let .collection(id): collection(id) != nil
      case let .request(id): request(id) != nil
      }
    }

    public func request(_ id: UUID) -> SavedRequestSummary? {
      library.requests.first { $0.id == id }
    }

    public var selectedCollectionID: UUID? {
      switch selection {
      case let .collection(id): id
      case let .request(id): request(id)?.collectionId
      case nil: nil
      }
    }
  }

  public enum Mutation: Equatable, Sendable {
    case imported(RequestLibraryImport)
    case captured(UUID, folder: UUID)
    case removedCaptureCopies
    case collectionSaved(CollectionEditor)
    case moved(into: UUID?)
    case deleted([UUID])
    case headersSaved(UUID, [OrderedRequestHeader])
    case authSaved(UUID, RequestAuth?)
    case refreshSaved
  }

  public struct RefreshChoiceGroup: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let requests: [SavedRequestSummary]
  }

  public enum Alert: Equatable, Sendable {
    case sendConfirmed(RepeatableRequest, SendEnvironment, startsProxy: Bool)
  }

  public enum Action: BindableAction, Equatable {
    case alert(PresentationAction<Alert>)
    case binding(BindingAction<State>)
    case environments(EnvironmentMenu.Action)
    case oauthToken(OAuthToken.Action)
    case task
    case libraryLoaded(CollectionsRequest.Value)
    case libraryFailed(String)
    case activeSpaceChanged(UUID)
    case workspaceAccessChanged(SpaceAccess)
    case disclosureButtonTapped(UUID)
    case selectionChanged(CollectionsSelection?)
    case selectionRestored(CollectionsSelection?)
    case backButtonTapped
    case focusSavedRequest(UUID)
    case dropRequests([RepeatableRequest], folder: UUID, space: UUID, undo: Bool)
    case openRequestButtonTapped(UUID)
    case importApproved(RequestLibraryImport, UUID)
    case duplicateRequest(UUID)
    case openInNewWindowButtonTapped(UUID)
    case savedRequestLoaded(RepeatableRequest)
    case savedRequestLoadedForWindow(RepeatableRequest)
    case savedRequestFailed(String)
    case newRequestButtonTapped
    case newRequestInsideButtonTapped(UUID)
    case curlPasted(CurlCommandParser.Request)
    case newCollectionButtonTapped
    case newCollectionInsideButtonTapped(UUID)
    case renameCollectionButtonTapped(UUID)
    case renameRequestButtonTapped(UUID)
    case nameNewCollection(UUID)
    case collectionNameCommitted(id: UUID, name: String)
    case collectionNameCancelled(id: UUID)
    case deleteCollectionButtonTapped(UUID)
    case deleteRequestButtonTapped(UUID)
    case moveRequested(CollectionTree.Item, CollectionsOutline.Move)
    case revealCollection(UUID)
    case addHeaderButtonTapped
    case removeHeaderButtonTapped(id: UUID)
    case headersPasted([PastedField], into: UUID)
    case headersUndone(RowSwap<HeaderField>)
    case headersEditSettled
    case authEditSettled
    case refreshRequestPicked(UUID?)
    case loginRequestPicked(UUID?)
    case copyAsCURLButtonTapped(UUID)
    case sendButtonTapped(UUID)
    case startProxyAndSendButtonTapped(UUID)
    case sendLoaded(RepeatableRequest, SendEnvironment, startsProxy: Bool)
    case proxyStartFinished(RepeatableRequest, SendEnvironment, spaceId: UUID, failure: String?)
    case sendFinished(failure: String?, refresh: RefreshReport? = nil)
    case mutationFinished(Mutation, WorkspaceMutationCommit, spaceId: UUID)
    case mutationFailed(String)
    case restored(DeletedRequests, WorkspaceMutationCommit)
    case delegate(Delegate)

    @CasePathable
    public enum Delegate: Equatable {
      case openRequest(RepeatableRequest, savedRequestSpaceId: UUID?, destination: UUID? = nil)
      case openRequestInWindow(RepeatableRequest, savedRequestSpaceId: UUID?)
      case openCurl(CurlCommandParser.Request)
      case duplicate(RepeatableRequest, UUID, UUID)
      case requestDeleted(UUID)
      case requestsRestored([UUID])
      case requestRenamed(id: UUID, name: String, spaceId: UUID)
      case collectionRevealed(UUID)
    }
  }

  enum CancelID {
    case library
    case open
    case openInWindow
    case headersWrite
    case authWrite
  }

  @Dependency(\.appShell) var appShell
  @Dependency(\.continuousClock) var clock
  @Dependency(\.date.now) var now
  @Dependency(\.defaultAppStorage) var defaults
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.deletedRequests) var deletedRequests
  @Dependency(\.proxyControl) var proxyControl
  @Dependency(\.requestSender) var requestSender
  @Dependency(\.spaceAccess) var spaceAccess
  @Dependency(\.uuid) var uuid
  @Dependency(WorkspaceStoreClient.self) var workspaceStore

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Scope(state: \.environments, action: \.environments) {
      EnvironmentMenu()
    }
    Scope(state: \.oauthToken, action: \.oauthToken) {
      OAuthToken()
    }
    Reduce { state, action in
      switch action {
      case .environments, .oauthToken:
        return .none

      case .binding(\.headerRows):
        return headersEdited(&state)

      case .binding(\.authDraft):
        return authEdited(&state)

      case let .alert(.presented(.sendConfirmed(request, environment, startsProxy))):
        guard state.sendingRequestID == nil else { return .none }
        if let refusal = refuseUse(&state) {
          return refusal
        }
        state.sendingRequestID = request.id
        return send(request, with: environment, inSpace: state.spaceId, startsProxy: startsProxy)

      case .alert, .binding:
        return .none

      case .addHeaderButtonTapped:
        guard state.headersCollectionID != nil, state.access.canPersistWorkspaceChanges else { return .none }
        state.headerRows.append(HeaderField(id: uuid()))
        return .none

      case let .removeHeaderButtonTapped(id):
        state.headerRows.removeAll { $0.id == id }
        return headersEdited(&state)

      case let .headersPasted(fields, id):
        guard state.headersCollectionID != nil, state.access.canPersistWorkspaceChanges else { return .none }
        state.headerRows.paste(fields, into: id) {
          HeaderField(id: $0 ?? uuid(), name: $1.name, value: $1.value)
        }
        return headersEdited(&state)

      case let .headersUndone(swap):
        guard state.headersCollectionID != nil, state.access.canPersistWorkspaceChanges else { return .none }
        swap.apply(to: &state.headerRows)
        state.detailTab = .headers
        return headersEdited(&state)

      case .headersEditSettled:
        return writeHeaders(&state)

      case .authEditSettled:
        return writeAuth(&state)

      case let .refreshRequestPicked(requestID):
        guard
          let id = state.headersTargetID, state.access.canPersistWorkspaceChanges,
          state.library.refreshRequests[id]?.requestID != requestID
        else { return .none }
        return mutate(
          .refreshSaved,
          in: state.spaceId,
          .setCollectionRefresh(id: id, requestID: requestID, spaceID: state.spaceId),
        )

      case let .loginRequestPicked(requestID):
        guard
          let id = state.headersTargetID, state.access.canPersistWorkspaceChanges,
          let setting = state.library.refreshRequests[id], setting.loginID != requestID
        else { return .none }
        return mutate(
          .refreshSaved,
          in: state.spaceId,
          .setCollectionLogin(id: id, requestID: requestID, spaceID: state.spaceId),
        )

      case let .revealCollection(id):
        state.pendingReveal = id
        return reveal(&state)

      case .task:
        state.expandedCollectionIDs = Self.expandedIDs(spaceId: state.spaceId, defaults: defaults)
        let request = CollectionsRequest(spaceId: state.spaceId)
        return .run { [database] send in
          let library = Fetch(wrappedValue: CollectionsRequest.Value(), request, database: database)
          do {
            try await library.load()
          } catch {
            await send(.libraryFailed(error.localizedDescription))
            return
          }
          for await value in library.latestValues {
            await send(.libraryLoaded(value))
          }
        }
        .cancellable(id: CancelID.library, cancelInFlight: true)

      case let .libraryLoaded(library):
        let removed = Set(state.library.requests.map(\.id)).subtracting(library.requests.map(\.id))
        state.library = library
        if let item = state.deletedItem, !state.lists(item) {
          state.deletedItem = nil
        }
        if let editor = state.collectionEditor, editor.isSaving, state.lists(editor) {
          state.collectionEditor = nil
        }
        var effects = [Effect<Action>]()
        if
          let id = state.headersCollectionID, id == state.headersTargetID, !state.hasUnsavedHeaders,
          state.headerList != library.headers[id] ?? [] {
          state.headerRows = SharedHeaders.rows(state.headerRows, showing: library.headers[id] ?? []) { uuid() }
        }
        if
          let id = state.headersCollectionID, id == state.headersTargetID, !state.hasUnsavedAuth,
          state.authDraft.auth != library.auths[id] {
          state.authDraft = RequestAuthDraft(library.auths[id])
        }
        for id in removed where state.selection != .request(id) {
          effects.append(.send(.delegate(.requestDeleted(id))))
        }
        if case let .request(id) = state.selection, state.request(id) == nil {
          state.selection = nil
          effects.append(.send(.delegate(.requestDeleted(id))))
        }
        effects.append(focus(&state))
        effects.append(reveal(&state))
        effects.append(showRestored(&state))
        return .merge(effects)

      case let .libraryFailed(message):
        state.alert = .collectionsFailed(message)
        return .none

      case let .activeSpaceChanged(spaceId):
        guard spaceId != state.spaceId else { return .none }
        let write = Effect.merge(writeHeaders(&state), writeAuth(&state))
        state.headerRows = []
        state.headersCollectionID = nil
        state.hasUnsavedHeaders = false
        state.authDraft = .init()
        state.hasUnsavedAuth = false
        state.pendingReveal = nil
        state.pendingRestore = nil
        state.deletedItem = nil
        state.spaceId = spaceId
        state.environments.showSpace(spaceId)
        state.library = CollectionsRequest.Value()
        state.expandedCollectionIDs = []
        state.completedDrop = nil
        state.selection = nil
        state.searchText = ""
        state.detailTab = .auth
        state.collectionEditor = nil
        state.alert = nil
        state.pendingFocus = nil
        return .merge(
          .cancel(id: CancelID.library),
          .cancel(id: CancelID.open),
          .cancel(id: CancelID.openInWindow),
          write,
        )

      case let .workspaceAccessChanged(access):
        let wasUnavailable = state.access == .unavailable
        state.access = access
        state.environments.allowEditing(access.canPersistWorkspaceChanges)
        var reopen = Effect<Action>.none
        if wasUnavailable, access != .unavailable, case let .request(id) = state.selection {
          reopen = open(id, &state)
        }
        guard !access.canPersistWorkspaceChanges else { return reopen }
        state.collectionEditor = nil
        loadHeaderRows(&state)
        loadAuthDraft(&state)
        return .merge(
          .cancel(id: CancelID.headersWrite),
          .cancel(id: CancelID.authWrite),
          access == .unavailable ? .merge(.cancel(id: CancelID.open), .cancel(id: CancelID.openInWindow)) : reopen,
        )

      case let .disclosureButtonTapped(id):
        if state.expandedCollectionIDs.contains(id) {
          state.expandedCollectionIDs.remove(id)
        } else {
          state.expandedCollectionIDs.insert(id)
        }
        return saveExpanded(state)

      case let .selectionChanged(selection):
        state.selection = selection
        return .none

      case let .selectionRestored(selection):
        switch selection {
        case let .request(id): state.selection = state.request(id) == nil ? nil : selection
        case let .collection(id): state.selection = state.collection(id) == nil ? nil : selection
        case nil: state.selection = nil
        }
        state.rowToShow = state.selection
        return .none

      case .backButtonTapped:
        state.selection = nil
        return .none

      case let .openRequestButtonTapped(id):
        guard state.request(id) != nil else { return .none }
        guard state.selection != .request(id) else { return open(id, &state) }
        state.selection = .request(id)
        return .none

      case let .importApproved(plan, space):
        guard state.spaceId == space else { return .none }
        if let refusal = refuseChange(&state) {
          return refusal
        }
        state.rowToShow = nil
        return mutate(.imported(plan), in: space, .importRequests(plan, spaceID: space))

      case let .duplicateRequest(id):
        guard let item = state.request(id), state.access.canPersistWorkspaceChanges else { return .none }
        return .run { [database, space = state.spaceId, folder = item.collectionId] send in
          do {
            let original = try await savedRequest(id, in: space, database: database)
            await send(.delegate(.duplicate(original, folder, space)))
          } catch { await send(.savedRequestFailed(error.localizedDescription)) }
        }

      case let .openInNewWindowButtonTapped(id):
        guard state.request(id) != nil else { return .none }
        if let refusal = refuseUse(&state) {
          return refusal
        }
        return .run { [database, spaceId = state.spaceId] send in
          do {
            try await send(.savedRequestLoadedForWindow(savedRequest(id, in: spaceId, database: database)))
          } catch {
            await send(.savedRequestFailed(error.localizedDescription))
          }
        }
        .cancellable(id: CancelID.openInWindow, cancelInFlight: true)

      case let .dropRequests(requests, folder, space, undo):
        guard space == state.spaceId, let first = requests.first, state.collection(folder) != nil else { return .none }
        if let refusal = refuseChange(&state) {
          return refusal
        }
        if undo {
          return mutate(.removedCaptureCopies, in: space, .undoDroppedRequests(requests, collectionID: folder, spaceID: space))
        }
        return mutate(
          .captured(first.id, folder: folder),
          in: space,
          .saveDroppedRequests(requests, collectionID: folder, spaceID: space),
        )

      case let .focusSavedRequest(id):
        state.pendingFocus = id
        return focus(&state)

      case let .savedRequestLoaded(request):
        if let refusal = refuseUse(&state) {
          return refusal
        }
        return .send(.delegate(.openRequest(request, savedRequestSpaceId: state.spaceId)))

      case let .savedRequestLoadedForWindow(request):
        if let refusal = refuseUse(&state) {
          return refusal
        }
        return .send(.delegate(.openRequestInWindow(request, savedRequestSpaceId: state.spaceId)))

      case let .savedRequestFailed(message):
        state.alert = .collectionsFailed(message)
        return .none

      case .newRequestButtonTapped:
        return openNewRequest(&state)

      case let .newRequestInsideButtonTapped(collectionID):
        guard state.collection(collectionID) != nil else { return .none }
        return openNewRequest(in: collectionID, &state)

      case let .curlPasted(curl):
        if let refusal = refuseUse(&state) {
          return refusal
        }
        state.selection = state.selectedCollectionID.map { .collection($0) }
        return .concatenate(
          .cancel(id: CancelID.open),
          .send(.delegate(.openCurl(curl))),
        )

      case .newCollectionButtonTapped:
        return startNewCollection(in: state.selectedCollectionID, &state)

      case let .newCollectionInsideButtonTapped(parentID):
        return startNewCollection(in: parentID, &state)

      case let .renameRequestButtonTapped(id):
        if let refusal = refuseChange(&state) {
          return refusal
        }
        guard let request = state.request(id) else { return .none }
        state.collectionEditor = CollectionEditor(
          id: id,
          mode: .renameRequest,
          name: request.name,
          originalName: request.name,
        )
        return .none

      case let .renameCollectionButtonTapped(id):
        if let refusal = refuseChange(&state) {
          return refusal
        }
        guard let collection = state.library.collections.first(where: { $0.id == id }) else { return .none }
        state.collectionEditor = CollectionEditor(
          id: id,
          mode: .rename,
          name: collection.name,
          originalName: collection.name,
        )
        return .none

      case let .nameNewCollection(id):
        guard state.access.canPersistWorkspaceChanges else { return .none }
        let untitled = String(localized: "Untitled Collection")
        state.searchText = ""
        state.selection = .collection(id)
        state.expandedCollectionIDs.insert(id)
        state.collectionEditor = CollectionEditor(id: id, mode: .rename, name: untitled, originalName: untitled)
        return saveExpanded(state)

      case let .collectionNameCancelled(id):
        guard let editor = state.collectionEditor, editor.id == id, !editor.isSaving else { return .none }
        state.collectionEditor = nil
        if editor.mode == .create, state.selection == .collection(id), state.collection(id) == nil {
          state.selection = nil
        }
        return .none

      case let .collectionNameCommitted(id, typed):
        guard var editor = state.collectionEditor, editor.id == id, !editor.isSaving else { return .none }
        var typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if editor.mode == .renameRequest, typed.isEmpty, let request = state.request(id) {
          typed = request.defaultName
        }
        if editor.mode != .create, typed.isEmpty || typed == editor.originalName {
          state.collectionEditor = nil
          return .none
        }
        if let refusal = refuseChange(&state) {
          state.collectionEditor = nil
          return refusal
        }
        editor.name = typed.isEmpty ? String(localized: "Untitled Collection") : typed
        editor.isSaving = true
        state.collectionEditor = editor
        let spaceId = state.spaceId
        let createdAt = now.timeIntervalSinceReferenceDate
        let isWritten = state.library.collections.contains { $0.id == editor.id }
        let change: WorkspaceWrite =
          switch editor.mode {
          case .create where isWritten:
            .renameCollection(id: editor.id, name: editor.name, spaceID: spaceId)

          case .create:
            .createCollection(
              id: editor.id,
              name: editor.name,
              parentID: editor.parentID,
              spaceID: spaceId,
              createdAt: createdAt,
            )

          case .renameRequest:
            .renameSavedRequest(id: editor.id, name: editor.name, spaceID: spaceId)

          case .rename:
            .renameCollection(id: editor.id, name: editor.name, spaceID: spaceId)
          }
        return mutate(.collectionSaved(editor), in: spaceId, change)

      case let .deleteCollectionButtonTapped(id):
        if let refusal = refuseChange(&state) {
          return refusal
        }
        guard state.collection(id) != nil else { return .none }
        return delete(.collection(id), &state)

      case let .deleteRequestButtonTapped(id):
        if let refusal = refuseChange(&state) {
          return refusal
        }
        guard state.request(id) != nil else { return .none }
        return delete(.request(id), &state)

      case let .moveRequested(item, move):
        if let refusal = refuseChange(&state) {
          return refusal
        }
        return mutate(
          .moved(into: move.collectionID),
          in: state.spaceId,
          .moveCollectionItem(item, toCollection: move.collectionID, index: move.index, spaceID: state.spaceId),
        )

      case let .copyAsCURLButtonTapped(id):
        guard let request = state.request(id), RepeatableRequest.hasAddress(request.urlString) else { return .none }
        if let refusal = refuseUse(&state) {
          return refusal
        }
        return .run { [appShell, database, spaceId = state.spaceId] send in
          do {
            let request = try await savedRequest(id, in: spaceId, database: database)
            let filled = await WorkspaceStoreClient.filled(request, ofSpace: spaceId, database: database)
            await appShell.copyCURL(filled.request, filled.notSet)
          } catch {
            await send(.savedRequestFailed(error.localizedDescription))
          }
        }

      case let .sendButtonTapped(id):
        return loadThenSend(id, startsProxy: false, &state)

      case let .startProxyAndSendButtonTapped(id):
        return loadThenSend(id, startsProxy: true, &state)

      case let .sendLoaded(request, environment, startsProxy):
        if let refusal = refuseUse(&state) {
          state.sendingRequestID = nil
          return refusal
        }
        if let question = environment.question {
          state.sendingRequestID = nil
          state.alert = .sendQuestion(
            question,
            action: .sendConfirmed(request, environment, startsProxy: startsProxy),
          )
          return .none
        }
        return send(request, with: environment, inSpace: state.spaceId, startsProxy: startsProxy)

      case let .proxyStartFinished(request, environment, spaceId, failure):
        if let failure {
          state.sendingRequestID = nil
          state.alert = .proxyStartFailed(failure)
          return .none
        }
        guard spaceId == state.spaceId else {
          if state.sendingRequestID == request.id {
            state.sendingRequestID = nil
          }
          return .none
        }
        if let refusal = refuseUse(&state) {
          state.sendingRequestID = nil
          return refusal
        }
        return send(request, with: environment, inSpace: spaceId, startsProxy: false)

      case let .sendFinished(failure, _):
        state.sendingRequestID = nil
        if let failure {
          state.alert = .sendFailed(failure)
        }
        return .none

      case let .mutationFinished(mutation, commit, spaceId):
        if let message = commit.message {
          state.alert = .collectionsFailed(message)
        }
        guard spaceId == state.spaceId else { return .none }
        switch mutation {
        case let .captured(id, folder):
          guard commit.isSaved else { return .none }
          state.completedDrop = id
          state.expandedCollectionIDs.insert(folder)
          state.expandedCollectionIDs.formUnion(state.tree.containingFolders(of: .collection(folder)))
          state.searchText = ""

        case .removedCaptureCopies:
          return .none

        case let .imported(plan):
          guard commit.isSaved else { return .none }
          return showImport(plan, &state)

        case let .collectionSaved(editor):
          if editor.mode == .create, commit.isSaved {
            state.expandedCollectionIDs.insert(editor.id)
            if let parentID = editor.parentID {
              state.expandedCollectionIDs.insert(parentID)
            }
            state.selection = .collection(editor.id)
          }
          if state.collectionEditor?.selection == editor.selection {
            if commit.isSaved {
              if state.lists(editor) {
                state.collectionEditor = nil
              }
            } else {
              state.collectionEditor?.isSaving = false
            }
          }

          if editor.mode == .renameRequest, commit.isSaved {
            return .send(.delegate(.requestRenamed(id: editor.id, name: editor.name, spaceId: spaceId)))
          }

        case let .moved(collectionID):
          if let collectionID {
            state.expandedCollectionIDs.insert(collectionID)
            state.expandedCollectionIDs.formUnion(state.tree.containingFolders(of: .collection(collectionID)))
          }

        case let .deleted(collections):
          state.expandedCollectionIDs.subtract(collections)
          if !commit.isSaved {
            state.deletedItem = nil
          }

        case .refreshSaved:
          break

        case let .headersSaved(id, list):
          if state.headersCollectionID == id, state.headerList == list {
            state.hasUnsavedHeaders = false
          }

        case let .authSaved(id, auth):
          if state.headersCollectionID == id, state.authDraft.auth == auth {
            state.hasUnsavedAuth = false
          }
        }
        return saveExpanded(state)

      case let .mutationFailed(message):
        state.alert = .collectionsFailed(message)
        state.collectionEditor?.isSaving = false
        state.deletedItem = nil
        return .none

      case let .restored(deleted, commit):
        if let message = commit.message {
          state.alert = .collectionsFailed(message)
        }
        guard deleted.removed.spaceID == state.spaceId, commit.isSaved else { return .none }
        state.deletedItem = nil
        state.pendingRestore = deleted
        return showRestored(&state)

      case .delegate:
        return .none
      }
    }
    .onChange(of: \.headersTargetID) { _, _ in
      Reduce { state, _ in
        let write = Effect.merge(writeHeaders(&state), writeAuth(&state))
        loadHeaderRows(&state)
        loadAuthDraft(&state)
        return write
      }
    }
    .onChange(of: \.selection) { _, selection in
      Reduce { state, action in
        if case .selectionRestored = action {
          return .cancel(id: CancelID.open)
        }
        if state.rowToShow != selection {
          state.rowToShow = nil
        }
        guard case let .request(id) = selection else { return .cancel(id: CancelID.open) }
        guard state.access != .unavailable else { return .none }
        return open(id, &state)
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  private func reveal(_ state: inout State) -> Effect<Action> {
    guard let id = state.pendingReveal, state.collection(id) != nil else { return .none }
    state.pendingReveal = nil
    state.searchText = ""
    state.expandedCollectionIDs.formUnion(state.tree.containingFolders(of: .collection(id)))
    state.selection = .collection(id)
    state.rowToShow = .collection(id)
    return .merge(.send(.delegate(.collectionRevealed(id))), saveExpanded(state))
  }

  private func showImport(_ plan: RequestLibraryImport, _ state: inout State) -> Effect<Action> {
    guard let folder = plan.shownFolder else {
      guard let name = plan.environmentName else { return .none }
      return .run { [appShell] _ in await appShell.environmentImported(name) }
    }
    state.expandedCollectionIDs.formUnion(plan.openedFolderIDs)
    state.pendingReveal = folder.id
    return .merge(
      saveExpanded(state),
      reveal(&state),
      .run { [appShell, count = plan.requestCount] _ in await appShell.requestsImported(count, folder.name) },
    )
  }

  private func loadAuthDraft(_ state: inout State) {
    state.hasUnsavedAuth = false
    state.authDraft = RequestAuthDraft(state.headersTargetID.flatMap { state.library.auths[$0] })
  }

  private func loadHeaderRows(_ state: inout State) {
    state.headersCollectionID = state.headersTargetID
    state.hasUnsavedHeaders = false
    state.headerRows = (state.headersTargetID.flatMap { state.library.headers[$0] } ?? []).map {
      HeaderField(id: uuid(), name: $0.name, value: $0.value)
    }
  }

  private func headersEdited(_ state: inout State) -> Effect<Action> {
    guard state.headersCollectionID != nil else { return .none }
    state.hasUnsavedHeaders = true
    return .run { [clock] send in
      try await clock.sleep(for: .milliseconds(600))
      await send(.headersEditSettled)
    }
    .cancellable(id: CancelID.headersWrite, cancelInFlight: true)
  }

  private func writeHeaders(_ state: inout State) -> Effect<Action> {
    let cancel = Effect<Action>.cancel(id: CancelID.headersWrite)
    guard
      state.hasUnsavedHeaders, let id = state.headersCollectionID,
      state.library.collections.contains(where: { $0.id == id })
    else { return cancel }
    let list = state.headerList
    guard list != state.library.headers[id] ?? [] else {
      state.hasUnsavedHeaders = false
      return cancel
    }
    guard state.access.canPersistWorkspaceChanges else { return cancel }
    return .merge(
      cancel,
      mutate(
        .headersSaved(id, list),
        in: state.spaceId,
        .setCollectionHeaders(id: id, headers: list, spaceID: state.spaceId),
      ),
    )
  }

  private func authEdited(_ state: inout State) -> Effect<Action> {
    guard state.headersCollectionID != nil else { return .none }
    state.hasUnsavedAuth = true
    return .run { [clock] send in
      try await clock.sleep(for: .milliseconds(600))
      await send(.authEditSettled)
    }
    .cancellable(id: CancelID.authWrite, cancelInFlight: true)
  }

  private func writeAuth(_ state: inout State) -> Effect<Action> {
    let cancel = Effect<Action>.cancel(id: CancelID.authWrite)
    guard
      state.hasUnsavedAuth, let id = state.headersCollectionID,
      state.library.collections.contains(where: { $0.id == id }),
      let auth = state.authDraft.writable
    else { return cancel }
    guard auth != state.library.auths[id] else {
      state.hasUnsavedAuth = false
      return cancel
    }
    guard state.access.canPersistWorkspaceChanges else { return cancel }
    return .merge(
      cancel,
      mutate(
        .authSaved(id, auth),
        in: state.spaceId,
        .setCollectionAuth(id: id, auth: auth, spaceID: state.spaceId),
      ),
    )
  }

  private func startNewCollection(in parentID: UUID?, _ state: inout State) -> Effect<Action> {
    if let refusal = refuseChange(&state) {
      return refusal
    }
    state.searchText = ""
    let tree = state.tree
    var opened = state.expandedCollectionIDs
    var visited = Set<UUID>()
    var current = parentID
    while let id = current, visited.insert(id).inserted {
      opened.insert(id)
      current = tree.parent(of: .collection(id))
    }
    state.collectionEditor = CollectionEditor(id: uuid(), mode: .create, name: "", parentID: parentID)
    guard opened != state.expandedCollectionIDs else { return .none }
    state.expandedCollectionIDs = opened
    return saveExpanded(state)
  }

  private func focus(_ state: inout State) -> Effect<Action> {
    guard let id = state.pendingFocus, let request = state.request(id) else { return .none }
    state.pendingFocus = nil
    state.searchText = ""
    state.expandedCollectionIDs.formUnion(state.tree.containingFolders(of: .request(request.id)))
    state.selection = .request(id)
    return saveExpanded(state)
  }

  private func showRestored(_ state: inout State) -> Effect<Action> {
    guard let restored = state.pendingRestore else { return .none }
    let row: CollectionsSelection
    switch restored.removed.item {
    case let .collection(id):
      guard state.collection(id) != nil else { return .none }
      row = .collection(id)

    case let .request(id):
      guard state.request(id) != nil else { return .none }
      row = .request(id)
    }
    state.pendingRestore = nil
    state.expandedCollectionIDs.formUnion(state.tree.containingFolders(of: restored.removed.item))
    state.expandedCollectionIDs.formUnion(restored.shown.expanded)
    if !state.outline.rows.contains(where: { $0.selection == row }) {
      state.searchText = ""
    }
    if let selection = restored.shown.selection {
      state.selection = selection
    } else {
      state.rowToShow = row
    }
    return .merge(.send(.delegate(.requestsRestored(restored.removed.requests.map(\.id)))), saveExpanded(state))
  }

  private func delete(_ item: CollectionTree.Item, _ state: inout State) -> Effect<Action> {
    guard state.deletedItem != item else { return .none }
    state.deletedItem = item
    let shown = state.shown(in: item)
    let spaceId = state.spaceId
    let typed = Effect.merge(writeHeaders(&state), writeAuth(&state))
    return .concatenate(typed, .run { [workspaceStore, spaceAccess, deletedRequests] send in
      let deletion = RequestDeletion(workspaceStore: workspaceStore, spaceAccess: spaceAccess)
      do {
        let (removed, commit) = try await deletion.delete(item, inSpace: spaceId)
        await send(.mutationFinished(.deleted(removed.collections.map(\.id)), commit, spaceId: spaceId))
        if commit.isSaved {
          await deletedRequests.offerUndo(DeletedRequests(removed, shown: shown), deletion)
        }
      } catch {
        await send(.mutationFailed(deletion.failureMessage(for: error, inSpace: spaceId)))
      }
    })
  }

  private func openNewRequest(in destination: UUID? = nil, _ state: inout State) -> Effect<Action> {
    if let refusal = refuseUse(&state) {
      return refusal
    }
    state.selection = (destination ?? state.selectedCollectionID).map { .collection($0) }
    let request = RepeatableRequest(id: uuid(), source: .new, name: "", method: "GET", urlString: "https://")
    return .concatenate(
      .cancel(id: CancelID.open),
      .send(.delegate(.openRequest(request, savedRequestSpaceId: nil, destination: destination))),
    )
  }

  private func open(_ id: UUID, _ state: inout State) -> Effect<Action> {
    if let refusal = refuseUse(&state) {
      return refusal
    }
    return .run { [database, spaceId = state.spaceId] send in
      do {
        try await send(.savedRequestLoaded(savedRequest(id, in: spaceId, database: database)))
      } catch {
        await send(.savedRequestFailed(error.localizedDescription))
      }
    }
    .cancellable(id: CancelID.open, cancelInFlight: true)
  }

  private func refuseChange(_ state: inout State) -> Effect<Action>? {
    guard !state.access.canPersistWorkspaceChanges else { return nil }
    state.alert = .collectionsFailed(WorkspaceMutationError(access: state.access).localizedDescription)
    return refresh(state.spaceId)
  }

  private func refuseUse(_ state: inout State) -> Effect<Action>? {
    guard state.access == .unavailable else { return nil }
    state.alert = .collectionsFailed(WorkspaceMutationError.unavailable.localizedDescription)
    return refresh(state.spaceId)
  }

  private func loadThenSend(_ id: UUID, startsProxy: Bool, _ state: inout State) -> Effect<Action> {
    if let refusal = refuseUse(&state) {
      return refusal
    }
    state.sendingRequestID = id
    return .run { [database, spaceId = state.spaceId] send in
      do {
        let request = try await savedRequest(id, in: spaceId, database: database)
        let environment = await WorkspaceStoreClient.sendEnvironment(
          of: request,
          inSpace: spaceId,
          database: database,
        )
        await send(.sendLoaded(request, environment, startsProxy: startsProxy))
      } catch {
        await send(.sendFinished(failure: error.localizedDescription))
      }
    }
  }

  private func send(
    _ request: RepeatableRequest,
    with environment: SendEnvironment,
    inSpace spaceId: UUID,
    startsProxy: Bool,
  ) -> Effect<Action> {
    if startsProxy {
      return .run { [proxyControl] send in
        let failure = await proxyControl.start()
        await send(.proxyStartFinished(request, environment, spaceId: spaceId, failure: failure))
      }
    }
    let transactionID = uuid()
    return .run { [appShell, requestSender, workspaceStore, database, now, uuid] send in
      let outcome = await workspaceStore.sendWithVariables(
        request,
        transactionID: transactionID,
        inSpace: spaceId,
        environment: environment,
        database: database,
        at: now.timeIntervalSinceReferenceDate,
        newID: { uuid() },
        send: { await requestSender.send($0, true, $1) },
        response: { await requestSender.response($0) },
      )
      await send(.sendFinished(failure: outcome.failure ?? outcome.storeFailure, refresh: outcome.refresh))
      guard outcome.failure == nil, let shown = outcome.transactionID else { return }
      let status = await requestSender.response(shown)?.statusCode
      await appShell.savedRequestSent(request.name, status, shown)
    }
  }

  private func refresh(_ spaceId: UUID) -> Effect<Action> {
    .run { [spaceAccess] _ in await spaceAccess.requestRefresh(spaceId) }
  }

  private func mutate(_ mutation: Mutation, in spaceId: UUID, _ change: WorkspaceWrite) -> Effect<Action> {
    .run { [workspaceStore, spaceAccess] send in
      do {
        _ = try await workspaceStore.write(change)
        await send(.mutationFinished(mutation, spaceAccess.commit(in: spaceId), spaceId: spaceId))
      } catch {
        await send(.mutationFailed(spaceAccess.failureMessage(for: error, in: spaceId)))
      }
    }
  }

  private static func expandedKey(_ spaceId: UUID) -> String {
    "collections.expanded.\(spaceId.uuidString)"
  }

  public static func expandedIDs(spaceId: UUID, defaults: UserDefaults) -> Set<UUID> {
    let stored = defaults.stringArray(forKey: expandedKey(spaceId)) ?? []
    return Set(stored.compactMap(UUID.init(uuidString:)))
  }

  private func saveExpanded(_ state: State) -> Effect<Action> {
    defaults.set(state.expandedCollectionIDs.map(\.uuidString).sorted(), forKey: Self.expandedKey(state.spaceId))
    return .none
  }
}

private func savedRequest(_ id: UUID, in spaceId: UUID, database: any DatabaseReader) async throws -> RepeatableRequest {
  let request = try await database.read { db in try RepeatableRequest.saved(id, in: spaceId, db: db) }
  guard let request else { throw CollectionsError.collectionUnavailable }
  return request
}

extension WorkspaceMutationCommit {
  public var isSaved: Bool {
    if case .rejected = self {
      return false
    }
    return true
  }
}

extension AlertState where Action == CollectionsFeature.Alert {
  static func collectionsFailed(_ message: String) -> Self {
    failure(TextState("Collections Error"), message)
  }

  static func proxyStartFailed(_ message: String) -> Self {
    failure(TextState("Couldn’t Start the Proxy"), message)
  }

  static func sendFailed(_ message: String) -> Self {
    failure(TextState("Couldn’t Send Request"), message)
  }

  private static func failure(_ title: TextState, _ message: String) -> Self {
    AlertState {
      title
    } message: {
      TextState(message)
    }
  }
}

extension CollectionsFeature.State {
  public var topBarSubtitle: String {
    let collections = library.collections.count
    let requests = library.requests.count
    let collectionCount = collections == 1
      ? String(localized: "\(String(collections)) collection")
      : String(localized: "\(String(collections)) collections")
    let requestCount = requests == 1
      ? String(localized: "\(String(requests)) request")
      : String(localized: "\(String(requests)) requests")
    return "\(collectionCount) · \(requestCount)"
  }
}
