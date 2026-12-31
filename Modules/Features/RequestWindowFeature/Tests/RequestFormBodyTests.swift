import AppKit
import CodeEditorUI
import ComposableArchitecture
import Foundation
import LensFoundation
import Testing
@testable import RequestWindowFeature

@MainActor
struct RequestFormBodyTests {
  @Test(arguments: ["", "a=x+y%20z&a=%2f&flag&&b=100%", "a=1\nb=2", "a=%E9", #"<a b="1"/>"#])
  func `a body that was only looked at is as it was, in every format`(text: String) async {
    let body = text.isEmpty ? nil : Data(text.utf8)
    let store = makeStore(body: body)
    #expect(store.state.bodyFormat == .form)
    #expect(!store.state.hasUnsavedChanges)
    for format in [CodeEditorFormat.text, .form] {
      await store.send(.binding(.set(\.bodyFormat, format))) {
        $0.bodyFormat = format
        $0.selectedSection = .body
        if format == .text {
          $0.textOrigin = RequestEditor.TextOrigin(format: .form, contentTypes: $0.headers)
        }
      }
      #expect(store.state.request.body == body)
      #expect(!store.state.hasUnsavedChanges)
    }
  }

  @Test
  func `an edited row is written into the body and the others stay`() async {
    let store = makeStore(body: Data("a=x%20y&b=1&token={{token}}".utf8))
    var form = store.state.form
    form.rows[1].value = "2 & 3"
    await store.send(.binding(.set(\.form, form))) {
      $0.form.rows[1].value = "2 & 3"
      $0.selectedSection = .body
    }
    #expect(store.state.bodyString == "a=x%20y&b=2+%26+3&token={{token}}")
    #expect(store.state.request.body == Data("a=x%20y&b=2+%26+3&token={{token}}".utf8))
    #expect(store.state.hasUnsavedChanges)
    let sent = store.state.request.resolvingVariables(["token": "s&t"])
    #expect(sent.body == Data("a=x%20y&b=2+%26+3&token=s%26t".utf8))
  }

  @Test
  func `emptying the body stays on Body, and a field that goes doesn't turn back to it`() async {
    let store = makeStore(body: Data("a=1".utf8))
    #expect(store.state.openingTab == .body)
    await store.send(.binding(.set(\.bodyString, ""))) {
      $0.bodyString = ""
      $0.selectedSection = .body
    }
    await store.send(.binding(.set(\.selectedSection, .headers))) { $0.selectedSection = .headers }
    await store.send(.binding(.set(\.bodyString, "")))
    await store.send(.binding(.set(\.form, store.state.form)))
  }

  @Test
  func `an unchecked field isn't in the body, and stays where it was`() async {
    let store = makeStore(body: Data("a=1&b=x%20y".utf8))
    var form = store.state.form
    form.rows[1].enabled = false
    await store.send(.binding(.set(\.form, form))) {
      $0.form.rows[1].enabled = false
      $0.selectedSection = .body
    }
    #expect(store.state.request.body == Data("a=1".utf8))
    expectNoDifference(store.state.request.unchecked.fields, [UncheckedRows.Pair(position: 1, text: "b=x%20y")])
    #expect(store.state.hasUnsavedChanges)

    await store.send(.binding(.set(\.bodyFormat, .text))) {
      $0.bodyFormat = .text
      $0.textOrigin = RequestEditor.TextOrigin(format: .form, contentTypes: $0.headers)
    }
    #expect(store.state.bodyString == "a=1")
    await store.send(.binding(.set(\.bodyFormat, .form))) { $0.bodyFormat = .form }
    #expect(store.state.form.rows.map(\.enabled) == [true, false])

    form.rows[1].enabled = true
    await store.send(.binding(.set(\.form, form))) { $0.form.rows[1].enabled = true }
    #expect(!store.state.hasUnsavedChanges)
  }

  @Test
  func `a removed field comes back in its place, byte for byte`() async {
    let store = makeStore(body: Data("a=1&b=x%20y&c=3".utf8))
    let all = store.state.form.rows
    await store.send(.removeFieldButtonTapped(id: all[1].id)) {
      $0.form.rows.remove(at: 1)
      $0.selectedSection = .body
    }
    #expect(store.state.bodyString == "a=1&c=3")
    await store.send(.fieldsUndone(RowSwap(from: store.state.form.rows, backTo: all))) {
      $0.form.rows.insert(all[1], at: 1)
    }
    #expect(store.state.bodyString == "a=1&b=x%20y&c=3")
    #expect(!store.state.hasUnsavedChanges)
  }

  @Test
  func `the last field goes and another is added without leaving Body`() async {
    let store = makeStore(body: Data("a=1".utf8))
    await store.send(.removeFieldButtonTapped(id: store.state.form.rows[0].id)) {
      $0.form.rows = []
      $0.selectedSection = .body
    }
    #expect(store.state.request.body == nil)

    await store.send(.addFieldButtonTapped) { $0.form.append() }
    #expect(store.state.request.body == nil)
    let id = store.state.form.rows[0].id
    let pasted = [PastedField(name: "q", value: "x y", component: "q=x+y"), PastedField(name: "at", value: "1/2")]
    await store.send(.fieldsPasted(pasted, into: id)) { $0.form.paste(pasted, into: id) }
    #expect(store.state.form.rows.map(\.key) == ["q", "at"])
    #expect(store.state.bodyString == "q=x+y&at=1%2F2")
  }

  @Test
  func `Form reads what was typed as text`() async {
    let store = makeStore(body: Data("a=1&b=2".utf8))
    let rows = store.state.form.rows
    var typed = store.state.form
    await store.send(.binding(.set(\.bodyFormat, .text))) {
      $0.bodyFormat = .text
      $0.selectedSection = .body
      $0.textOrigin = RequestEditor.TextOrigin(format: .form, contentTypes: $0.headers)
    }
    await store.send(.binding(.set(\.bodyString, "a=1&b=3&c=4"))) { $0.bodyString = "a=1&b=3&c=4" }
    #expect(store.state.fieldsReplaced == 1)
    typed.rows[0].value = "late"
    await store.send(.binding(.set(\.form, typed)))
    #expect(store.state.bodyString == "a=1&b=3&c=4")

    await store.send(.binding(.set(\.bodyFormat, .form))) {
      $0.bodyFormat = .form
      $0.readForm()
    }
    #expect(store.state.form.rows.map(\.value) == ["1", "3", "4"])
    #expect(store.state.form.rows.map(\.id).starts(with: rows.map(\.id)))
    #expect(store.state.bodyString == "a=1&b=3&c=4")
  }

  @Test
  func `a body that has no rows stays text until its fields are asked for`() async {
    let store = makeStore(body: Data("a=1\nb=2".utf8))
    #expect(store.state.bodyFormat == .form)
    #expect(!store.state.showsFields)

    await store.send(.binding(.set(\.bodyString, "a=1&b=2"))) {
      $0.bodyString = "a=1&b=2"
      $0.selectedSection = .body
    }
    #expect(!store.state.showsFields)
    await store.send(.showFieldsButtonTapped) { $0.readForm() }
    #expect(store.state.showsFields)
    #expect(store.state.form.rows.map(\.key) == ["a", "b"])
    #expect(store.state.bodyString == "a=1&b=2")
  }

  @Test
  func `the rows of a pasted curl command take the place of the ones before`() async {
    let store = makeStore(body: Data("a=1&b=2".utf8))
    store.exhaustivity = .off
    var form = store.state.form
    form.rows[1].enabled = false
    await store.send(.binding(.set(\.form, form)))
    let replaced = store.state.rowsReplaced
    await store.send(.binding(.set(\.urlString, "curl https://example.com/new -d 'x=1' -d 'y=2'")))
    #expect(store.state.showsFields)
    #expect(store.state.form.rows.map(\.key) == ["x", "y"])
    #expect(store.state.rowsReplaced == replaced + 1)
  }

  @Test
  func `the rows of a saved request that changed elsewhere are read again`() {
    withDependencies {
      $0.uuid = .incrementing
    } operation: {
      var saved = request(body: Data("a=1&b=2".utf8), source: .saved(UUID(1)))
      var state = RequestEditor.State(request: saved, savedRequestSpaceId: UUID(2))
      saved.body = Data("c=3".utf8)
      state.savedRequestReloaded(saved)
      #expect(state.form.rows.map(\.key) == ["c"])
      #expect(state.showsFields)
      #expect(!state.hasUnsavedChanges)
    }
  }

  @Test
  func `another body in the place of the one shown is counted, and the same one isn't`() {
    withDependencies {
      $0.uuid = .constant(UUID(0))
    } operation: {
      let text = [Data("a=1".utf8), Data("a=2".utf8)]
      let binary = [Data([0xFF]), Data([0xFE])]
      for bodies in [text, binary] {
        let shown = RequestEditor.State(request: request(body: bodies[0]))
        var same = shown
        same.takePlace(of: shown)
        #expect(same.rowsReplaced == 0)
        var other = RequestEditor.State(request: request(body: bodies[1]))
        other.takePlace(of: shown)
        #expect(other.rowsReplaced == 1)
      }
      let shown = RequestEditor.State(request: request(body: text[0]))
      var typedOver = shown
      typedOver.bodyString = "a=2"
      typedOver.takePlace(of: shown)
      #expect(typedOver.rowsReplaced == 1)
    }
  }

  @Test
  func `a binary body is removed and comes back as it was`() async {
    let body = Data([0xFF, 0xFE, 0x00])
    let store = makeStore(body: body)
    let all = store.state.binaryBodies
    #expect(all.map(\.data) == [body])

    await store.send(.removeBodyButtonTapped) {
      $0.originalBody = nil
      $0.selectedSection = .body
    }
    #expect(!store.state.isBinaryBody)
    #expect(store.state.request.body == nil)
    #expect(store.state.hasUnsavedChanges)

    await store.send(.binding(.set(\.bodyString, "a=1"))) { $0.bodyString = "a=1" }
    await store.send(.bodyRemovalUndone(RowSwap(from: [], backTo: all))) { $0.originalBody = body }
    #expect(store.state.request.body == body)
    #expect(!store.state.hasUnsavedChanges)
    await store.send(.bodyRemovalUndone(RowSwap(from: all, backTo: []))) { $0.originalBody = nil }
    #expect(store.state.request.body == Data("a=1".utf8))
  }

  @Test
  func `Text and Form show the same body, and neither edits it`() async throws {
    let page = try await ListPage(.collections, showing: .body)
    #expect(page.texts == ["page", "1"])
    #expect(page.bodyText == nil)

    page.store.send(.editor(.binding(.set(\.bodyFormat, .text))))
    try await page.until("the text is there") { page.bodyText?.string == "page=1" && page.texts.isEmpty }

    page.store.send(.editor(.binding(.set(\.bodyFormat, .form))))
    try await page.until("the rows are back") { page.texts == ["page", "1"] && page.bodyText == nil }
    #expect(page.store.editor?.hasUnsavedChanges == false)
  }

  @Test
  func `a body that has no rows is edited as text, and shown as rows once it can be`() async throws {
    let page = try await ListPage(.collections, showing: .body, body: Data("a=1\nb=2".utf8), fields: 0)
    try await page.until("the text is there") { page.bodyText?.string == "a=1\nb=2" }
    page.store.send(.editor(.binding(.set(\.bodyString, "a=1&b=2"))))
    try await page.until("the text has changed") { page.bodyText?.string == "a=1&b=2" }
    try await page.until("the button is there") { page.has("Show as Fields") }

    try page.press("Show as Fields")
    try await page.until("the rows are there") { page.texts == ["a", "1", "b", "2"] && page.bodyText == nil }
  }

  @Test
  func `Remove Body leaves an empty editor, and Undo brings the body back`() async throws {
    let body = Data([0xFF, 0xFE])
    let page = try await ListPage(.collections, showing: .body, body: body, fields: 0)
    try await page.until("the button is there") { page.has("Remove Body") }
    try page.press("Remove Body")
    #expect(page.store.editor?.request.body == nil)
    #expect(page.store.editor?.selectedSection == .body)
    try await page.until("the step is there") { page.window.undoManager?.undoActionName == "Remove Body" }
    try await page.until("the editor is there") { page.has("Add Field") }
    try page.press("Add Field")
    try await page.until("an empty row is there") { page.texts == ["", ""] }

    page.window.undoManager?.undo()
    #expect(page.store.editor?.request.body == body)
    try await page.until("the body is there") { page.texts.isEmpty && page.has("Remove Body") }
    page.window.undoManager?.redo()
    #expect(page.store.editor?.request.body == nil)
  }

  private func makeStore(body: Data?) -> TestStoreOf<RequestEditor> {
    let state = withDependencies {
      $0.uuid = .incrementing
    } operation: {
      RequestEditor.State(request: request(body: body))
    }
    return TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.uuid = .incrementing
    }
  }

  private func request(body: Data?, source: RepeatableRequest.Source = .transaction) -> RepeatableRequest {
    RepeatableRequest(
      id: UUID(1),
      source: source,
      name: "Orders",
      method: "POST",
      urlString: "https://example.com/orders",
      headers: [OrderedRequestHeader(name: "Content-Type", value: "application/x-www-form-urlencoded")],
      body: body,
    )
  }
}
