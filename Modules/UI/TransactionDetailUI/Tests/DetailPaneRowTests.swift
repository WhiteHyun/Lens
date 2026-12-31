import AppKit
import CustomDump
import Foundation
import ProxyEngine
import SwiftUI
import Testing
@testable import TransactionDetailUI

struct KVRowTests {
  @Test
  func `header rows flag credential headers as sensitive`() {
    let rows = KVRow.headerRows([
      ("accept", "application/json"),
      ("authorization", "Bearer abc"),
      ("x-api-key", "secret"),
    ])
    #expect(rows.map(\.isSensitive) == [false, true, true])
  }

  @Test
  func `header rows preserve order keys values and indices`() {
    let rows = KVRow.headerRows([
      (":method", "GET"),
      (":authority", "api.lens.dev"),
    ])
    #expect(rows.map(\.id) == [0, 1])
    #expect(rows.map(\.key) == [":method", ":authority"])
    #expect(rows.map(\.value) == ["GET", "api.lens.dev"])
    #expect(rows.allSatisfy { !$0.isSensitive })
  }

  @Test
  func `header rows truncate values to a single line by default`() {
    let rows = KVRow.headerRows([("user-agent", "Lens/0.9.0")])
    #expect(rows.first?.lineLimit == 1)
  }

  @Test
  func `plain rows are never sensitive even for credential like keys`() {
    let rows = KVRow.plainRows([("authorization", "x"), ("token", "y")])
    #expect(rows.allSatisfy { !$0.isSensitive })
  }

  @Test
  func `plain rows wrap values when requested`() {
    let wrapped = KVRow.plainRows([("URL", "https://example.com/very/long")], wrapValues: true)
    #expect(wrapped.first?.lineLimit == nil)

    let clamped = KVRow.plainRows([("team", "core")])
    #expect(clamped.first?.lineLimit == 1)
  }

  @Test
  func `a form's rows are those of a query, a repeated name and a field without a value with them`() throws {
    let form = try #require(FormBody(Data("team=core&password=x&team=web&flag".utf8)))
    expectNoDifference(form.rows, [
      KVRow(id: 0, key: "team", value: "core"),
      KVRow(id: 1, key: "password", value: "x"),
      KVRow(id: 2, key: "team", value: "web"),
      KVRow(id: 3, key: "flag", value: ""),
    ])
  }
}

struct HeaderRevealStateTests {
  private let firstID: UUID = .init(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
  private let secondID: UUID = .init(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2))

  @Test
  func `a reused header row is masked before the new transaction reset runs`() throws {
    let first = try #require(KVRow.headerRows([("Authorization", "Bearer first")]).first)
    let second = try #require(KVRow.headerRows([("Authorization", "Bearer second")]).first)
    var state = HeaderRevealState()
    state.toggle(first, in: firstID)

    #expect(state.isRevealed(first, in: firstID))
    #expect(!state.isRevealed(second, in: secondID))

    expectDifference(state) {
      state.reset(for: secondID)
    } changes: {
      $0 = HeaderRevealState(transactionID: secondID)
    }
    state.reset(for: firstID)
    #expect(!state.isRevealed(first, in: firstID))
  }

  @Test
  func `same transaction refresh preserves consent and tapping again hides the row`() throws {
    let row = try #require(KVRow.headerRows([("Set-Cookie", "session=secret")]).first)
    var state = HeaderRevealState()
    state.toggle(row, in: firstID)
    let revealed = state

    state.reset(for: firstID)
    expectNoDifference(state, revealed)
    state.toggle(row, in: firstID)
    #expect(!state.isRevealed(row, in: firstID))
  }

  @Test
  func `reveals do not cross header names indices or transactions`() throws {
    let row = try #require(KVRow.headerRows([("Authorization", "secret")]).first)
    var state = HeaderRevealState()
    state.toggle(row, in: firstID)

    #expect(state.isRevealed(KVRow(id: 0, key: "authorization", value: "secret"), in: firstID))
    #expect(!state.isRevealed(KVRow(id: 0, key: "Cookie", value: "secret"), in: firstID))
    #expect(!state.isRevealed(KVRow(id: 1, key: "Authorization", value: "secret"), in: firstID))
    state.toggle(row, in: secondID)
    #expect(state.isRevealed(row, in: secondID))
    #expect(!state.isRevealed(row, in: firstID))
  }

  @Test
  func `plain rows never acquire reveal consent`() throws {
    let row = try #require(KVRow.plainRows([("URL", "https://example.com")]).first)
    var state = HeaderRevealState()
    state.toggle(row, in: firstID)
    expectNoDifference(state.revealedKeys, [])
  }
}

struct ResponsePaneSelectionTests {
  private let firstID: UUID = .init(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
  private let secondID: UUID = .init(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2))

  @Test
  func `raw response is inaccessible before the transaction change callback`() {
    var selection = ResponsePaneSelection()
    selection.select(.raw, for: firstID)
    expectNoDifference(selection.segment(for: firstID), .raw)
    expectNoDifference(selection.segment(for: secondID), .body)

    selection.update(for: secondID)
    expectNoDifference(selection.segment(for: firstID), .body)
    selection.select(.raw, for: secondID)
    expectNoDifference(selection.segment(for: secondID), .raw)
    expectNoDifference(selection.segment(for: firstID), .body)
  }

  @Test(arguments: [ResponseSegment.body, .headers, .cookies])
  func `ordinary response navigation survives transaction changes`(segment: ResponseSegment) {
    var selection = ResponsePaneSelection()
    selection.select(segment, for: firstID)
    expectNoDifference(selection.segment(for: secondID), segment)
    selection.update(for: secondID)
    expectNoDifference(selection.segment, segment)
  }

  @Test
  func `same transaction updates preserve an intentional raw selection`() {
    var selection = ResponsePaneSelection()
    selection.select(.raw, for: firstID)
    let original = selection
    selection.update(for: firstID)
    expectNoDifference(selection, original)
  }
}

struct ResponseBodyModeTests {
  @Test
  func `only html offers preview`() {
    #expect(ResponseBodyMode.modes(for: .html) == [.pretty, .raw, .preview])
  }

  @Test
  func `images and bytes offer nothing to choose from`() {
    #expect(ResponseBodyMode.modes(for: .image("png")).isEmpty)
    #expect(ResponseBodyMode.modes(for: .binary).isEmpty)
  }

  @Test
  func `json and text are pretty and raw only`() {
    #expect(ResponseBodyMode.modes(for: .json) == [.pretty, .raw])
    #expect(ResponseBodyMode.modes(for: .plainText) == [.pretty, .raw])
    #expect(ResponseBodyMode.modes(for: .xml) == [.pretty, .raw])
    #expect(ResponseBodyMode.modes(for: .unknown) == [.pretty, .raw])
  }
}
