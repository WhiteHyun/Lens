import CodeEditorUI
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SpaceAccessClient
import SQLiteData
import TabStripUI
import Testing
@testable import RequestWindowFeature

@MainActor
struct UncheckedRowsEditorTests {
  private let unchecked: UncheckedRows = .init(
    parameters: [UncheckedRows.Pair(position: 1, text: "page=1")],
    headers: [UncheckedRows.Header(position: 0, name: "X-Debug", value: "{{level}}")],
    fields: [UncheckedRows.Pair(position: 1, text: "note=x+y")],
  )

  @Test
  func `a request opens with its unchecked rows in their places, and that isn't an edit`() {
    let saved = request(unchecked: unchecked)
    let state = editor(saved)

    expectNoDifference(state.query.rows.map(\.key), ["a", "page", "b"])
    expectNoDifference(state.query.rows.map(\.enabled), [true, false, true])
    expectNoDifference(state.headers.map(\.name), ["X-Debug", "Content-Type"])
    expectNoDifference(state.headers.map(\.enabled), [false, true])
    expectNoDifference(state.form.rows.map(\.value), ["1", "x y", "2"])
    expectNoDifference(state.form.rows.map(\.enabled), [true, false, true])
    expectNoDifference(state.request, saved)
    #expect(!state.hasUnsavedChanges)
    #expect(state.urlString == "https://example.com/s?a=1&b=2")
    #expect(state.badge(of: .params) == .count(2))
    #expect(state.badge(of: .headers) == .count(1))
    #expect(state.usedVariables.isEmpty)
  }

  @Test
  func `a place that is gone is the end, and a body that is no form has no fields`() {
    let changed = RepeatableRequest(
      id: UUID(1),
      source: .saved(UUID(1)),
      name: "Search",
      method: "POST",
      urlString: "https://example.com/s",
      headers: [OrderedRequestHeader(name: "Content-Type", value: "application/json")],
      body: Data(#"{"a":1}"#.utf8),
      unchecked: unchecked,
    )
    var state = editor(changed)
    expectNoDifference(state.query.rows.map(\.key), ["page"])
    #expect(state.request.body == changed.body)
    expectNoDifference(state.request.unchecked, UncheckedRows(
      parameters: [UncheckedRows.Pair(position: 0, text: "page=1")],
      headers: unchecked.headers,
    ))
    #expect(!state.hasUnsavedChanges)

    reload(changed, into: &state)
    #expect(state.rowsReplaced == 0)
    #expect(!state.hasUnsavedChanges)
  }

  @Test
  func `a form whose fields are all unchecked opens on its fields`() {
    var saved = request(unchecked: UncheckedRows(fields: [UncheckedRows.Pair(position: 0, text: "q=1")]))
    saved.body = nil
    saved.urlString = "https://example.com/s"
    #expect(editor(saved).openingTab == .body)

    saved.headers = []
    let state = editor(saved)
    #expect(state.openingTab == .body)
    #expect(state.showsFields)
    expectNoDifference(state.request, saved)
    #expect(!state.hasUnsavedChanges)
  }

  @Test(arguments: ["{{type}}", "text/plain"])
  func `a form with another Content-Type opens on its fields again`(contentType: String) async throws {
    let store = try makeStore(request(contentType: contentType), database: makeDatabase())
    #expect(!store.state.showsFields)
    await store.send(.binding(.set(\.bodyFormat, .text)))
    await store.send(.binding(.set(\.bodyFormat, .form)))
    #expect(store.state.contentType == contentType)
    var form = store.state.form
    form.rows[1].enabled = false
    await store.send(.binding(.set(\.form, form)))
    await store.send(.saveChangesButtonTapped)
    await store.receive(\.changesSaved)

    let saved = store.state.request
    expectNoDifference(saved.unchecked.fields, [UncheckedRows.Pair(position: 1, text: "r=2")])
    let reopened = try makeStore(saved, database: makeDatabase())
    #expect(reopened.state.showsFields)
    expectNoDifference(reopened.state.form.rows.map(\.enabled), [true, false])
    #expect(!reopened.state.hasUnsavedChanges)
    await reopened.send(.binding(.set(\.bodyFormat, .text)))
    expectNoDifference(reopened.state.request, saved)
    #expect(!reopened.state.hasUnsavedChanges)
  }

  @Test
  func `a look at the text of a form under JSON's Content-Type changes nothing`() async throws {
    let saved = request(
      contentType: "application/json",
      unchecked: UncheckedRows(fields: [UncheckedRows.Pair(position: 1, text: "r=2")]),
    )
    let store = try makeStore(saved, database: makeDatabase())
    #expect(store.state.showsFields)
    for format in [CodeEditorFormat.text, .form] {
      await store.send(.binding(.set(\.bodyFormat, format)))
      expectNoDifference(store.state.request, saved)
      #expect(!store.state.hasUnsavedChanges)
    }
  }

  @Test
  func `a form that became a line of text opens as text`() async throws {
    let unchecked = UncheckedRows(fields: [UncheckedRows.Pair(position: 1, text: "r=2")])
    let store = try makeStore(request(unchecked: unchecked), database: makeDatabase())
    await store.send(.binding(.set(\.bodyFormat, .text)))
    await store.send(.binding(.set(\.bodyString, "hello world")))
    var headers = store.state.headers
    headers[0].value = "text/plain"
    await store.send(.binding(.set(\.headers, headers)))
    await store.send(.saveChangesButtonTapped)
    await store.receive(\.changesSaved)

    let saved = store.state.request
    #expect(saved.unchecked.isEmpty)
    let reopened = try makeStore(saved, database: makeDatabase())
    #expect(reopened.state.bodyFormat == .text)
    #expect(reopened.state.bodyString == "hello world")
  }

  @Test
  func `a form that something else made a line of text keeps its row and opens as text`() throws {
    var changed = request(
      contentType: "text/plain",
      unchecked: UncheckedRows(fields: [UncheckedRows.Pair(position: 1, text: "r=2")]),
    )
    changed.body = Data("hello world".utf8)
    let store = try makeStore(changed, database: makeDatabase())
    #expect(store.state.bodyFormat == .text)
    #expect(!store.state.hasUnsavedChanges)
    expectNoDifference(store.state.request.unchecked, changed.unchecked)
  }

  @Test
  func `another format for a form whose fields are all unchecked stays on Body`() async throws {
    var saved = request(unchecked: UncheckedRows(fields: [UncheckedRows.Pair(position: 0, text: "q=1")]))
    saved.body = nil
    let store = try makeStore(saved, database: makeDatabase())
    #expect(store.state.selectedSection == nil)
    #expect(store.state.openingTab == .body)
    await store.send(.binding(.set(\.bodyFormat, .json)))
    #expect(store.state.selectedSection == .body)
  }

  @Test
  func `unchecking a row is an edit, and Save keeps it unchecked`() async throws {
    let database = try makeDatabase()
    let store = makeStore(request(), database: database)
    #expect(!store.state.hasUnsavedChanges)

    await setParameter(1, enabled: false, in: store)
    #expect(store.state.hasUnsavedChanges)
    await setParameter(1, enabled: true, in: store)
    #expect(!store.state.hasUnsavedChanges)

    var headers = store.state.headers
    headers[0].enabled = false
    await store.send(.binding(.set(\.headers, headers)))
    var form = store.state.form
    form.rows[0].enabled = false
    await store.send(.binding(.set(\.form, form)))
    await setParameter(0, enabled: false, in: store)
    #expect(store.state.hasUnsavedChanges)

    await store.send(.saveChangesButtonTapped)
    await store.receive(\.changesSaved)
    #expect(!store.state.hasUnsavedChanges)
    let saved = try #require(try stored(in: database))
    expectNoDifference(saved.unchecked, UncheckedRows(
      parameters: [UncheckedRows.Pair(position: 0, text: "a=1")],
      headers: [UncheckedRows.Header(
        position: 0,
        name: "Content-Type",
        value: "application/x-www-form-urlencoded",
      )],
      fields: [UncheckedRows.Pair(position: 0, text: "q=1")],
    ))
    #expect(saved.urlString == "https://example.com/s?b=2")
    let reopened = editor(saved)
    expectNoDifference(reopened.query.rows.map(\.key), ["a", "b"])
    expectNoDifference(reopened.form.rows.map(\.key), ["q", "r"])
    #expect(!reopened.hasUnsavedChanges)

    await setParameter(0, enabled: true, in: store)
    #expect(store.state.hasUnsavedChanges)
    #expect(store.state.request.urlString == "https://example.com/s?a=1&b=2")
  }

  @Test
  func `an address typed over leaves the unchecked parameters, and curl brings its own rows`() async throws {
    let store = try makeStore(request(unchecked: unchecked), database: makeDatabase())
    await store.send(.binding(.set(\.urlString, "https://example.com/new?a=1&b=3")))
    expectNoDifference(store.state.query.rows.map(\.key), ["a", "page", "b"])
    expectNoDifference(store.state.request.unchecked, unchecked)

    await store.send(.binding(.set(\.urlString, "curl https://example.com/other -d 'x=1'")))
    #expect(store.state.request.urlString == "https://example.com/other")
    #expect(store.state.request.unchecked.isEmpty)
  }

  @Test
  func `a removed unchecked parameter is an edit, and Undo takes it back`() async throws {
    let store = try makeStore(request(unchecked: unchecked), database: makeDatabase())
    let all = store.state.query.rows
    await store.send(.removeParameterButtonTapped(id: all[1].id))
    #expect(store.state.request.unchecked.parameters.isEmpty)
    #expect(store.state.hasUnsavedChanges)

    await store.send(.parametersUndone(RowSwap(from: store.state.query.rows, backTo: all)))
    expectNoDifference(store.state.request.unchecked, unchecked)
    #expect(!store.state.hasUnsavedChanges)
  }

  @Test
  func `unchecked fields aren't saved with a JSON body, and are back when it is a form again`() async throws {
    let store = try makeStore(request(unchecked: unchecked), database: makeDatabase())

    await store.send(.binding(.set(\.bodyFormat, .text)))
    #expect(!store.state.hasUnsavedChanges)
    await store.send(.binding(.set(\.bodyString, "q=1&r=3")))
    expectNoDifference(store.state.request.unchecked.fields, unchecked.fields)
    await store.send(.binding(.set(\.bodyString, #"{"q":1}"#)))
    expectNoDifference(store.state.request.unchecked.fields, [])
    await store.send(.binding(.set(\.bodyString, "q=1&r=2")))

    await store.send(.binding(.set(\.bodyFormat, .json)))
    expectNoDifference(store.state.request.unchecked.fields, [])
    expectNoDifference(store.state.request.unchecked.parameters, unchecked.parameters)

    await store.send(.binding(.set(\.bodyFormat, .form)))
    expectNoDifference(store.state.request.unchecked, unchecked)
    #expect(!store.state.hasUnsavedChanges)
  }

  @Test
  func `a form with no Content-Type of its own keeps its unchecked fields in Text`() async throws {
    var saved = request(unchecked: UncheckedRows(fields: unchecked.fields))
    saved.headers = []
    let store = try makeStore(saved, database: makeDatabase())
    #expect(store.state.showsFields)

    await store.send(.binding(.set(\.bodyFormat, .text)))
    expectNoDifference(store.state.request, saved)
    #expect(!store.state.hasUnsavedChanges)
    await store.send(.binding(.set(\.bodyFormat, .form)))
    expectNoDifference(store.state.request, saved)
    #expect(!store.state.hasUnsavedChanges)
    for format in [CodeEditorFormat.json, .text, .form] {
      await store.send(.binding(.set(\.bodyFormat, format)))
    }
    #expect(store.state.contentType == "application/x-www-form-urlencoded")
    await store.send(.binding(.set(\.headers, [])))
    await store.send(.binding(.set(\.bodyFormat, .text)))
    await store.send(.binding(.set(\.bodyString, "q=1&r=3")))
    expectNoDifference(store.state.request.unchecked.fields, unchecked.fields)

    await store.send(.binding(.set(\.bodyString, "no form\nany more")))
    expectNoDifference(store.state.request.unchecked.fields, [])
  }

  @Test(arguments: [RequestEditorTab.params, .headers, .body], [true, false])
  func `a list with an unchecked row says so in a Team Space alone`(tab: RequestEditorTab, isTeam: Bool) async throws {
    let page = try await ListPage(.collections, showing: tab, isInTeamSpace: isTeam)
    let note = "Unchecked rows aren't shared with the team and stay only while this Space is open."
    #expect(!page.says(note))
    setEnabled(false, on: tab, in: page)
    if isTeam {
      try await page.until("the note is there") { page.says(note) }
      setEnabled(true, on: tab, in: page)
      try await page.until("the note went") { !page.says(note) }
    } else {
      try await Task.sleep(for: .milliseconds(100))
      #expect(!page.says(note))
    }
  }

  @Test
  func `rows unchecked elsewhere are read, and edits made here stay`() {
    var stored = request()
    var untouched = editor(stored)
    var edited = untouched
    edited.query.rows[0].value = "7"

    stored.unchecked = unchecked
    reload(stored, into: &untouched)
    expectNoDifference(untouched.request, stored)
    expectNoDifference(untouched.form.rows.map(\.enabled), [true, false, true])
    #expect(!untouched.hasUnsavedChanges)

    reload(stored, into: &edited)
    #expect(edited.urlString == "https://example.com/s?a=7&b=2")
    #expect(edited.request.unchecked.isEmpty)
    #expect(edited.hasUnsavedChanges)
  }

  @Test
  func `a duplicate has the unchecked rows of the request`() async throws {
    let store = TestStore(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature(tabbed: true)
    } withDependencies: {
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off
    await store.send(.duplicate(request(unchecked: unchecked), destination: nil))

    let copy = try #require(store.state.editor)
    #expect(copy.source == .new)
    expectNoDifference(copy.request.unchecked, unchecked)
  }

  private func request(
    contentType: String = "application/x-www-form-urlencoded",
    unchecked: UncheckedRows = .init(),
  ) -> RepeatableRequest {
    RepeatableRequest(
      id: UUID(1),
      source: .saved(UUID(1)),
      name: "Search",
      method: "POST",
      urlString: "https://example.com/s?a=1&b=2",
      headers: [OrderedRequestHeader(name: "Content-Type", value: contentType)],
      body: Data("q=1&r=2".utf8),
      unchecked: unchecked,
    )
  }

  private func setEnabled(_ isEnabled: Bool, on tab: RequestEditorTab, in page: ListPage) {
    guard let editor = page.store.editor else { return }
    switch tab {
    case .params:
      var query = editor.query
      query.rows[0].enabled = isEnabled
      page.store.send(.editor(.binding(.set(\.query, query))))

    case .headers:
      var headers = editor.headers
      headers[0].enabled = isEnabled
      page.store.send(.editor(.binding(.set(\.headers, headers))))

    default:
      var form = editor.form
      form.rows[0].enabled = isEnabled
      page.store.send(.editor(.binding(.set(\.form, form))))
    }
  }

  private func editor(_ request: RepeatableRequest) -> RequestEditor.State {
    withDependencies {
      $0.uuid = .incrementing
    } operation: {
      RequestEditor.State(request: request, savedRequestSpaceId: Space.defaultID)
    }
  }

  private func reload(_ request: RepeatableRequest, into state: inout RequestEditor.State) {
    withDependencies {
      $0.uuid = .incrementing
    } operation: {
      state.savedRequestReloaded(request)
    }
  }

  private func makeStore(
    _ request: RepeatableRequest,
    database: any DatabaseWriter,
  ) -> TestStoreOf<RequestEditor> {
    let store = TestStore(initialState: editor(request)) {
      RequestEditor()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.spaceAccess = .personal
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off
    return store
  }

  private func setParameter(_ index: Int, enabled: Bool, in store: TestStoreOf<RequestEditor>) async {
    var query = store.state.query
    query.rows[index].enabled = enabled
    await store.send(.binding(.set(\.query, query)))
  }

  private func makeDatabase() throws -> any DatabaseWriter {
    let database = try LensDatabase.makeTemporary()
    let request = request()
    let row = try SavedRequest(
      id: request.id,
      collectionId: UUID(600),
      name: request.name,
      method: request.method,
      urlString: request.urlString,
      headersData: JSONEncoder().encode(request.headers),
      bodyData: request.body,
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    try database.write { db in
      try CollectionStore.createCollection(id: UUID(600), name: "API", parentID: nil, inSpace: Space.defaultID, db: db)
      try SavedRequest.insert { row }.execute(db)
    }
    return database
  }

  private func stored(in database: any DatabaseWriter) throws -> RepeatableRequest? {
    try database.read { db in
      try SavedRequest.find(UUID(1)).fetchOne(db).map { try RepeatableRequest.saved($0, db: db) }
    }
  }
}
