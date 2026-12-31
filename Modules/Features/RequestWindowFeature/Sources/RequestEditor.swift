import AppShellClient
import CodeEditorUI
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
public struct RequestEditor {
  public struct CurlImport: Equatable, Sendable {
    public let headerCount: Int
    public let hasBody: Bool

    init(headerCount: Int, hasBody: Bool) {
      self.headerCount = headerCount
      self.hasBody = hasBody
    }

    init(_ request: RepeatableRequest) {
      self.init(headerCount: request.headers.count, hasBody: request.body?.isEmpty == false)
    }
  }

  struct TextOrigin: Equatable {
    var format: CodeEditorFormat
    var contentTypes: [HeaderField]
  }

  public struct LastSend: Equatable, Sendable {
    public let transactionID: UUID
    public var failure: String?
    public var captureResults: [CaptureResult]
    public var captureFailure: String?
    public var captureEnvironment: String?
    public var refresh: RefreshReport?
    public var cancellation: Cancellation?

    public init(
      transactionID: UUID,
      failure: String? = nil,
      captureResults: [CaptureResult] = [],
      captureFailure: String? = nil,
      captureEnvironment: String? = nil,
      refresh: RefreshReport? = nil,
      cancellation: Cancellation? = nil,
    ) {
      self.transactionID = transactionID
      self.failure = failure
      self.captureResults = captureResults
      self.captureFailure = captureFailure
      self.captureEnvironment = captureEnvironment
      self.refresh = refresh
      self.cancellation = cancellation
    }

    public struct Cancellation: Equatable, Sendable {
      public let after: TimeInterval
      public let hasResponse: Bool

      public init(after: TimeInterval, hasResponse: Bool) {
        self.after = after
        self.hasResponse = hasResponse
      }

      public var afterLabel: String {
        after < 1 ? "\(Int((after * 1000).rounded())) ms" : String(format: "%.1f s", after)
      }
    }

    public var isLine: Bool {
      failure != nil || cancellation?.hasResponse == false
    }

    public var isUnanswered: Bool {
      failure != nil || cancellation != nil
    }
  }

  @ObservableState
  public struct State: Equatable, Identifiable {
    public private(set) var id: UUID
    var openedID: UUID
    public private(set) var source: RepeatableRequest.Source
    public private(set) var savedRequestSpaceId: UUID?
    var savedRequestCollectionId: UUID?
    public var requestName: String
    public var method: String
    public var selectedSection: RequestEditorTab?
    public var query: RequestQuery
    public var urlString: String {
      get { query.address }
      set {
        let rows = query.rows
        query.replace(with: newValue)
        if query.rows != rows {
          parametersReplaced += 1
        }
      }
    }

    public var headers: [HeaderField]
    public var bodyString: String {
      get { bodyText }
      set {
        guard !newValue.hasSameBytes(as: bodyText) else { return }
        bodyText = newValue
        if isFormCurrent {
          isFormCurrent = false
          fieldsReplaced += 1
        }
      }
    }

    public var form: RequestForm {
      get { formRows }
      set {
        guard isFormCurrent else { return }
        formRows = newValue
        bodyText = newValue.text
      }
    }

    public var captures: [VariableCapture]
    public var authDraft: RequestAuthDraft = .init()
    public var variablesSpaceId: UUID?
    public var variableValues: [String: String] = [:]
    public var saveLocationID: UUID?
    public var followsSaveLocation: Bool
    public var inheritedHeaders: [InheritedHeadersRequest.Row] = []
    public var inheritedRefresh: InheritedRefreshRequest.Row?
    public var oauthToken: OAuthToken.State = .init()
    public var inheritedAuth: InheritedAuthRequest.Row?
    public var isSending = false
    public internal(set) var offersCancel = false
    var sentAt: Date?
    public var isStartingProxy = false
    public var isSaving = false
    @Presents public var alert: AlertState<Alert>?
    public var appliesRules = true
    public internal(set) var lastSend: LastSend?
    public internal(set) var isResponseOpen = false
    public internal(set) var ignoredCurlOptions: [String] = []
    public var bodyFormat: CodeEditorFormat = .text
    var textOrigin: TextOrigin?
    private var bodyText: String
    private var formRows: RequestForm = .init()
    private var isFormCurrent = false
    public internal(set) var curlImport: CurlImport?
    public var access: SpaceAccess = .personal
    var rowsReplaced = 0
    var parametersReplaced = 0
    var fieldsReplaced = 0
    var originalBody: Data?
    var originalRequest: RepeatableRequest
    var nameBeforeEditing: String?

    public init(request: RepeatableRequest, savedRequestSpaceId: UUID? = nil) {
      @Dependency(\.uuid) var uuid
      id = request.id
      openedID = request.id
      source = request.source
      self.savedRequestSpaceId = savedRequestSpaceId
      requestName = request.name
      method = request.method
      query = RequestQuery(request.urlString)
      originalBody = request.body
      originalRequest = request
      followsSaveLocation = request.source == .new
      bodyText = request.body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
      headers = request.headers.map { HeaderField(id: uuid(), name: $0.name, value: $0.value) }
      captures = request.captures
      authDraft = RequestAuthDraft(request.auth)
      bodyFormat = .detect(body: bodyText, contentType: contentType)
      readForm()
      putBack(request.unchecked)
    }

    private mutating func putBack(_ rows: UncheckedRows) {
      guard !rows.isEmpty else { return }
      @Dependency(\.uuid) var uuid
      query.putBack(rows.parameters)
      headers.putBack(rows.headers) { uuid() }
      formRows.putBack(rows.fields)
      if !rows.fields.isEmpty, readsAsForm || (bodyFormat == .text && contentType == nil) {
        bodyFormat = .form
      }
      originalRequest.unchecked = unchecked
    }

    mutating func readForm() {
      guard !isFormCurrent, RequestForm.problem(in: bodyText) == nil else { return }
      formRows.replace(with: bodyText)
      isFormCurrent = true
    }

    private mutating func replaceBody(with text: String) {
      bodyString = text
      formRows = RequestForm()
      isFormCurrent = false
      readForm()
    }

    var showsFields: Bool {
      bodyFormat == .form && isFormCurrent
    }

    var contentType: String? {
      ownHeaders.first { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value
    }

    mutating func bodyFormatChanged(from old: CodeEditorFormat) {
      @Dependency(\.uuid) var uuid
      let rows = headers.indices.filter { headers[$0].name.caseInsensitiveCompare("Content-Type") == .orderedSame }
      guard let wanted = bodyFormat.contentType else {
        textOrigin = TextOrigin(format: old, contentTypes: rows.map { headers[$0] })
        return
      }
      let origin = old == .text ? textOrigin : nil
      guard origin != TextOrigin(format: bodyFormat, contentTypes: rows.map { headers[$0] }) else { return }
      guard let index = rows.first(where: { headers[$0].enabled }) ?? rows.first else {
        headers.append(HeaderField(id: uuid(), name: "Content-Type", value: wanted))
        return
      }
      guard headers[index].enabled else {
        headers[index].enabled = true
        if !headers[index].value.lowercased().hasPrefix(wanted) {
          headers[index].value = wanted
        }
        return
      }
      if
        let previous = (origin?.format ?? old).contentType, previous != wanted,
        headers[index].value.lowercased().hasPrefix(previous) {
        headers[index].value = wanted
      }
    }

    public init(curl: CurlCommandParser.Request) {
      @Dependency(\.uuid) var uuid
      let request = RepeatableRequest(curl: curl, id: uuid())
      self.init(request: request)
      followsSaveLocation = false
      ignoredCurlOptions = curl.ignoredOptions
      curlImport = CurlImport(request)
    }

    public var hasUnsavedChanges: Bool {
      request != originalRequest
    }

    func isSavedAs(_ other: Self) -> Bool {
      var original = other.originalRequest
      original.name = originalRequest.name
      return original == originalRequest
    }

    func newCollection(_ collection: (UUID) -> UUID?) -> UUID? {
      guard case let .saved(id) = source, let now = collection(id), now != savedRequestCollectionId else { return nil }
      return now
    }

    var sendingID: UUID? {
      isSending ? lastSend?.transactionID : nil
    }

    mutating func cancelSend(hasResponse: Bool = false) {
      guard isSending else { return }
      @Dependency(\.date.now) var now
      let after = sentAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
      isSending = false
      offersCancel = false
      lastSend?.cancellation = LastSend.Cancellation(after: after, hasResponse: hasResponse)
    }

    var leavingItsPlace: Self {
      var moved = self
      moved.cancelSend()
      moved.isStartingProxy = false
      moved.isSaving = false
      return moved
    }

    public mutating func take(_ other: Self) {
      guard other.id == id else { return }
      let openedID = openedID
      let access = access
      let spaceID = variablesSpaceId
      let values = variableValues
      let location = saveLocationID
      let replaced = rowsReplaced
      self = other.leavingItsPlace
      self.openedID = openedID
      (self.access, variablesSpaceId, variableValues, saveLocationID) = (access, spaceID, values, location)
      rowsReplaced = replaced + 1
    }

    mutating func takePlace(of shown: Self) {
      let hasSameRows = query == shown.query && headers == shown.headers && captures == shown.captures
        && formRows == shown.formRows && isFormCurrent == shown.isFormCurrent && originalBody == shown.originalBody
      rowsReplaced = hasSameRows ? shown.rowsReplaced : shown.rowsReplaced + 1
      parametersReplaced = shown.parametersReplaced
      fieldsReplaced = shown.fieldsReplaced
    }

    var inheritedCollectionID: UUID? {
      guard !isEditingSavedRequest, followsSaveLocation else { return nil }
      return saveLocationID
    }

    public var inheritsFromSaveLocation: Bool {
      inheritedCollectionID != nil
    }

    public var inheritedSource: InheritedHeadersRequest.Source? {
      if case let .saved(id) = source {
        return .savedRequest(id)
      }
      guard let collectionID = inheritedCollectionID, let spaceID = variablesSpaceId else { return nil }
      return .collection(collectionID, spaceID: spaceID)
    }

    public func overrides(_ name: String) -> Bool {
      SharedHeaders.isOverridden(name, by: ownHeaders.map(\.name))
    }

    var ownHeaders: [HeaderField] {
      headers.filter { $0.enabled && !$0.name.isEmpty }
    }

    public var auth: RequestAuth? {
      get { authDraft.auth }
      set { authDraft = RequestAuthDraft(newValue) }
    }

    public var effectiveAuth: EffectiveAuth? {
      EffectiveAuth(own: auth, inherited: inheritedAuth?.auth, ownHeaderNames: ownHeaders.map(\.name))
    }

    public var oauth2: RequestAuth.OAuth2? {
      authDraft.kind == .oauth2 ? authDraft.oauth2 : effectiveAuth?.oauth2
    }

    var inheritance: RequestInheritance {
      RequestInheritance(headers: inheritedHeaders.map(\.header), auth: inheritedAuth?.auth)
    }

    var isRefused: Bool {
      savedRequestSpaceId != nil && access == .unavailable
    }

    public var isBinaryBody: Bool {
      guard let originalBody, !originalBody.isEmpty else { return false }
      return String(data: originalBody, encoding: .utf8) == nil
    }

    var binaryBodies: [BinaryBody] {
      get {
        guard let originalBody, isBinaryBody else { return [] }
        return [BinaryBody(data: originalBody)]
      }
      set { originalBody = newValue.first?.data }
    }

    public var canSubmit: Bool {
      var sent = request
      sent.urlString = AddressScheme.completed(urlString) ?? urlString
      return sent.resolvingVariables(variableValues).url != nil && !method.isEmpty
    }

    mutating func completeAddress() {
      guard let address = AddressScheme.completed(urlString) else { return }
      urlString = address
    }

    enum SendProblem: Equatable {
      case noAddress
      case variablesNotSet([String])
    }

    var sendProblem: SendProblem? {
      guard !canSubmit else { return nil }
      let start = urlString.range(of: "://")?.upperBound ?? urlString.startIndex
      let end = urlString[start...].firstIndex { "/?#".contains($0) } ?? urlString.endIndex
      let missing = RequestVariables.names(in: String(urlString[..<end])).filter { variableValues[$0] == nil }
      return missing.isEmpty ? .noAddress : .variablesNotSet(missing)
    }

    var canCopyAsCURL: Bool {
      RepeatableRequest.hasAddress(urlString) && !isRefused
    }

    public var usedVariables: [(name: String, isSet: Bool)] {
      request.inheriting(inheritance).variableNames.map { ($0, variableValues[$0] != nil) }
    }

    public var defaultName: String {
      RepeatableRequest.defaultName(method: method, urlString: urlString)
    }

    public var canSaveChanges: Bool {
      canSubmit && !requestName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var isEditingSavedRequest: Bool {
      if case .saved = source {
        return true
      }
      return false
    }

    private var unchecked: UncheckedRows {
      UncheckedRows(parameters: query.unchecked, headers: headers.unchecked, fields: uncheckedFields)
    }

    private var uncheckedFields: [UncheckedRows.Pair] {
      guard formRows.rows.contains(where: { !$0.enabled }), isForm else { return [] }
      var form = formRows
      if !isFormCurrent, RequestForm.problem(in: bodyText) == nil {
        form.replace(with: bodyText)
      }
      return form.unchecked
    }

    private var isForm: Bool {
      switch bodyFormat {
      case .form: true
      case .json: false
      case .text:
        isFormCurrent || readsAsForm || CodeEditorFormat.detect(body: bodyText, contentType: contentType) == .form
      }
    }

    private var readsAsForm: Bool {
      RequestForm.problem(in: bodyText) == nil
        && (contentType == nil || bodyText.isEmpty || bodyText.contains("="))
    }

    public var request: RepeatableRequest {
      RepeatableRequest(
        id: id,
        source: source,
        name: requestName,
        method: method,
        urlString: urlString,
        headers: ownHeaders.map { OrderedRequestHeader(name: $0.name, value: $0.value) },
        body: bodyData,
        captures: captures.filter(\.isComplete).map {
          VariableCapture(
            id: $0.id,
            variable: $0.variable.trimmingCharacters(in: .whitespaces),
            kind: $0.kind,
            expression: $0.expression.trimmingCharacters(in: .whitespaces),
          )
        },
        auth: auth,
        unchecked: unchecked,
      )
    }

    private var bodyData: Data? {
      if isBinaryBody {
        return originalBody
      }
      if let originalBody, String(data: originalBody, encoding: .utf8)?.hasSameBytes(as: bodyString) == true {
        return originalBody
      }
      return bodyString.isEmpty ? nil : Data(bodyString.utf8)
    }

    mutating func applyRename(id: UUID, name: String, spaceId: UUID) {
      guard source == .saved(id), savedRequestSpaceId == spaceId else { return }
      if requestName == originalRequest.name {
        requestName = name
      }
      originalRequest.name = name
    }

    mutating func markSaved(as savedID: UUID, name: String, in spaceId: UUID, snapshot: RepeatableRequest? = nil) {
      id = savedID
      source = .saved(savedID)
      savedRequestSpaceId = spaceId
      if snapshot == nil || snapshot?.name == requestName {
        requestName = name
      }
      if let snapshot {
        originalRequest = RepeatableRequest(
          id: savedID,
          source: source,
          name: name,
          method: snapshot.method,
          urlString: snapshot.urlString,
          headers: snapshot.headers,
          body: snapshot.body,
          captures: snapshot.captures,
          auth: snapshot.auth,
          unchecked: snapshot.unchecked,
        )
      } else {
        originalRequest = request
      }
    }

    mutating func savedRequestReloaded(_ stored: RepeatableRequest) {
      guard source == stored.source, let spaceId = savedRequestSpaceId, stored != originalRequest else { return }
      let read = Self(request: stored, savedRequestSpaceId: spaceId)
      guard read.originalRequest != originalRequest else { return }
      guard !hasUnsavedChanges else {
        applyRename(id: stored.id, name: stored.name, spaceId: spaceId)
        originalRequest = read.originalRequest
        return
      }
      requestName = read.requestName
      method = read.method
      query = read.query
      headers = read.headers
      replaceBody(with: read.bodyString)
      formRows = read.formRows
      bodyFormat = read.bodyFormat
      textOrigin = nil
      captures = read.captures
      authDraft = read.authDraft
      originalBody = read.originalBody
      originalRequest = read.originalRequest
      rowsReplaced += 1
    }

    mutating func becomeUnsaved() {
      @Dependency(\.uuid) var uuid
      id = uuid()
      source = .new
      savedRequestSpaceId = nil
      guard let collectionId = savedRequestCollectionId else { return }
      savedRequestCollectionId = nil
      saveLocationID = collectionId
      followsSaveLocation = true
    }

    mutating func importCurl(_ curl: CurlCommandParser.Request) {
      @Dependency(\.uuid) var uuid
      let request = RepeatableRequest(curl: curl, id: id)
      followsSaveLocation = false
      if requestName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        requestName = request.name
      }
      method = request.method
      query = RequestQuery(request.urlString)
      headers = request.headers.map { HeaderField(id: uuid(), name: $0.name, value: $0.value) }
      originalBody = nil
      replaceBody(with: request.body.map { String(decoding: $0, as: UTF8.self) } ?? "")
      bodyFormat = .detect(body: bodyString, contentType: contentType)
      textOrigin = nil
      ignoredCurlOptions = curl.ignoredOptions
      curlImport = CurlImport(request)
      rowsReplaced += 1
    }

    mutating func changeParameters(_ change: (inout RequestQuery) -> Void) {
      let address = urlString
      change(&query)
      if urlString != address {
        curlImport = nil
      }
      selectedSection = .params
    }

    mutating func changeHeaders(_ change: (inout [HeaderField]) -> Void) {
      change(&headers)
      selectedSection = .headers
    }

    mutating func changeCaptures(_ change: (inout [VariableCapture]) -> Void) {
      change(&captures)
      selectedSection = .captures
    }

    mutating func changeForm(_ change: (inout RequestForm) -> Void) {
      change(&form)
      selectedSection = .body
    }
  }

  public enum Alert: Equatable, Sendable {
    case sendConfirmed(SendEnvironment, startsProxy: Bool)
  }

  public enum Action: BindableAction, Equatable {
    case alert(PresentationAction<Alert>)
    case binding(BindingAction<State>)
    case addParameterButtonTapped
    case removeParameterButtonTapped(id: RequestQuery.Row.ID)
    case parametersPasted([PastedField], into: RequestQuery.Row.ID)
    case parametersUndone(RowSwap<RequestQuery.Row>)
    case addHeaderButtonTapped
    case removeHeaderButtonTapped(id: UUID)
    case headersPasted([PastedField], into: UUID)
    case headersUndone(RowSwap<HeaderField>)
    case inheritedHeadersTask
    case inheritedHeadersLoaded([InheritedHeadersRequest.Row])
    case inheritedRefreshLoaded(InheritedRefreshRequest.Row?)
    case inheritedAuthLoaded(InheritedAuthRequest.Row?)
    case useInheritedHeaderButtonTapped(name: String)
    case addCaptureButtonTapped
    case removeCaptureButtonTapped(id: UUID)
    case capturesPasted([PastedField], into: UUID)
    case capturesUndone(RowSwap<VariableCapture>)
    case addFieldButtonTapped
    case removeFieldButtonTapped(id: RequestQuery.Row.ID)
    case fieldsPasted([PastedField], into: RequestQuery.Row.ID)
    case fieldsUndone(RowSwap<RequestQuery.Row>)
    case showFieldsButtonTapped
    case removeBodyButtonTapped
    case bodyRemovalUndone(RowSwap<BinaryBody>)
    case copyAsCURLButtonTapped
    case sendButtonTapped
    case sendEnvironmentRead(SendEnvironment, startsProxy: Bool)
    case cancelDelayElapsed(transactionID: UUID)
    case cancelSendButtonTapped(hasResponse: Bool)
    case closeResponseButtonTapped
    case responseSummaryTapped
    case responseDraggedBack
    case sendFinished(transactionID: UUID, failure: String?)
    case refreshFinished(first: UUID, sent: RefreshedSend)
    case capturesFinished(transactionID: UUID, results: [CaptureResult], environment: String?, storeFailure: String?)
    case tabNameCommitted(String)
    case nameFieldFocused
    case nameSubmitted
    case nameCancelled
    case saveChangesButtonTapped
    case changesSaved(RepeatableRequest)
    case changesFailed(String)
    case saveToCollectionButtonTapped
    case startProxyAndSendButtonTapped
    case proxyStartFinished(failure: String?, environment: SendEnvironment? = nil)
    case oauthToken(OAuthToken.Action)
    case delegate(Delegate)

    @CasePathable
    public enum Delegate: Equatable {
      case changesSaved(Bool)
      case saveToCollection(RepeatableRequest)
    }
  }

  enum CancelID: Hashable {
    case cancelDelay
    case inheritedHeaders
    case send(UUID)
  }

  static let cancelDelay: Duration = .milliseconds(500)

  @Dependency(\.appShell) var appShell
  @Dependency(\.continuousClock) var clock
  @Dependency(\.date) var date
  @Dependency(WorkspaceStoreClient.self) var workspaceStore
  @Dependency(\.proxyControl) var proxyControl
  @Dependency(\.requestSender) var requestSender
  @Dependency(\.spaceAccess) var spaceAccess
  @Dependency(\.uuid) var uuid

  public init() {
  }

  public var body: some Reducer<State, Action> {
    Scope(state: \.oauthToken, action: \.oauthToken) {
      OAuthToken()
    }
    BindingReducer()
      .onChange(of: \.urlString) { oldValue, newValue in
        Reduce { state, _ in
          guard let command = Self.curlCommand(in: newValue) else {
            state.curlImport = nil
            return .none
          }
          guard Self.curlCommand(in: oldValue) == nil else { return .none }
          do {
            try state.importCurl(CurlCommandParser.parse(command))
          } catch {
            state.alert = .curlImportFailed(error.localizedDescription)
          }
          return .none
        }
      }
      .onChange(of: \.bodyFormat) { oldValue, _ in
        Reduce { state, action in
          guard case .binding(\.bodyFormat) = action else { return .none }
          state.bodyFormatChanged(from: oldValue)
          if state.bodyFormat == .form {
            state.readForm()
          }
          return .none
        }
      }
    Reduce { state, action in
      switch action {
      case let .alert(.presented(.sendConfirmed(environment, startsProxy))):
        return begin(&state, with: environment, startsProxy: startsProxy)

      case .binding(\.bodyString), .binding(\.form), .binding(\.bodyFormat):
        state.selectedSection = state.selectedSection ?? .body
        return .none

      case .alert, .binding:
        return .none

      case .addParameterButtonTapped:
        state.changeParameters { $0.append() }
        return .none

      case let .removeParameterButtonTapped(id):
        state.changeParameters { $0.rows.removeAll { $0.id == id } }
        return .none

      case let .parametersPasted(fields, id):
        state.changeParameters { $0.paste(fields, into: id) }
        return .none

      case let .parametersUndone(swap):
        state.changeParameters { swap.apply(to: &$0.rows) }
        return .none

      case .addHeaderButtonTapped:
        state.changeHeaders { $0.append(HeaderField(id: uuid())) }
        return .none

      case let .removeHeaderButtonTapped(id):
        state.changeHeaders { $0.removeAll { $0.id == id } }
        return .none

      case let .headersPasted(fields, id):
        state.changeHeaders {
          $0.paste(fields, into: id) { HeaderField(id: $0 ?? uuid(), name: $1.name, value: $1.value) }
        }
        return .none

      case let .headersUndone(swap):
        state.changeHeaders { swap.apply(to: &$0) }
        return .none

      case .inheritedHeadersTask:
        state.inheritedHeaders = []
        state.inheritedRefresh = nil
        state.inheritedAuth = nil
        guard let source = state.inheritedSource else {
          return .cancel(id: CancelID.inheritedHeaders)
        }
        return .run { send in
          @Dependency(\.defaultDatabase) var database
          let rows = Fetch(wrappedValue: [], InheritedHeadersRequest(source: source), database: database)
          let refresh = Fetch(wrappedValue: nil, InheritedRefreshRequest(source: source), database: database)
          let auth = Fetch(wrappedValue: nil, InheritedAuthRequest(source: source), database: database)
          try? await rows.load()
          try? await refresh.load()
          try? await auth.load()
          await withTaskGroup { group in
            group.addTask {
              var shown: InheritedAuthRequest.Row?
              for await value in auth.latestValues where value != shown {
                shown = value
                await send(.inheritedAuthLoaded(value))
              }
            }
            group.addTask {
              for await value in rows.latestValues {
                await send(.inheritedHeadersLoaded(value))
              }
            }
            group.addTask {
              var shown: InheritedRefreshRequest.Row?
              for await value in refresh.latestValues where value != shown {
                shown = value
                await send(.inheritedRefreshLoaded(value))
              }
            }
          }
        }
        .cancellable(id: CancelID.inheritedHeaders, cancelInFlight: true)

      case let .inheritedRefreshLoaded(row):
        state.inheritedRefresh = row
        return .none

      case let .inheritedAuthLoaded(row):
        state.inheritedAuth = row
        return .none

      case let .inheritedHeadersLoaded(rows):
        state.inheritedHeaders = rows
        return .none

      case let .useInheritedHeaderButtonTapped(name):
        state.headers.removeAll { $0.enabled && SharedHeaders.isOverridden(name, by: [$0.name]) }
        return .none

      case .addCaptureButtonTapped:
        state.changeCaptures { $0.append(VariableCapture(id: uuid())) }
        return .none

      case let .removeCaptureButtonTapped(id):
        state.changeCaptures { $0.removeAll { $0.id == id } }
        return .none

      case let .capturesPasted(fields, id):
        state.changeCaptures { rules in
          let kind = rules.first { $0.id == id }?.kind ?? .jsonPath
          rules.paste(fields, into: id) {
            VariableCapture(id: $0 ?? uuid(), variable: $1.name, kind: kind, expression: $1.value)
          }
        }
        return .none

      case let .capturesUndone(swap):
        state.changeCaptures { swap.apply(to: &$0) }
        return .none

      case .addFieldButtonTapped:
        state.changeForm { $0.append() }
        return .none

      case let .removeFieldButtonTapped(id):
        state.changeForm { $0.rows.removeAll { $0.id == id } }
        return .none

      case let .fieldsPasted(fields, id):
        state.changeForm { $0.paste(fields, into: id) }
        return .none

      case let .fieldsUndone(swap):
        state.changeForm { swap.apply(to: &$0.rows) }
        return .none

      case .showFieldsButtonTapped:
        state.readForm()
        state.selectedSection = .body
        return .none

      case .removeBodyButtonTapped:
        state.binaryBodies = []
        state.selectedSection = .body
        return .none

      case let .bodyRemovalUndone(swap):
        swap.apply(to: &state.binaryBodies)
        state.selectedSection = .body
        return .none

      case .copyAsCURLButtonTapped:
        guard state.canCopyAsCURL else { return .none }
        return copyAsCURL(state)

      case .sendButtonTapped:
        return askThenSend(&state, startsProxy: false)

      case let .sendEnvironmentRead(environment, startsProxy):
        guard let question = environment.question else {
          return begin(&state, with: environment, startsProxy: startsProxy)
        }
        guard state.canSubmit, !state.isSending, !state.isStartingProxy else { return .none }
        state.alert = .sendQuestion(question, action: .sendConfirmed(environment, startsProxy: startsProxy))
        return .none

      case let .cancelDelayElapsed(transactionID):
        guard state.sendingID == transactionID else { return .none }
        state.offersCancel = true
        return .none

      case let .cancelSendButtonTapped(hasResponse):
        state.isStartingProxy = false
        guard let transactionID = state.sendingID else { return .none }
        state.cancelSend(hasResponse: hasResponse)
        return .merge(.cancel(id: CancelID.cancelDelay), .cancel(id: CancelID.send(transactionID)))

      case .closeResponseButtonTapped:
        state.isResponseOpen = false
        return .none

      case .responseDraggedBack, .responseSummaryTapped:
        state.isResponseOpen = state.lastSend != nil
        return .none

      case let .refreshFinished(first, sent):
        guard endSend(first, state: &state) else { return .none }
        state.lastSend = LastSend(transactionID: sent.transactionID, failure: sent.failure, refresh: sent.refresh)
        return .cancel(id: CancelID.cancelDelay)

      case let .sendFinished(transactionID, failure):
        guard endSend(transactionID, state: &state) else { return .none }
        state.lastSend?.failure = failure
        return .cancel(id: CancelID.cancelDelay)

      case let .capturesFinished(transactionID, results, environment, storeFailure):
        guard state.lastSend?.transactionID == transactionID else { return .none }
        state.lastSend?.captureResults = results
        state.lastSend?.captureEnvironment = environment
        state.lastSend?.captureFailure = storeFailure
        return .none

      case let .tabNameCommitted(typed):
        guard !state.isSaving, !state.isEditingSavedRequest || state.access.canPersistWorkspaceChanges else { return .none }
        state.requestName = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return state.isEditingSavedRequest ? .send(.nameSubmitted) : .none

      case .nameFieldFocused:
        state.nameBeforeEditing = state.requestName
        return .none

      case .nameCancelled:
        if state.isEditingSavedRequest {
          state.requestName = state.originalRequest.name
        } else if let name = state.nameBeforeEditing {
          state.requestName = name
        }
        return .none

      case .nameSubmitted, .saveChangesButtonTapped:
        let rename = action == .nameSubmitted
        guard !state.isSaving else { return .none }
        if rename {
          guard state.isEditingSavedRequest else { return .none }
          let name = state.requestName.trimmingCharacters(in: .whitespacesAndNewlines)
          state.requestName = name.isEmpty
            ? RepeatableRequest.defaultName(method: state.originalRequest.method, urlString: state.originalRequest.urlString)
            : name
          guard state.requestName != state.originalRequest.name else { return .none }
        }
        guard
          case let .saved(id) = state.source,
          rename || state.canSaveChanges,
          let spaceId = state.savedRequestSpaceId
        else { return .send(.delegate(.changesSaved(false))) }
        guard state.access.canPersistWorkspaceChanges else {
          state.alert = .savingChangesFailed(WorkspaceMutationError(access: state.access).localizedDescription)
          return .merge(
            .run { [spaceAccess] _ in await spaceAccess.requestRefresh(spaceId) },
            .send(.delegate(.changesSaved(false))),
          )
        }
        state.isSaving = true
        if !rename {
          state.completeAddress()
        }
        var request = rename ? state.originalRequest : state.request
        if rename {
          request.name = state.requestName
        }
        let change: WorkspaceWrite = rename
          ? .renameSavedRequest(id: id, name: request.name, spaceID: spaceId)
          : .updateSavedRequest(id: id, request: request, spaceID: spaceId)
        return .run { [workspaceStore, spaceAccess, request] send in
          do {
            _ = try await workspaceStore.write(change)
            let commit = await spaceAccess.commit(in: spaceId)
            if let message = commit.message {
              await send(.changesFailed(message))
            } else {
              await send(.changesSaved(request))
            }
          } catch {
            await send(.changesFailed(spaceAccess.failureMessage(for: error, in: spaceId)))
          }
        }

      case let .changesSaved(request):
        state.isSaving = false
        state.originalRequest = request
        return .send(.delegate(.changesSaved(true)))

      case let .changesFailed(message):
        state.isSaving = false
        state.alert = .savingChangesFailed(message)
        return .send(.delegate(.changesSaved(false)))

      case .saveToCollectionButtonTapped:
        state.completeAddress()
        return .send(.delegate(.saveToCollection(state.request)))

      case .startProxyAndSendButtonTapped:
        return askThenSend(&state, startsProxy: true)

      case let .proxyStartFinished(failure, environment):
        guard state.isStartingProxy else { return .none }
        state.isStartingProxy = false
        if let failure {
          state.alert = .startingProxyFailed(failure)
          return .none
        }
        return send(&state, with: environment)

      case .delegate, .oauthToken:
        return .none
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  private func copyAsCURL(_ state: State) -> Effect<Action> {
    let request = state.request
    let collectionID = state.inheritedCollectionID
    let spaceID = state.variablesSpaceId
    return .run { [appShell] _ in
      @Dependency(\.defaultDatabase) var database
      let filled = await WorkspaceStoreClient.filled(
        request,
        inCollection: collectionID,
        ofSpace: spaceID,
        database: database,
      )
      await appShell.copyCURL(filled.request, filled.notSet)
    }
  }

  private func askThenSend(_ state: inout State, startsProxy: Bool) -> Effect<Action> {
    guard state.canSubmit, !state.isSending, !state.isStartingProxy else { return .none }
    state.completeAddress()
    guard
      let spaceId = state.variablesSpaceId, RequestSafety.canChangeData(method: state.method), !state.isRefused
    else { return begin(&state, with: nil, startsProxy: startsProxy) }
    return .run { [request = state.request] send in
      @Dependency(\.defaultDatabase) var database
      let environment = await WorkspaceStoreClient.sendEnvironment(of: request, inSpace: spaceId, database: database)
      await send(.sendEnvironmentRead(environment, startsProxy: startsProxy))
    }
  }

  private func begin(
    _ state: inout State,
    with environment: SendEnvironment?,
    startsProxy: Bool,
  ) -> Effect<Action> {
    guard state.canSubmit, !state.isSending, !state.isStartingProxy else { return .none }
    guard startsProxy, !state.isRefused else { return send(&state, with: environment) }
    state.isStartingProxy = true
    return .run { [proxyControl] send in
      await send(.proxyStartFinished(failure: proxyControl.start(), environment: environment))
    }
  }

  private func send(_ state: inout State, with environment: SendEnvironment?) -> Effect<Action> {
    guard state.canSubmit, !state.isSending else { return .none }
    if let spaceId = state.savedRequestSpaceId, state.isRefused {
      state.alert = .sendingFailed(WorkspaceMutationError.unavailable.localizedDescription)
      return .run { [spaceAccess] _ in await spaceAccess.requestRefresh(spaceId) }
    }
    state.isSending = true
    state.sentAt = date.now
    let transactionID = uuid()
    state.lastSend = LastSend(transactionID: transactionID)
    state.isResponseOpen = true
    let request = state.request
    let typedName = state.requestName.trimmingCharacters(in: .whitespacesAndNewlines)
    let requestName = typedName.isEmpty ? state.defaultName : typedName
    let appliesRules = state.appliesRules
    let spaceId = state.variablesSpaceId
    let inheritedCollectionID = state.inheritedCollectionID
    return .run { [date, requestSender, workspaceStore, uuid] send in
      let outgoing = await request.inheriting(
        Self.inheritance(by: request, inCollection: inheritedCollectionID, ofSpace: spaceId)
      )
      var sitsInCollection = inheritedCollectionID != nil
      if case .saved = request.source {
        sitsInCollection = true
      }
      let usesEnvironment = sitsInCollection || !outgoing.variableNames.isEmpty || !request.captures.isEmpty
      var environmentID = environment?.id
      if environment == nil, usesEnvironment {
        environmentID = await Self.selectedEnvironment(inSpace: spaceId)
      }
      var sent = RefreshedSend(transactionID: transactionID)
      let plan = await Self.refreshPlan(
        by: request,
        inCollection: inheritedCollectionID,
        ofSpace: spaceId,
        environment: environmentID,
        auth: outgoing.attachedAuth,
      )
      if let plan {
        @Dependency(\.defaultDatabase) var database
        sent = await workspaceStore.sendRefreshing(
          outgoing,
          plan: plan,
          transactionID: transactionID,
          inSpace: spaceId,
          environment: environmentID,
          database: database,
          at: date.now.timeIntervalSinceReferenceDate,
          newID: { uuid() },
          send: { await requestSender.send($0, appliesRules, $1) },
          response: { await requestSender.response($0) },
        )
      } else {
        let values = outgoing.variableNames.isEmpty
          ? [:]
          : await Self.variableValues(inSpace: spaceId, environment: environmentID)
        sent.failure = await requestSender.send(outgoing.resolvingVariables(values), appliesRules, transactionID)
      }
      let isTaken = await Self.report(
        sent.refresh == nil
          ? .sendFinished(transactionID: transactionID, failure: sent.failure)
          : .refreshFinished(first: transactionID, sent: sent),
        to: send,
      )
      guard isTaken else {
        if sent.refresh == nil || sent.refresh?.outcome == .resent {
          await requestSender.cancel(sent.transactionID)
        }
        return
      }
      guard sent.failure == nil, !request.captures.isEmpty else { return }
      let shown = sent.transactionID
      var outcome = await VariableSend.extract(request.captures, from: requestSender.response(shown))
      outcome.storeFailure = await workspaceStore.storeCaptured(
        outcome,
        from: requestName,
        inSpace: spaceId,
        environment: environmentID,
        at: date.now.timeIntervalSinceReferenceDate,
        newID: { uuid() },
      )
      await send(.capturesFinished(
        transactionID: shown,
        results: outcome.results,
        environment: Self.environmentName(environmentID),
        storeFailure: outcome.storeFailure,
      ))
    }
    .cancellable(id: CancelID.send(transactionID))
    .merge(with: offerCancel(of: transactionID))
  }

  private func offerCancel(of transactionID: UUID) -> Effect<Action> {
    .run { [clock] send in
      try await clock.sleep(for: Self.cancelDelay)
      await send(.cancelDelayElapsed(transactionID: transactionID))
    }
    .cancellable(id: CancelID.cancelDelay, cancelInFlight: true)
  }

  @MainActor
  private static func report(_ finished: Action, to send: Send<Action>) -> Bool {
    guard !Task.isCancelled else { return false }
    send(finished)
    return true
  }

  private func endSend(_ transactionID: UUID, state: inout State) -> Bool {
    guard state.sendingID == transactionID else { return false }
    state.isSending = false
    state.offersCancel = false
    return true
  }

  private static func variableValues(
    inSpace spaceId: UUID?,
    environment environmentID: UUID?,
  ) async -> [String: String] {
    @Dependency(\.defaultDatabase) var database
    return await WorkspaceStoreClient.variableValues(inSpace: spaceId, environment: environmentID, database: database)
  }

  private static func selectedEnvironment(inSpace spaceId: UUID?) async -> UUID? {
    guard spaceId != nil else { return nil }
    @Dependency(\.defaultDatabase) var database
    return await WorkspaceStoreClient.selectedEnvironment(inSpace: spaceId, database: database)
  }

  private static func environmentName(_ id: UUID?) async -> String? {
    guard let id else { return nil }
    @Dependency(\.defaultDatabase) var database
    return await WorkspaceStoreClient.environmentName(id, database: database)
  }

  private static func inheritance(
    by request: RepeatableRequest,
    inCollection collectionID: UUID?,
    ofSpace spaceId: UUID?,
  ) async -> RequestInheritance {
    if case .saved = request.source {
      @Dependency(\.defaultDatabase) var database
      return await WorkspaceStoreClient.inheritance(bySavedRequest: request, database: database)
    }
    guard let collectionID, let spaceId else { return RequestInheritance() }
    @Dependency(\.defaultDatabase) var database
    return await WorkspaceStoreClient.inheritance(inCollection: collectionID, ofSpace: spaceId, database: database)
  }

  private static func refreshPlan(
    by request: RepeatableRequest,
    inCollection collectionID: UUID?,
    ofSpace spaceId: UUID?,
    environment environmentID: UUID?,
    auth: RequestAuth?,
  ) async -> RefreshPlan? {
    var savedID: UUID?
    if case let .saved(id) = request.source {
      savedID = id
    }
    guard savedID != nil || (collectionID != nil && spaceId != nil) || auth?.kind == .oauth2 else { return nil }
    @Dependency(\.defaultDatabase) var database
    return await WorkspaceStoreClient.refreshPlan(
      forSavedRequest: savedID,
      inCollection: collectionID,
      ofSpace: spaceId,
      environment: environmentID,
      auth: auth,
      database: database,
    )
  }

  static func curlCommand(in text: String) -> String? {
    var searchRange = text.startIndex ..< text.endIndex
    while let match = text.range(of: "curl", range: searchRange) {
      let candidate = String(text[match.lowerBound...])
      if CurlCommandParser.looksLikeCurl(candidate) {
        return candidate
      }
      searchRange = match.upperBound ..< text.endIndex
    }
    return nil
  }
}

extension AlertState where Action == RequestEditor.Alert {
  static func savingChangesFailed(_ message: String) -> Self {
    failure(TextState("Couldn’t Save Changes"), message)
  }

  static func savingRequestFailed(_ message: String) -> Self {
    failure(TextState("Couldn’t Save Request"), message)
  }

  static func curlImportFailed(_ message: String) -> Self {
    failure(TextState("Couldn’t Import curl Command"), message)
  }

  static func startingProxyFailed(_ message: String) -> Self {
    failure(TextState("Couldn’t Start the Proxy"), message)
  }

  static func sendingFailed(_ message: String) -> Self {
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
