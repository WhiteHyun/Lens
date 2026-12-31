import AppShellClient
import CodeEditorUI
import ComposableArchitecture
import EnvironmentsFeature
import Foundation
import LensDatabase
import LensFoundation
import ProxyControlClient
import ProxyEngine
import RequestSenderClient
import SpaceAccessClient
import SQLiteData
import Testing
import WorkspaceStoreClient
@testable import RequestWindowFeature

@MainActor
struct RequestEditorTests {
  private let sentAt: Date = .init(timeIntervalSinceReferenceDate: 100)

  private let chromeCommand = """
    curl 'https://api.example.com/v1/items?page=2' \\
      -H 'accept: application/json' \\
      -b 'sid=1' \\
      --data-raw '{"name":"Lens"}' \\
      -L --compressed
    """

  @Test
  func `pasting curl into the URL field fills the whole editor`() async {
    let store = makeStore(newRequest())

    await store.send(.binding(.set(\.urlString, chromeCommand))) {
      $0.method = "POST"
      $0.urlString = "https://api.example.com/v1/items?page=2"
      $0.followsSaveLocation = false
      $0.requestName = "POST /v1/items"
      $0.headers = [
        HeaderField(id: UUID(0), name: "accept", value: "application/json"),
        HeaderField(id: UUID(1), name: "Accept-Encoding", value: "gzip, deflate, br"),
        HeaderField(id: UUID(2), name: "Cookie", value: "sid=1"),
        HeaderField(id: UUID(3), name: "Content-Type", value: "application/x-www-form-urlencoded"),
      ]
      $0.bodyString = #"{"name":"Lens"}"#
      $0.ignoredCurlOptions = ["-L"]
      $0.bodyFormat = .json
      $0.curlImport = RequestEditor.CurlImport(headerCount: 4, hasBody: true)
      $0.rowsReplaced = 1
    }
  }

  @Test
  func `curl pasted after the placeholder scheme is still imported`() async {
    let store = makeStore(newRequest())

    await store.send(.binding(.set(\.urlString, "https://curl -X DELETE https://example.com/1"))) {
      $0.method = "DELETE"
      $0.urlString = "https://example.com/1"
      $0.followsSaveLocation = false
      $0.requestName = "DELETE /1"
      $0.curlImport = RequestEditor.CurlImport(headerCount: 0, hasBody: false)
      $0.rowsReplaced = 1
    }
  }

  @Test
  func `pasting curl replaces a binary captured body and keeps a typed name`() async {
    let store = makeStore(RepeatableRequest(
      id: UUID(100),
      source: .transaction,
      name: "Upload",
      method: "PUT",
      urlString: "https://example.com/upload",
      body: Data([0xFF, 0xFE]),
    ))
    #expect(store.state.isBinaryBody)

    await store.send(.binding(.set(\.urlString, "curl https://example.com/new -d 'x=1'"))) {
      $0.method = "POST"
      $0.urlString = "https://example.com/new"
      $0.headers = [HeaderField(id: UUID(0), name: "Content-Type", value: "application/x-www-form-urlencoded")]
      $0.originalBody = nil
      $0.bodyString = "x=1"
      $0.readForm()
      $0.bodyFormat = .form
      $0.curlImport = RequestEditor.CurlImport(headerCount: 1, hasBody: true)
      $0.rowsReplaced = 1
    }
    #expect(!store.state.isBinaryBody)
  }

  @Test
  func `unsupported curl keeps the pasted text and says why, once`() async {
    let store = makeStore(newRequest())
    let pasted = "curl https://e.com -F 'file=@a.png'"

    await store.send(.binding(.set(\.urlString, pasted))) {
      $0.urlString = pasted
      $0.alert = .curlImportFailed(CurlCommandParser.ParseError.unsupportedOption("-F").localizedDescription)
    }
    await store.send(.alert(.dismiss)) {
      $0.alert = nil
    }
    await store.send(.binding(.set(\.urlString, pasted + " "))) {
      $0.urlString = pasted + " "
    }
  }

  @Test
  func `editing the address after a curl paste drops the curl note`() async {
    let store = makeStore(newRequest())
    await store.send(.binding(.set(\.urlString, "curl https://example.com/a -H 'x: 1'"))) {
      $0.method = "GET"
      $0.urlString = "https://example.com/a"
      $0.requestName = "GET /a"
      $0.followsSaveLocation = false
      $0.headers = [HeaderField(id: UUID(0), name: "x", value: "1")]
      $0.curlImport = RequestEditor.CurlImport(headerCount: 1, hasBody: false)
      $0.rowsReplaced = 1
    }

    await store.send(.binding(.set(\.urlString, "https://example.com/b"))) {
      $0.urlString = "https://example.com/b"
      $0.curlImport = nil
    }
  }

  @Test
  func `choosing JSON adds its Content-Type and Form replaces it`() async {
    let store = makeStore(newRequest())

    await store.send(.binding(.set(\.bodyFormat, .json))) {
      $0.bodyFormat = .json
      $0.selectedSection = .body
      $0.headers = [HeaderField(id: UUID(0), name: "Content-Type", value: "application/json")]
    }
    await store.send(.binding(.set(\.bodyFormat, .form))) {
      $0.bodyFormat = .form
      $0.headers[0].value = "application/x-www-form-urlencoded"
    }
    await store.send(.binding(.set(\.bodyFormat, .text))) {
      $0.bodyFormat = .text
      $0.textOrigin = RequestEditor.TextOrigin(format: .form, contentTypes: $0.headers)
    }
    await store.send(.binding(.set(\.bodyFormat, .json))) {
      $0.bodyFormat = .json
      $0.headers[0].value = "application/json"
    }
  }

  @Test(arguments: [
    ("application/x-www-form-urlencoded", #"{"a":1}"#, .json),
    ("application/json; charset=utf-8", "{}", .json),
    (nil, "{}", .json),
    ("application/x-www-form-urlencoded", "a=1", .form),
  ] as [(String?, String, CodeEditorFormat)])
  func `a look at the text changes no Content-Type`(contentType: String?, body: String, format: CodeEditorFormat) async {
    let store = makeStore(RepeatableRequest(
      id: UUID(99),
      source: .transaction,
      name: "",
      method: "POST",
      urlString: "https://example.com",
      headers: contentType.map { [OrderedRequestHeader(name: "Content-Type", value: $0)] } ?? [],
      body: Data(body.utf8),
    ))
    #expect(store.state.bodyFormat == format)
    await store.send(.binding(.set(\.bodyFormat, .text))) {
      $0.bodyFormat = .text
      $0.selectedSection = .body
      $0.textOrigin = RequestEditor.TextOrigin(format: format, contentTypes: $0.headers)
    }
    await store.send(.binding(.set(\.bodyFormat, format))) { $0.bodyFormat = format }
    #expect(!store.state.hasUnsavedChanges)
  }

  @Test
  func `the Content-Type of a pasted curl command stays after a look at the text`() async {
    let store = makeStore(newRequest())
    store.exhaustivity = .off
    await store.send(.binding(.set(\.urlString, #"curl https://example.com/x -d '{"a":1}'"#)))
    #expect(store.state.bodyFormat == .json)
    #expect(store.state.contentType == "application/x-www-form-urlencoded")
    await store.send(.binding(.set(\.bodyFormat, .text)))
    await store.send(.binding(.set(\.bodyFormat, .json)))
    #expect(store.state.contentType == "application/x-www-form-urlencoded")
  }

  @Test
  func `a form's Content-Type typed by hand stays when the body turns out to be JSON`() async {
    let store = makeStore(newRequest())
    store.exhaustivity = .off
    let typed = HeaderField(id: UUID(50), name: "Content-Type", value: "application/x-www-form-urlencoded")
    await store.send(.binding(.set(\.headers, [typed])))
    await store.send(.binding(.set(\.bodyFormat, .json)))
    expectNoDifference(store.state.headers, [typed])

    await store.send(.binding(.set(\.bodyFormat, .text)))
    await store.send(.binding(.set(\.bodyFormat, .json)))
    expectNoDifference(store.state.headers, [typed])
  }

  @Test(arguments: [
    (CodeEditorFormat.json, "application/json; charset=utf-8"),
    (.json, "application/json-patch+json"),
    (.form, "application/x-www-form-urlencoded; charset=EUC-KR"),
  ])
  func `a Content-Type edited while the body is text stays as typed`(format: CodeEditorFormat, typed: String) async {
    let store = makeStore(newRequest())
    store.exhaustivity = .off
    await store.send(.binding(.set(\.bodyFormat, format)))
    await store.send(.binding(.set(\.bodyFormat, .text)))
    await store.send(.binding(.set(\.headers[0].value, typed)))
    await store.send(.binding(.set(\.bodyFormat, format)))
    #expect(store.state.contentType == typed)
  }

  @Test
  func `a Content-Type removed while the body is text is added again`() async {
    let store = makeStore(newRequest())
    store.exhaustivity = .off
    await store.send(.binding(.set(\.bodyFormat, .json)))
    await store.send(.binding(.set(\.bodyFormat, .text)))
    await store.send(.binding(.set(\.headers, [])))
    await store.send(.binding(.set(\.bodyFormat, .json)))
    #expect(store.state.contentType == "application/json")
  }

  @Test
  func `a Content-Type typed by hand stays`() async {
    let store = makeStore(RepeatableRequest(
      id: UUID(99),
      source: .new,
      name: "",
      method: "POST",
      urlString: "https://example.com",
      headers: [OrderedRequestHeader(name: "content-type", value: "application/vnd.api+xml")],
    ))
    #expect(store.state.bodyFormat == .text)

    await store.send(.binding(.set(\.bodyFormat, .json))) {
      $0.bodyFormat = .json
      $0.selectedSection = .body
    }
  }

  @Test
  func `choosing a format checks an unchecked Content-Type again`() async {
    let store = makeStore(newRequest())
    await store.send(.binding(.set(\.bodyFormat, .json))) {
      $0.bodyFormat = .json
      $0.selectedSection = .body
      $0.headers = [HeaderField(id: UUID(0), name: "Content-Type", value: "application/json")]
    }
    let left = [HeaderField(id: UUID(0), name: "Content-Type", value: "application/json", enabled: false)]
    await store.send(.binding(.set(\.headers, left))) { $0.headers = left }

    await store.send(.binding(.set(\.bodyFormat, .form))) {
      $0.bodyFormat = .form
      $0.headers[0].enabled = true
      $0.headers[0].value = "application/x-www-form-urlencoded"
    }
  }

  @Test
  func `a captured JSON body opens as JSON, byte for byte`() {
    let body = Data(#"{"b":1,"a":2}"#.utf8)
    let store = makeStore(RepeatableRequest(
      id: UUID(99),
      source: .transaction,
      name: "",
      method: "POST",
      urlString: "https://example.com",
      headers: [OrderedRequestHeader(name: "Content-Type", value: "application/json")],
      body: body,
    ))
    #expect(store.state.bodyFormat == .json)
    #expect(store.state.request.body == body)
  }

  @Test
  func `ordinary URL edits are left alone`() async {
    let store = makeStore(newRequest())

    await store.send(.binding(.set(\.urlString, "https://curl.se"))) {
      $0.urlString = "https://curl.se"
    }
  }

  @Test
  func `a send applies the Space's rules by default and not once the toggle is off`() async {
    let sends = LockIsolated<[Send]>([])
    let store = makeStore(newRequest(url: "https://example.com/a")) {
      $0.requestSender = .recording(sends)
    }

    await send(store, transactionID: UUID(0))
    await store.send(.binding(.set(\.appliesRules, false))) {
      $0.appliesRules = false
    }
    await send(store, transactionID: UUID(1))

    #expect(sends.value.map(\.appliesRules) == [true, false])
  }

  @Test
  func `each send remembers the transaction id Lens captured it under`() async {
    let sends = LockIsolated<[Send]>([])
    let store = makeStore(newRequest(url: "https://example.com/orders")) {
      $0.requestSender = .recording(sends)
    }

    await send(store, transactionID: UUID(0))
    await send(store, transactionID: UUID(1))

    #expect(sends.value.map(\.transactionID) == [UUID(0), UUID(1)])
    #expect(store.state.lastSend == RequestEditor.LastSend(transactionID: UUID(1)))
  }

  @Test
  func `a failed send shows its error in the response area, not an alert`() async {
    let store = makeStore(newRequest(url: "https://example.com/orders")) {
      $0.requestSender.send = { _, _, _ in "Start Lens’s proxy before sending requests." }
    }

    await store.send(.sendButtonTapped) {
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(0))
      $0.isResponseOpen = true
    }
    await store.receive(\.sendFinished) {
      $0.isSending = false
      $0.lastSend?.failure = "Start Lens’s proxy before sending requests."
    }
  }

  @Test
  func `a send opens the response, which closes to one line and opens from it again`() async {
    let store = makeStore(newRequest(url: "https://example.com/orders")) {
      $0.requestSender = .recording(LockIsolated<[Send]>([]))
    }

    await store.send(.responseSummaryTapped)

    await store.send(.sendButtonTapped) {
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(0))
      $0.isResponseOpen = true
    }
    await store.receive(\.sendFinished) {
      $0.isSending = false
    }
    await store.send(.closeResponseButtonTapped) {
      $0.isResponseOpen = false
    }
    await store.send(.responseSummaryTapped) {
      $0.isResponseOpen = true
    }
    await store.send(.closeResponseButtonTapped) {
      $0.isResponseOpen = false
    }
    await store.send(.responseDraggedBack) {
      $0.isResponseOpen = true
    }
    await store.send(.closeResponseButtonTapped) {
      $0.isResponseOpen = false
    }
    await store.send(.sendButtonTapped) {
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(1))
      $0.isResponseOpen = true
    }
    await store.receive(\.sendFinished) {
      $0.isSending = false
    }
  }

  @Test
  func `a binary body is sent as captured, not as placeholder text`() async {
    let body = Data([0x00, 0xFF, 0xFE])
    let sends = LockIsolated<[Send]>([])
    let store = makeStore(RepeatableRequest(
      id: UUID(401),
      source: .transaction,
      name: "Binary",
      method: "POST",
      urlString: "https://api.example.com/upload",
      body: body,
    )) {
      $0.requestSender = .recording(sends)
    }

    await send(store, transactionID: UUID(0))

    #expect(sends.value.map(\.request.body) == [body])
  }

  @Test
  func `an unchanged empty body stays empty in a send and in Save to Collection`() async {
    let sends = LockIsolated<[Send]>([])
    let request = RepeatableRequest(
      id: UUID(402),
      source: .transaction,
      name: "Empty upload",
      method: "POST",
      urlString: "https://api.example.com/upload",
      body: Data(),
    )
    let store = makeStore(request) {
      $0.requestSender = .recording(sends)
    }

    await send(store, transactionID: UUID(0))
    await store.send(.saveToCollectionButtonTapped)
    await store.receive(.delegate(.saveToCollection(request)))

    #expect(sends.value.first?.request.body == Data())
  }

  @Test
  func `a request in an unavailable Space can't send its credentials`() async {
    let refreshes = LockIsolated<[UUID]>([])
    let spaceID = UUID(393)
    var state = editorState(savedRequest(UUID(394)), savedIn: spaceID)
    state.access = .unavailable
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .unavailable },
        requestRefresh: { id in refreshes.withValue { $0.append(id) } },
      )
    }

    await store.send(.sendButtonTapped) {
      $0.alert = .sendingFailed(WorkspaceMutationError.unavailable.localizedDescription)
    }

    #expect(refreshes.value == [spaceID])
  }

  @Test
  func `Send writes the scheme before an address typed without one, and typing doesn't`() async {
    let sends = LockIsolated<[Send]>([])
    let store = makeStore(newRequest()) {
      $0.requestSender = .recording(sends)
    }
    expectNoDifference(store.state.sendProblem, .noAddress)

    await store.send(.binding(.set(\.urlString, "api.example.com/users"))) {
      $0.urlString = "api.example.com/users"
    }
    expectNoDifference(store.state.sendProblem, nil)
    await store.send(.sendButtonTapped) {
      $0.urlString = "https://api.example.com/users"
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(0))
      $0.isResponseOpen = true
    }
    await store.receive(\.sendFinished) {
      $0.isSending = false
    }

    expectNoDifference(sends.value.map(\.request.urlString), ["https://api.example.com/users"])
  }

  @Test
  func `a request is saved with the scheme its address was typed without`() async {
    let store = makeStore(newRequest(url: "localhost:3000/users"))

    await store.send(.saveToCollectionButtonTapped) {
      $0.urlString = "http://localhost:3000/users"
    }
    await store.receive(.delegate(.saveToCollection(newRequest(url: "http://localhost:3000/users"))))
  }

  @Test
  func `an unchecked header is left out of the request`() async {
    let headers = [
      OrderedRequestHeader(name: "Accept", value: "application/json"),
      OrderedRequestHeader(name: "Authorization", value: "Bearer {{mine}}"),
    ]
    let store = makeStore(RepeatableRequest(
      id: UUID(99),
      source: .new,
      name: "",
      method: "GET",
      urlString: "https://example.com",
      headers: headers,
    ))
    #expect(store.state.overrides("authorization"))
    expectNoDifference(store.state.usedVariables.map(\.name), ["mine"])

    var rows = store.state.headers
    rows[1].enabled = false
    await store.send(.binding(.set(\.headers, rows))) {
      $0.headers[1].enabled = false
    }
    expectNoDifference(store.state.request.headers, [headers[0]])
    expectNoDifference(store.state.request.unchecked.headers, [
      UncheckedRows.Header(position: 1, name: "Authorization", value: "Bearer {{mine}}")
    ])
    #expect(!store.state.overrides("authorization"))
    #expect(store.state.usedVariables.isEmpty)
    #expect(store.state.hasUnsavedChanges)

    await store.send(.useInheritedHeaderButtonTapped(name: "Authorization"))
  }

  @Test
  func `a viewer can send an edited saved request but not overwrite it`() async throws {
    let database = try LensDatabase.makeTemporary()
    let stored = try await insertSavedRequest(name: "Original", into: database)
    let refreshes = LockIsolated<[UUID]>([])
    let sends = LockIsolated<[Send]>([])
    var state = editorState(stored.request, savedIn: Space.defaultID)
    state.access = .viewer
    state.requestName = "Local edit"
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.requestSender = .recording(sends)
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .viewer },
        requestRefresh: { id in refreshes.withValue { $0.append(id) } },
      )
    }

    await store.send(.saveChangesButtonTapped) {
      $0.alert = .savingChangesFailed(WorkspaceMutationError.readOnly.localizedDescription)
    }
    await store.receive(.delegate(.changesSaved(false)))
    await send(store, transactionID: UUID(0))

    #expect(refreshes.value == [Space.defaultID])
    #expect(sends.value.map(\.request.name) == ["Local edit"])
    #expect(try await storedName(stored.id, in: database) == "Original")
  }

  @Test
  func `a save iCloud rejects as read only isn't reported as saved`() async throws {
    let database = try LensDatabase.makeTemporary()
    let stored = try await insertSavedRequest(name: "Server original", into: database)
    var state = editorState(stored.request, savedIn: Space.defaultID)
    state.access = .editor
    state.requestName = "Optimistic edit"
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .editor },
        requestRefresh: { _ in },
        workspaceMutationCommitted: { _ in
          try? await database.write { db in try SavedRequest.upsert { stored.row }.execute(db) }
          return .viewer
        },
      )
    }

    await store.send(.saveChangesButtonTapped) {
      $0.isSaving = true
    }
    await store.receive(\.changesFailed) {
      $0.isSaving = false
      $0.alert = .savingChangesFailed(WorkspaceMutationError.readOnly.localizedDescription)
    }
    await store.receive(.delegate(.changesSaved(false)))

    #expect(try await storedName(stored.id, in: database) == "Server original")
  }

  @Test
  func `a save that hasn't synchronized stays open with the change saved on this Mac`() async throws {
    let database = try LensDatabase.makeTemporary()
    let stored = try await insertSavedRequest(name: "Before", into: database)
    var state = editorState(stored.request, savedIn: Space.defaultID)
    state.access = .editor
    state.requestName = "Saved locally"
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .editor },
        requestRefresh: { _ in },
        workspaceMutationSettlement: { _ in .pending("The network is unavailable.") },
      )
    }

    await store.send(.saveChangesButtonTapped) {
      $0.isSaving = true
    }
    await store.receive(\.changesFailed) {
      $0.isSaving = false
      $0.alert = .savingChangesFailed(
        "The change was saved on this Mac but has not synchronized yet. The network is unavailable."
      )
    }
    await store.receive(.delegate(.changesSaved(false)))

    #expect(try await storedName(stored.id, in: database) == "Saved locally")
  }

  @Test
  func `edits stay unsaved until the saved request holds them`() async throws {
    let database = try LensDatabase.makeTemporary()
    let stored = try await insertSavedRequest(name: "Original", into: database)
    let store = TestStore(initialState: editorState(stored.request, savedIn: Space.defaultID)) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.spaceAccess = .personal
    }

    #expect(!store.state.hasUnsavedChanges)
    await store.send(.binding(.set(\.requestName, "Changed"))) { $0.requestName = "Changed" }
    #expect(store.state.hasUnsavedChanges)
    await store.send(.binding(.set(\.requestName, "Original"))) { $0.requestName = "Original" }
    #expect(!store.state.hasUnsavedChanges)
    await store.send(.binding(.set(\.requestName, "Saved change"))) { $0.requestName = "Saved change" }
    await store.send(.saveChangesButtonTapped) { $0.isSaving = true }
    let saved = store.state.request
    await store.receive(\.changesSaved) {
      $0.isSaving = false
      $0.originalRequest = saved
    }
    await store.receive(.delegate(.changesSaved(true)))
    #expect(!store.state.hasUnsavedChanges)
    await store.send(.binding(.set(\.urlString, "https://example.com/unsaved"))) {
      $0.urlString = "https://example.com/unsaved"
    }
    #expect(store.state.hasUnsavedChanges)
    let storedURL = try await database.read { db in try SavedRequest.find(stored.id).fetchOne(db)?.urlString }
    #expect(storedURL == stored.request.urlString)
  }

  @Test
  func `Return in a saved title commits only the name even with an incomplete URL`() async throws {
    let database = try LensDatabase.makeTemporary()
    let stored = try await insertSavedRequest(name: "Original", into: database)
    var state = editorState(stored.request, savedIn: Space.defaultID)
    state.urlString = "https://"
    state.requestName = "  Updated  "
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.spaceAccess = .personal
    }
    await store.send(.nameSubmitted) {
      $0.isSaving = true
      $0.requestName = "Updated"
    }
    await store.receive(\.changesSaved) {
      $0.isSaving = false
      $0.originalRequest.name = "Updated"
    }
    await store.receive(.delegate(.changesSaved(true)))
    var expected = stored.row
    expected.name = "Updated"
    let row = try await database.read { db in try SavedRequest.find(stored.id).fetchOne(db) }
    #expect(row == expected)
    #expect(store.state.urlString == "https://")
    #expect(store.state.hasUnsavedChanges)
    await store.send(.binding(.set(\.urlString, stored.request.urlString))) { $0.urlString = stored.request.urlString }
    #expect(!store.state.hasUnsavedChanges)
    await store.send(.binding(.set(\.requestName, "  "))) { $0.requestName = "  " }
    let fallback = store.state.defaultName
    await store.send(.nameSubmitted) {
      $0.requestName = fallback
      $0.isSaving = true
    }
    await store.receive(\.changesSaved) {
      $0.isSaving = false
      $0.originalRequest.name = fallback
    }
    await store.receive(.delegate(.changesSaved(true)))
    await store.send(.binding(.set(\.requestName, "Discard"))) { $0.requestName = "Discard" }
    await store.send(.nameCancelled) { $0.requestName = fallback }
  }

  @Test
  func `Esc in a new request's name brings back the name it had`() async {
    let store = makeStore(newRequest())
    await store.send(.nameFieldFocused) { $0.nameBeforeEditing = "" }
    await store.send(.binding(.set(\.requestName, "Orders"))) { $0.requestName = "Orders" }
    await store.send(.nameFieldFocused) { $0.nameBeforeEditing = "Orders" }
    await store.send(.binding(.set(\.requestName, "Orders v2"))) { $0.requestName = "Orders v2" }
    await store.send(.nameCancelled) { $0.requestName = "Orders" }
  }

  @Test
  func `Start Proxy and Send says why the proxy couldn't start, and sends nothing`() async {
    let sends = LockIsolated<[Send]>([])
    let store = makeStore(newRequest(url: "https://example.com/orders")) {
      $0.proxyControl.start = { "Port 9090 is in use." }
      $0.requestSender = .recording(sends)
    }

    await store.send(.startProxyAndSendButtonTapped) {
      $0.isStartingProxy = true
    }
    await store.receive(\.proxyStartFinished) {
      $0.isStartingProxy = false
      $0.alert = .startingProxyFailed("Port 9090 is in use.")
    }

    #expect(sends.value.isEmpty)
  }

  @Test
  func `Start Proxy and Send sends the request once the proxy runs`() async {
    let sends = LockIsolated<[Send]>([])
    let store = makeStore(newRequest(url: "https://example.com/orders")) {
      $0.proxyControl.start = { nil }
      $0.requestSender = .recording(sends)
    }

    await store.send(.startProxyAndSendButtonTapped) {
      $0.isStartingProxy = true
    }
    await store.receive(\.proxyStartFinished) {
      $0.isStartingProxy = false
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(0))
      $0.isResponseOpen = true
    }
    await store.receive(\.sendFinished) {
      $0.isSending = false
    }

    #expect(sends.value.map(\.transactionID) == [UUID(0)])
  }

  @Test
  func `Start Proxy and Send starts no proxy for a request that can't be sent`() async {
    let starts = LockIsolated(0)
    let store = makeStore(newRequest()) {
      $0.proxyControl.start = {
        starts.withValue { $0 += 1 }
        return nil
      }
    }

    await store.send(.startProxyAndSendButtonTapped)

    #expect(starts.value == 0)
  }

  @Test
  func `a change to an environment that asks is sent once the person says so, and to that environment`() async throws {
    let sends = LockIsolated<[Send]>([])
    let (database, prod, dev) = try await askingDatabase()
    let store = variablesStore(changeRequest(), database: database, sends: sends)
    let environment = askingEnvironment(prod)
    let question = try AlertState<RequestEditor.Alert>.sendQuestion(
      #require(environment.question),
      action: .sendConfirmed(environment, startsProxy: false),
    )

    await store.send(.sendButtonTapped)
    await store.receive(\.sendEnvironmentRead) { $0.alert = question }
    await store.send(.alert(.dismiss)) { $0.alert = nil }
    #expect(sends.value.isEmpty)

    await store.send(.sendButtonTapped)
    await store.receive(\.sendEnvironmentRead) { $0.alert = question }
    try await database.write { db in try RequestEnvironmentStore.select(dev, inSpace: Space.defaultID, db: db) }
    await store.send(.alert(.presented(.sendConfirmed(environment, startsProxy: false)))) {
      $0.alert = nil
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(0))
      $0.isResponseOpen = true
    }
    await store.receive(\.sendFinished) { $0.isSending = false }
    #expect(sends.value.map(\.request.urlString) == ["https://api.example.com/orders"])
  }

  @Test
  func `a change to an environment that doesn't ask goes out by itself`() async throws {
    let sends = LockIsolated<[Send]>([])
    let (database, _, dev) = try await askingDatabase()
    try await database.write { db in try RequestEnvironmentStore.select(dev, inSpace: Space.defaultID, db: db) }
    let store = variablesStore(changeRequest(), database: database, sends: sends)

    await store.send(.sendButtonTapped)
    await store.receive(\.sendEnvironmentRead) {
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(0))
      $0.isResponseOpen = true
    }
    await store.receive(\.sendFinished) { $0.isSending = false }
    #expect(sends.value.map(\.request.urlString) == ["https://dev.example.com/orders"])
  }

  @Test
  func `Start Proxy and Send asks before it starts the proxy`() async throws {
    let sends = LockIsolated<[Send]>([])
    let starts = LockIsolated(0)
    let (database, prod, _) = try await askingDatabase()
    let store = variablesStore(changeRequest(), database: database, sends: sends)
    store.dependencies.proxyControl.start = {
      starts.withValue { $0 += 1 }
      return nil
    }
    let environment = askingEnvironment(prod)
    let question = try AlertState<RequestEditor.Alert>.sendQuestion(
      #require(environment.question),
      action: .sendConfirmed(environment, startsProxy: true),
    )

    await store.send(.startProxyAndSendButtonTapped)
    await store.receive(\.sendEnvironmentRead) { $0.alert = question }
    #expect(starts.value == 0)

    await store.send(.alert(.presented(.sendConfirmed(environment, startsProxy: true)))) {
      $0.alert = nil
      $0.isStartingProxy = true
    }
    await store.receive(\.proxyStartFinished) {
      $0.isStartingProxy = false
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(0))
      $0.isResponseOpen = true
    }
    await store.receive(\.sendFinished) { $0.isSending = false }
    #expect(starts.value == 1)
    #expect(sends.value.map(\.request.urlString) == ["https://api.example.com/orders"])
  }

  private func changeRequest() -> RepeatableRequest {
    RepeatableRequest(id: UUID(99), source: .new, name: "", method: "POST", urlString: "{{baseUrl}}/orders")
  }

  private func askingEnvironment(_ id: UUID) -> SendEnvironment {
    SendEnvironment(
      id: id,
      question: .init(environmentName: "Prod", request: "POST https://api.example.com/orders"),
    )
  }

  private func askingDatabase() async throws -> (database: any DatabaseWriter, prod: UUID, dev: UUID) {
    let database = try LensDatabase.makeTemporary()
    let prod = UUID(800)
    let dev = UUID(801)
    try await database.write { db in
      for (id, name, value) in [(prod, "Prod", "https://api.example.com"), (dev, "Dev", "https://dev.example.com")] {
        try RequestEnvironmentStore.save(id: id, name: name, inSpace: Space.defaultID, db: db)
        try RequestVariableStore.set(
          id: UUID(),
          name: "baseUrl",
          value: value,
          isSecret: false,
          inSpace: Space.defaultID,
          environment: id,
          at: 0,
          db: db,
        )
      }
      try RequestEnvironmentStore.select(prod, inSpace: Space.defaultID, db: db)
    }
    return (database, prod, dev)
  }

  private func backofficeDatabase() async throws -> (database: any DatabaseWriter, users: UUID) {
    let database = try LensDatabase.makeTemporary()
    let users = UUID(701)
    try await database.write { db in
      try CollectionStore.createCollection(id: UUID(700), name: "Backoffice", parentID: nil, inSpace: Space.defaultID, db: db)
      try CollectionStore.createCollection(id: users, name: "Users", parentID: UUID(700), inSpace: Space.defaultID, db: db)
      try CollectionHeaderStore.setHeaders(
        [OrderedRequestHeader(name: "X-Tenant", value: "acme")],
        forCollection: UUID(700),
        db: db,
      )
      try CollectionHeaderStore.setHeaders(
        [OrderedRequestHeader(name: "Authorization", value: "Bearer {{token}}")],
        forCollection: users,
        db: db,
      )
      try RequestVariableStore.set(
        id: UUID(702),
        name: "token",
        value: "abc123",
        isSecret: true,
        inSpace: Space.defaultID,
        environment: nil,
        at: 0,
        db: db,
      )
    }
    return (database, users)
  }

  @Test
  func `a new request is sent with the headers of the collection the chip names`() async throws {
    let (database, users) = try await backofficeDatabase()
    let sends = LockIsolated<[Send]>([])
    var state = editorState(newRequest(url: "https://backoffice.example.com/users/7"))
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = users
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.requestSender = .recording(sends)
    }

    await send(store, transactionID: UUID(0))

    #expect(sends.value.first?.request.headers == [
      OrderedRequestHeader(name: "X-Tenant", value: "acme"),
      OrderedRequestHeader(name: "Authorization", value: "Bearer abc123"),
    ])
    #expect(store.state.request.headers.isEmpty)
  }

  @Test
  func `Copy as cURL has what Send hands over for the request as edited`() async throws {
    let (database, users) = try await backofficeDatabase()
    try await database.write { db in
      try RequestAuthStore.setAuth(
        .apiKey(name: "api_key", value: "{{token}}", placement: .query),
        forCollection: UUID(700),
        db: db,
      )
    }
    let sends = LockIsolated<[Send]>([])
    let copies = LockIsolated<[RepeatableRequest]>([])
    var state = editorState(newRequest(url: "https://backoffice.example.com/users/7"))
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = users
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.requestSender = .recording(sends)
      $0.appShell.copyCURL = { request, _ in copies.withValue { $0.append(request) } }
    }
    await store.send(.binding(.set(\.urlString, "https://backoffice.example.com/users/{{id}}"))) {
      $0.urlString = "https://backoffice.example.com/users/{{id}}"
    }

    await store.send(.copyAsCURLButtonTapped)
    await store.finish()
    #expect(sends.value.isEmpty)
    let copied = try #require(copies.value.first)
    expectNoDifference(copied.urlString, "https://backoffice.example.com/users/{{id}}?api_key=abc123")
    expectNoDifference(copied.headers, [
      OrderedRequestHeader(name: "X-Tenant", value: "acme"),
      OrderedRequestHeader(name: "Authorization", value: "Bearer abc123"),
    ])
  }

  @Test
  func `Copy as cURL and Send put the same request together`() async throws {
    let (database, users) = try await backofficeDatabase()
    let sends = LockIsolated<[Send]>([])
    let copies = LockIsolated<[RepeatableRequest]>([])
    var state = editorState(RepeatableRequest(
      id: UUID(99),
      source: .new,
      name: "Rename",
      method: "PATCH",
      urlString: "https://backoffice.example.com/users/7",
      headers: [OrderedRequestHeader(name: "Content-Type", value: "application/json")],
      body: Data(#"{"by":"{{token}}","name":"{{name}}"}"#.utf8),
    ))
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = users
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.requestSender = .recording(sends)
      $0.appShell.copyCURL = { request, _ in copies.withValue { $0.append(request) } }
    }
    store.exhaustivity = .off

    await store.send(.copyAsCURLButtonTapped)
    await store.send(.sendButtonTapped)
    await store.receive(\.sendFinished)
    await store.finish()

    #expect(copies.value.count == 1)
    expectNoDifference(copies.value, sends.value.map(\.request))
  }

  @Test
  func `Copy as cURL asks nothing for an environment that asks before a send`() async throws {
    let sends = LockIsolated<[Send]>([])
    let copies = LockIsolated<[String]>([])
    let (database, _, _) = try await askingDatabase()
    let store = variablesStore(changeRequest(), database: database, sends: sends)
    store.dependencies.appShell.copyCURL = { request, _ in copies.withValue { $0.append(request.urlString) } }

    await store.send(.copyAsCURLButtonTapped)
    await store.finish()

    expectNoDifference(copies.value, ["https://api.example.com/orders"])
    #expect(sends.value.isEmpty)
  }

  @Test
  func `Copy as cURL is off without an address, and for a saved request whose Space can't be used`() async {
    #expect(!editorState(newRequest()).canCopyAsCURL)
    #expect(!editorState(newRequest(url: " ")).canCopyAsCURL)
    #expect(editorState(newRequest(url: "{{baseUrl}}")).canCopyAsCURL)
    var saved = editorState(savedRequest(UUID(1)), savedIn: Space.defaultID)
    #expect(saved.canCopyAsCURL)
    saved.access = .unavailable
    #expect(!saved.canCopyAsCURL)

    let store = makeStore(newRequest()) {
      $0.appShell.copyCURL = { _, _ in Issue.record("There is nothing to copy") }
    }
    await store.send(.copyAsCURLButtonTapped)
    await store.finish()
  }

  @Test
  func `a new request is sent with the auth setting of the collection the chip names`() async throws {
    let (database, users) = try await backofficeDatabase()
    try await database.write { db in
      try RequestAuthStore.setAuth(
        .apiKey(name: "X-API-Key", value: "{{token}}", placement: .header),
        forCollection: UUID(700),
        db: db,
      )
    }
    let sends = LockIsolated<[Send]>([])
    var state = editorState(newRequest(url: "https://backoffice.example.com/users/7"))
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = users
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.requestSender = .recording(sends)
    }

    await send(store, transactionID: UUID(0))

    #expect(sends.value.first?.request.headers == [
      OrderedRequestHeader(name: "X-API-Key", value: "abc123"),
      OrderedRequestHeader(name: "X-Tenant", value: "acme"),
      OrderedRequestHeader(name: "Authorization", value: "Bearer abc123"),
    ])
    #expect(store.state.request.auth == nil)
  }

  @Test
  func `the request's own auth setting is sent instead, and is part of what Save keeps`() async throws {
    let (database, users) = try await backofficeDatabase()
    try await database.write { db in
      try RequestAuthStore.setAuth(
        .apiKey(name: "X-API-Key", value: "{{token}}", placement: .header),
        forCollection: UUID(700),
        db: db,
      )
    }
    let sends = LockIsolated<[Send]>([])
    var state = editorState(newRequest(url: "https://backoffice.example.com/users/7"))
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = users
    #expect(!state.hasUnsavedChanges)
    state.auth = RequestAuth.none
    #expect(state.hasUnsavedChanges)
    #expect(state.request.auth == RequestAuth.none)
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.requestSender = .recording(sends)
    }

    await send(store, transactionID: UUID(0))

    #expect(sends.value.first?.request.headers == [
      OrderedRequestHeader(name: "X-Tenant", value: "acme"),
      OrderedRequestHeader(name: "Authorization", value: "Bearer abc123"),
    ])
  }

  @Test
  func `the editor lists what the chip's collection shares, and what the request overrides`() async throws {
    let (database, users) = try await backofficeDatabase()
    var state = editorState(newRequest(url: "https://backoffice.example.com/users/{{id}}"))
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = users
    state.variableValues = ["token": "abc123"]
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
    }
    #expect(store.state.inheritedSource == .collection(users, spaceID: Space.defaultID))

    let rows = [
      InheritedHeadersRequest.Row(
        header: InheritedHeader(name: "X-Tenant", value: "acme", collectionID: UUID(700)),
        collectionName: "Backoffice",
      ),
      InheritedHeadersRequest.Row(
        header: InheritedHeader(name: "Authorization", value: "Bearer {{token}}", collectionID: users),
        collectionName: "Users",
      ),
    ]
    let task = await store.send(.inheritedHeadersTask)
    await store.receive(\.inheritedHeadersLoaded) { $0.inheritedHeaders = rows }
    #expect(store.state.usedVariables.map(\.name) == ["id", "token"])
    #expect(store.state.usedVariables.map(\.isSet) == [false, true])

    try await database.write { db in
      try CollectionHeaderStore.setHeaders([], forCollection: UUID(700), db: db)
    }
    await store.receive(\.inheritedHeadersLoaded) { $0.inheritedHeaders = [rows[1]] }
    await task.cancel()

    let own = [HeaderField(id: UUID(50), name: "authorization", value: "Bearer mine")]
    await store.send(.binding(.set(\.headers, own))) { $0.headers = own }
    #expect(store.state.overrides("Authorization"))
    await store.send(.useInheritedHeaderButtonTapped(name: "Authorization")) { $0.headers = [] }
    #expect(!store.state.overrides("Authorization"))
  }

  @Test
  func `the editor names the auth setting its collection gives it, and its own goes instead`() async throws {
    let (database, users) = try await backofficeDatabase()
    try await database.write { db in
      try CollectionHeaderStore.setHeaders([], forCollection: users, db: db)
      try RequestAuthStore.setAuth(.bearer(token: "{{token}}"), forCollection: UUID(700), db: db)
    }
    var state = editorState(newRequest(url: "https://backoffice.example.com/users"))
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = users
    state.variableValues = ["token": "abc123"]
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off

    let inherited = InheritedAuthRequest.Row(
      auth: InheritedAuth(auth: .bearer(token: "{{token}}"), collectionID: UUID(700)),
      collectionName: "Backoffice",
    )
    let task = await store.send(.inheritedHeadersTask)
    await store.receive(\.inheritedAuthLoaded) { $0.inheritedAuth = inherited }
    #expect(store.state.effectiveAuth
      == EffectiveAuth(auth: .bearer(token: "{{token}}"), collectionID: UUID(700)))
    #expect(store.state.effectiveAuth?.header?.value == "Bearer {{token}}")
    #expect(store.state.usedVariables.map(\.name) == ["token"])

    let own = [HeaderField(id: UUID(50), name: "authorization", value: "Bearer mine")]
    await store.send(.binding(.set(\.headers, own)))
    #expect(store.state.effectiveAuth?.isReplacedByHeader == true)
    #expect(store.state.usedVariables.isEmpty)
    await store.send(.binding(.set(\.headers, [])))

    var draft = RequestAuthDraft()
    draft.kind = .apiKey
    draft.keyName = "api_key"
    draft.keyValue = "{{key}}"
    draft.placement = .query
    await store.send(.binding(.set(\.authDraft, draft)))
    #expect(store.state.effectiveAuth?.collectionID == nil)
    #expect(store.state.effectiveAuth?.queryName(addedTo: store.state.urlString) == "api_key")
    #expect(store.state.request.auth == .apiKey(name: "api_key", value: "{{key}}", placement: .query))
    #expect(store.state.usedVariables.map(\.name) == ["key"])
    #expect(store.state.hasUnsavedChanges)

    try await database.write { db in try RequestAuthStore.setAuth(nil, forCollection: UUID(700), db: db) }
    await store.receive(\.inheritedAuthLoaded) { $0.inheritedAuth = nil }
    await task.cancel()
  }

  @Test
  func `a request that takes no shared headers lists none`() async {
    var state = editorState(newRequest())
    state.inheritedHeaders = [
      .init(header: InheritedHeader(name: "X-Tenant", value: "acme", collectionID: UUID(700)), collectionName: "Backoffice")
    ]
    let store = TestStore(initialState: state) { RequestEditor() }
    #expect(store.state.inheritedSource == nil)

    await store.send(.inheritedHeadersTask) { $0.inheritedHeaders = [] }
  }

  @Test
  func `a request opened from Traffic takes no shared headers until a collection is picked`() async throws {
    let (database, users) = try await backofficeDatabase()
    let sends = LockIsolated<[Send]>([])
    let captured = RepeatableRequest(
      id: UUID(710),
      source: .transaction,
      name: "",
      method: "GET",
      urlString: "https://api.thirdparty.com/items",
    )
    var state = editorState(captured)
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = users
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.requestSender = .recording(sends)
    }

    await send(store, transactionID: UUID(0))
    #expect(sends.value.first?.request.headers.isEmpty == true)

    await store.send(.binding(.set(\.followsSaveLocation, true))) { $0.followsSaveLocation = true }
    await send(store, transactionID: UUID(1))
    #expect(sends.value.last?.request.headers.map(\.name) == ["X-Tenant", "Authorization"])
  }

  @Test
  func `a pasted curl command stops a new request following the chip`() throws {
    var state = editorState(newRequest())
    #expect(state.followsSaveLocation)
    try withDependencies {
      $0.uuid = .incrementing
    } operation: {
      try state.importCurl(CurlCommandParser.parse("curl https://api.thirdparty.com/items"))
    }
    #expect(!state.followsSaveLocation)
  }

  @Test
  func `a saved request takes its own collection's headers, and its own header wins`() async throws {
    let (database, users) = try await backofficeDatabase()
    let id = UUID(720)
    let request = RepeatableRequest(
      id: id,
      source: .saved(id),
      name: "Activity",
      method: "GET",
      urlString: "https://backoffice.example.com/users/7/activities",
      headers: [OrderedRequestHeader(name: "authorization", value: "Bearer captured")],
    )
    let headersData = try JSONEncoder().encode(request.headers)
    try await database.write { db in
      try SavedRequest.insert {
        SavedRequest(
          id: id,
          collectionId: users,
          name: request.name,
          method: request.method,
          urlString: request.urlString,
          headersData: headersData,
          bodyData: nil,
          sortOrder: 0,
          createdAtTimeInterval: 0,
        )
      }
      .execute(db)
    }
    let sends = LockIsolated<[Send]>([])
    var state = editorState(request, savedIn: Space.defaultID)
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = UUID(700)
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.requestSender = .recording(sends)
    }

    await send(store, transactionID: UUID(0))

    #expect(sends.value.first?.request.headers == [
      OrderedRequestHeader(name: "X-Tenant", value: "acme"),
      OrderedRequestHeader(name: "authorization", value: "Bearer captured"),
    ])
  }

  @Test
  func `the editor names the refresh request its collection gives it, and follows the collection`() async throws {
    let sends = LockIsolated<[Send]>([])
    let (database, users, refresh, _) = try await refreshingBackoffice(sends: sends)
    var state = editorState(newRequest(url: "https://backoffice.example.com/users"))
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = users
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off

    let task = await store.send(.inheritedHeadersTask)
    await store.receive(\.inheritedRefreshLoaded) {
      $0.inheritedRefresh = .init(
        requestID: refresh,
        requestName: "Refresh",
        collectionID: users,
        collectionName: "Users",
      )
    }
    try await database.write { db in try CollectionRefreshStore.setRequest(nil, forCollection: users, db: db) }
    await store.receive(\.inheritedRefreshLoaded) { $0.inheritedRefresh = nil }
    await task.cancel()
  }

  private func refreshingBackoffice(
    sends: LockIsolated<[Send]>
  ) async throws -> (database: any DatabaseWriter, users: UUID, refresh: UUID, sender: RequestSenderClient) {
    let (database, users) = try await backofficeDatabase()
    let refresh = UUID(730)
    try await database.write { db in
      try SavedRequest.insert {
        SavedRequest(
          id: refresh,
          collectionId: UUID(700),
          name: "Refresh",
          method: "POST",
          urlString: "https://backoffice.example.com/auth/refresh",
          headersData: Data("[]".utf8),
          bodyData: nil,
          sortOrder: 0,
          createdAtTimeInterval: 0,
        )
      }
      .execute(db)
      try RequestVariableStore.setCaptures(
        [VariableCapture(id: UUID(731), variable: "token", kind: .jsonPath, expression: "$.token")],
        forRequest: refresh,
        db: db,
      )
      try CollectionRefreshStore.setRequest(refresh, forCollection: users, db: db)
    }
    var sender = RequestSenderClient.recording(sends)
    sender.response = { id in
      guard let sent = sends.value.first(where: { $0.transactionID == id }) else { return nil }
      if sent.request.urlString.hasSuffix("/auth/refresh") {
        return CapturedResponse(statusCode: 200, headers: [], body: Data(#"{"token":"fresh"}"#.utf8))
      }
      let accepted = sent.request.headers.contains { $0.value == "Bearer fresh" }
      return CapturedResponse(statusCode: accepted ? 200 : 401, headers: [], body: nil)
    }
    return (database, users, refresh, sender)
  }

  @Test
  func `a 401 refreshes the token, and the response area shows the second send`() async throws {
    let sends = LockIsolated<[Send]>([])
    let (database, users, refresh, sender) = try await refreshingBackoffice(sends: sends)
    var state = editorState(newRequest(url: "https://backoffice.example.com/users/7"))
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = users
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.requestSender = sender
    }

    await store.send(.sendButtonTapped) {
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(0))
      $0.isResponseOpen = true
    }
    await store.receive(\.refreshFinished) {
      $0.isSending = false
      $0.lastSend = RequestEditor.LastSend(
        transactionID: UUID(3),
        refresh: RefreshReport(
          requestID: refresh,
          requestName: "Refresh",
          firstTransactionID: UUID(0),
          refreshTransactionID: UUID(1),
          outcome: .resent,
        ),
      )
    }

    #expect(sends.value.map(\.request.urlString) == [
      "https://backoffice.example.com/users/7",
      "https://backoffice.example.com/auth/refresh",
      "https://backoffice.example.com/users/7",
    ])
    #expect(sends.value.map(\.transactionID) == [UUID(0), UUID(1), UUID(3)])
    #expect(sends.value.last?.request.headers.last == OrderedRequestHeader(name: "Authorization", value: "Bearer fresh"))
  }

  @Test
  func `a 401 gets a token for an unsaved request with an OAuth 2_0 setting`() async throws {
    let sends = LockIsolated<[Send]>([])
    let database = try LensDatabase.makeTemporary()
    var sender = RequestSenderClient.recording(sends)
    sender.response = { id in
      guard let sent = sends.value.first(where: { $0.transactionID == id }) else { return nil }
      if sent.request.urlString.hasSuffix("/token") {
        return CapturedResponse(statusCode: 200, headers: [], body: Data(#"{"access_token":"fresh"}"#.utf8))
      }
      let accepted = sent.request.headers.contains { $0.value == "Bearer fresh" }
      return CapturedResponse(statusCode: accepted ? 200 : 401, headers: [], body: nil)
    }
    let setting = RequestAuth.OAuth2(tokenURL: "https://auth.example.com/token", clientID: "lens")
    var state = editorState(newRequest(url: "https://api.example.com/orders"))
    state.variablesSpaceId = Space.defaultID
    state.authDraft = RequestAuthDraft(.oauth2(setting))
    #expect(state.oauth2 == setting)
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.requestSender = sender
    }
    store.exhaustivity = .off

    await store.send(.sendButtonTapped)
    await store.receive(\.refreshFinished)

    #expect(store.state.lastSend?.refresh?.requestID == nil)
    #expect(store.state.lastSend?.refresh?.outcome == .resent)
    #expect(sends.value.map(\.request.urlString) == [
      "https://api.example.com/orders",
      "https://auth.example.com/token",
      "https://api.example.com/orders",
    ])
    #expect(sends.value.last?.request.headers.last == OrderedRequestHeader(name: "Authorization", value: "Bearer fresh"))
  }

  @Test
  func `the setting to get a token for is the one typed, or the collections'`() {
    let inherited = RequestAuth.OAuth2(tokenURL: "https://auth.example.com/token", clientID: "lens")
    var state = editorState(newRequest(url: "https://api.example.com/orders"))
    #expect(state.oauth2 == nil)
    state.inheritedAuth = .init(
      auth: InheritedAuth(auth: .oauth2(inherited), collectionID: UUID(1)),
      collectionName: "Backoffice",
    )
    #expect(state.oauth2 == inherited)

    state.authDraft.kind = .oauth2
    state.authDraft.oauth2.clientID = "mine"
    #expect(state.oauth2 == .init(clientID: "mine"))
    state.authDraft.kind = .none
    #expect(state.oauth2 == nil)
  }

  @Test
  func `a request opened from Traffic doesn't refresh until a collection is picked`() async throws {
    let sends = LockIsolated<[Send]>([])
    let (database, users, _, sender) = try await refreshingBackoffice(sends: sends)
    let captured = RepeatableRequest(
      id: UUID(710),
      source: .transaction,
      name: "",
      method: "GET",
      urlString: "https://api.thirdparty.com/items",
    )
    var state = editorState(captured)
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = users
    let store = TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.requestSender = sender
    }

    await send(store, transactionID: UUID(0))

    #expect(sends.value.count == 1)
    #expect(store.state.lastSend?.refresh == nil)
  }

  @Test
  func `a token saved from a login response is sent with the next request`() async throws {
    let database = try LensDatabase.makeTemporary()
    try await database.write { db in
      try RequestVariableStore.set(
        id: UUID(800),
        name: "baseUrl",
        value: "https://api.example.com",
        isSecret: false,
        inSpace: Space.defaultID,
        environment: nil,
        at: 0,
        db: db,
      )
    }
    let sends = LockIsolated<[Send]>([])
    let loginResponse = CapturedResponse(
      statusCode: 200,
      headers: [OrderedRequestHeader(name: "Content-Type", value: "application/json")],
      body: Data(#"{"data":{"access_token":"abc123","expires_in":3600}}"#.utf8),
    )
    let login = RepeatableRequest(
      id: UUID(90),
      source: .new,
      name: "Login",
      method: "POST",
      urlString: "{{baseUrl}}/login",
      captures: [VariableCapture(id: UUID(91), variable: "token", kind: .jsonPath, expression: "$.data.access_token")],
    )
    let loginStore = variablesStore(login, database: database, sends: sends, response: loginResponse)

    await loginStore.send(.sendButtonTapped)
    await loginStore.receive(\.sendEnvironmentRead) {
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(0))
      $0.isResponseOpen = true
    }
    await loginStore.receive(\.sendFinished) { $0.isSending = false }
    await loginStore.receive(\.capturesFinished) {
      $0.lastSend?.captureResults = [CaptureResult(variable: "token", found: true)]
    }

    #expect(sends.value.first?.request.urlString == "https://api.example.com/login")
    let token = try await database.read { db in
      try RequestVariableStore.variables(inSpace: Space.defaultID, environment: nil, db: db).first { $0.name == "token" }
    }
    #expect(token?.value == "abc123")
    #expect(token?.isSecret == true)
    #expect(token?.sourceRequestName == "Login")

    let me = RepeatableRequest(
      id: UUID(92),
      source: .new,
      name: "Me",
      method: "GET",
      urlString: "{{baseUrl}}/me",
      headers: [OrderedRequestHeader(name: "Authorization", value: "Bearer {{token}}")],
    )
    let meStore = variablesStore(me, database: database, sends: sends)

    await send(meStore, transactionID: UUID(0))

    let sent = try #require(sends.value.last?.request)
    #expect(sent.urlString == "https://api.example.com/me")
    #expect(sent.headers == [OrderedRequestHeader(name: "Authorization", value: "Bearer abc123")])
    #expect(meStore.state.request.headers.first?.value == "Bearer {{token}}")
  }

  @Test
  func `a send fills from the picked environment and keeps what the response sets there`() async throws {
    let database = try LensDatabase.makeTemporary()
    let dev = UUID(810)
    try await database.write { db in
      try RequestEnvironmentStore.save(id: dev, name: "Dev", inSpace: Space.defaultID, db: db)
      for (id, environment, value) in [
        (UUID(811), UUID?.none, "https://api.example.com"),
        (UUID(812), dev, "https://dev.example.com"),
      ] {
        try RequestVariableStore.set(
          id: id,
          name: "baseUrl",
          value: value,
          isSecret: false,
          inSpace: Space.defaultID,
          environment: environment,
          at: 0,
          db: db,
        )
      }
      try RequestEnvironmentStore.select(dev, inSpace: Space.defaultID, db: db)
    }
    let sends = LockIsolated<[Send]>([])
    let loginResponse = CapturedResponse(
      statusCode: 200,
      headers: [OrderedRequestHeader(name: "Content-Type", value: "application/json")],
      body: Data(#"{"access_token":"dev-token"}"#.utf8),
    )
    let login = RepeatableRequest(
      id: UUID(90),
      source: .new,
      name: "Login",
      method: "POST",
      urlString: "{{baseUrl}}/login",
      captures: [VariableCapture(id: UUID(91), variable: "token", kind: .jsonPath, expression: "$.access_token")],
    )
    let store = variablesStore(login, database: database, sends: sends, response: loginResponse)

    await store.send(.sendButtonTapped)
    await store.receive(\.sendEnvironmentRead) {
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(0))
      $0.isResponseOpen = true
    }
    await store.receive(\.sendFinished) { $0.isSending = false }
    await store.receive(\.capturesFinished) {
      $0.lastSend?.captureResults = [CaptureResult(variable: "token", found: true)]
      $0.lastSend?.captureEnvironment = "Dev"
    }

    #expect(sends.value.first?.request.urlString == "https://dev.example.com/login")
    let tokens = try await database.read { db in
      try (
        RequestVariableStore.variables(inSpace: Space.defaultID, environment: dev, db: db).first { $0.name == "token" },
        RequestVariableStore.variables(inSpace: Space.defaultID, environment: nil, db: db).first { $0.name == "token" },
      )
    }
    #expect(tokens.0?.value == "dev-token")
    #expect(tokens.1 == nil)
  }

  @Test
  func `a response without the value keeps the variable as it was`() async throws {
    let database = try LensDatabase.makeTemporary()
    try await database.write { db in
      try RequestVariableStore.storeCaptured(
        ["token": "still-good"],
        from: "Login",
        inSpace: Space.defaultID,
        environment: nil,
        at: 0,
        newID: { _ in UUID(800) },
        db: db,
      )
    }
    let failedLogin = CapturedResponse(statusCode: 401, headers: [], body: Data(#"{"error":"bad password"}"#.utf8))
    let login = RepeatableRequest(
      id: UUID(90),
      source: .new,
      name: "Login",
      method: "POST",
      urlString: "https://api.example.com/login",
      captures: [VariableCapture(id: UUID(91), variable: "token", kind: .jsonPath, expression: "access_token")],
    )
    let store = variablesStore(login, database: database, sends: LockIsolated([]), response: failedLogin)

    await store.send(.sendButtonTapped)
    await store.receive(\.sendEnvironmentRead) {
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: UUID(0))
      $0.isResponseOpen = true
    }
    await store.receive(\.sendFinished) { $0.isSending = false }
    await store.receive(\.capturesFinished) {
      $0.lastSend?.captureResults = [CaptureResult(variable: "token", found: false)]
    }

    let values = try await database.read { db in try RequestVariableStore.values(
      inSpace: Space.defaultID,
      environment: nil,
      db: db,
    ) }
    #expect(values == ["token": "still-good"])
  }

  @Test
  func `an address made of variables can be sent once they are set`() {
    var state = editorState(newRequest(url: "{{baseUrl}}/me"))
    #expect(!state.canSubmit)
    #expect(state.usedVariables.map(\.name) == ["baseUrl"])
    #expect(state.usedVariables.map(\.isSet) == [false])

    expectNoDifference(state.sendProblem, .variablesNotSet(["baseUrl"]))

    state.variableValues = ["baseUrl": "https://api.example.com"]
    #expect(state.canSubmit)
    #expect(state.usedVariables.map(\.isSet) == [true])
    expectNoDifference(state.sendProblem, nil)
  }

  @Test
  func `Send waits only for the variables the address starts with`() {
    var state = editorState(newRequest(url: "https://{{host}}/users/{{id}}"))
    expectNoDifference(state.sendProblem, .variablesNotSet(["host"]))
    state.variableValues = ["host": "api.example.com"]
    expectNoDifference(state.sendProblem, nil)
  }

  @Test
  func `a half-written rule is neither saved nor an unsaved change`() async {
    let store = makeStore(newRequest(url: "https://example.com/login"))

    await store.send(.addCaptureButtonTapped) {
      $0.captures = [VariableCapture(id: UUID(0))]
      $0.selectedSection = .captures
    }
    #expect(store.state.request.captures.isEmpty)
    #expect(!store.state.hasUnsavedChanges)

    await store.send(.binding(.set(\.captures, [
      VariableCapture(id: UUID(0), variable: " token ", kind: .header, expression: " X-Token ")
    ]))) {
      $0.captures = [VariableCapture(id: UUID(0), variable: " token ", kind: .header, expression: " X-Token ")]
    }
    #expect(store.state.request.captures == [
      VariableCapture(id: UUID(0), variable: "token", kind: .header, expression: "X-Token")
    ])
    #expect(store.state.hasUnsavedChanges)

    await store.send(.removeCaptureButtonTapped(id: UUID(0))) { $0.captures = [] }
  }

  private func variablesStore(
    _ request: RepeatableRequest,
    database: any DatabaseWriter,
    sends: LockIsolated<[Send]>,
    response: CapturedResponse? = nil,
  ) -> TestStoreOf<RequestEditor> {
    var state = editorState(request)
    state.variablesSpaceId = Space.defaultID
    state.variableValues = ["baseUrl": "https://api.example.com"]
    return TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      $0.defaultDatabase = database
      $0.requestSender = .recording(sends, response: response)
    }
  }

  private func send(_ store: TestStoreOf<RequestEditor>, transactionID: UUID) async {
    await store.send(.sendButtonTapped) {
      $0.isSending = true
      $0.sentAt = sentAt
      $0.lastSend = RequestEditor.LastSend(transactionID: transactionID)
      $0.isResponseOpen = true
    }
    await store.receive(\.sendFinished) {
      $0.isSending = false
    }
  }

  private func makeStore(
    _ request: RepeatableRequest,
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> TestStoreOf<RequestEditor> {
    TestStore(initialState: editorState(request)) {
      RequestEditor()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = sentAt
      dependencies(&$0)
    }
  }

  private func editorState(_ request: RepeatableRequest, savedIn spaceID: UUID? = nil) -> RequestEditor.State {
    withDependencies {
      $0.uuid = .incrementing
    } operation: {
      RequestEditor.State(request: request, savedRequestSpaceId: spaceID)
    }
  }

  private func newRequest(url: String = "https://") -> RepeatableRequest {
    RepeatableRequest(id: UUID(99), source: .new, name: "", method: "GET", urlString: url)
  }

  private func savedRequest(_ id: UUID) -> RepeatableRequest {
    RepeatableRequest(
      id: id,
      source: .saved(id),
      name: "Credentialed request",
      method: "POST",
      urlString: "https://private.example.com",
      headers: [OrderedRequestHeader(name: "Authorization", value: "Bearer secret")],
      body: Data("private body".utf8),
    )
  }

  private func insertSavedRequest(
    name: String,
    into database: any DatabaseWriter,
  ) async throws -> (id: UUID, row: SavedRequest, request: RepeatableRequest) {
    let collection = SavedRequestCollection(
      id: UUID(500),
      spaceId: Space.defaultID,
      name: "Requests",
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    let row = SavedRequest(
      id: UUID(501),
      collectionId: collection.id,
      name: name,
      method: "GET",
      urlString: "https://example.com/saved",
      headersData: Data("[]".utf8),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    try await database.write { db in
      try SavedRequestCollection.insert { collection }.execute(db)
      try SavedRequest.insert { row }.execute(db)
    }
    let request = RepeatableRequest(
      id: row.id,
      source: .saved(row.id),
      name: name,
      method: row.method,
      urlString: row.urlString,
    )
    return (row.id, row, request)
  }

  private func storedName(_ id: UUID, in database: any DatabaseWriter) async throws -> String? {
    try await database.read { db in try SavedRequest.find(id).fetchOne(db)?.name }
  }
}

struct Send: Equatable, Sendable {
  let request: RepeatableRequest
  let appliesRules: Bool
  let transactionID: UUID
}

extension RequestSenderClient {
  static func recording(_ sends: LockIsolated<[Send]>, response: CapturedResponse? = nil) -> Self {
    var client = Self()
    client.send = { request, appliesRules, transactionID in
      sends.withValue { $0.append(Send(request: request, appliesRules: appliesRules, transactionID: transactionID)) }
      return nil
    }
    client.response = { _ in response }
    return client
  }
}
