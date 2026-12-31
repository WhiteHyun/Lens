import Foundation
import LensFoundation
import ProxyEngine
import SwiftUI

struct EditableHeader: Identifiable {
  let id: UUID = .init()
  var name: String
  var value: String
  var isEnabled: Bool
  private let held: (name: String, value: String)?

  init(name: String, value: String, isEnabled: Bool = true) {
    self.name = name
    self.value = value
    self.isEnabled = isEnabled
    held = nil
  }

  init(held header: (String, String)) {
    (name, value) = header
    isEnabled = true
    held = header
  }

  var isSent: Bool {
    isEnabled && !name.trimmingCharacters(in: .whitespaces).isEmpty
  }

  var isSetByHand: Bool {
    guard let held else { return true }
    return !name.hasSameBytes(as: held.name) || !value.hasSameBytes(as: held.value)
  }
}

@Observable
@MainActor
final class RequestEditState: HeldMessageEdit {
  var method: String
  var address: HeldAddress
  var headers: [EditableHeader]
  var auth: AuthFields
  let body: BodyEditState

  let held: BreakpointMessage
  private let heldMethod: String
  private let heldAuth: AuthFields
  private let heldAuthorization: (name: String, value: String)?
  private let rowsBeforeAuthorization: Set<EditableHeader.ID>

  init(method: String, url: String, headers: [(String, String)], body: Data?) {
    self.method = method
    heldMethod = method
    address = HeldAddress(url)
    self.body = BodyEditState(body, headers: headers)
    held = BreakpointMessage(start: .request(method: method), headers: headers, body: body)

    var rows = headers.map { EditableHeader(held: $0) }
    if let index = rows.firstIndex(where: { $0.name.lowercased() == "authorization" }) {
      rowsBeforeAuthorization = Set(rows[..<index].map(\.id))
      let row = rows.remove(at: index)
      heldAuthorization = (row.name, row.value)
    } else {
      rowsBeforeAuthorization = []
      heldAuthorization = nil
    }
    heldAuth = AuthFields(headerValue: heldAuthorization?.value)
    auth = heldAuth
    self.headers = rows
  }

  var hasBodyToEdit: Bool {
    body.wasHeldAsText
  }

  func addHeader() {
    headers.append(EditableHeader(name: "", value: ""))
  }

  func removeHeader(at offsets: IndexSet) {
    headers.remove(atOffsets: offsets)
  }

  var isEdited: Bool {
    !reconstructMethod().hasSameBytes(as: heldMethod) || address.isEdited
      || !EditableHeader.areEqual(reconstructHeaders(), held.headers) || body.isEdited
  }

  func reconstructURL() -> String {
    address.sent
  }

  func reconstructHeaders() -> [(String, String)] {
    sentRows.map { ($0.name, $0.value) }
  }

  var sentRows: [EditableHeader] {
    var result = [EditableHeader]()
    var place = 0
    for header in headers where header.isSent {
      result.append(header)
      if rowsBeforeAuthorization.contains(header.id) {
        place = result.count
      }
    }

    if let heldAuthorization {
      if let value = reconstructAuthorization(held: heldAuthorization.value) {
        result.insert(EditableHeader(name: heldAuthorization.name, value: value), at: place)
      }
    } else if let value = auth.headerValue {
      result.append(EditableHeader(name: "Authorization", value: value))
    }
    return result
  }

  private func reconstructAuthorization(held: String) -> String? {
    auth.type == heldAuth.type && auth.headerValue == heldAuth.headerValue ? held : auth.headerValue
  }

  private func reconstructMethod() -> String {
    let typed = method.trimmingCharacters(in: .whitespacesAndNewlines)
    return typed.isEmpty ? heldMethod : typed
  }

  var start: BreakpointMessage.Start {
    .request(method: reconstructMethod())
  }

  var startLine: String {
    "\(reconstructMethod()) \(reconstructURL()) HTTP/1.1"
  }

  func buildModifiedInterception(from original: BreakpointInterception) -> BreakpointInterception {
    let edited = edited
    var modified = original
    modified.method = reconstructMethod()
    modified.url = reconstructURL()
    modified.headers = edited.headers
    modified.body = edited.body
    return modified
  }
}

@Observable
@MainActor
final class ResponseEditState: HeldMessageEdit {
  var statusCode: String
  var statusMessage: String
  var headers: [EditableHeader]
  let body: BodyEditState

  let held: BreakpointMessage
  private let requestMethod: String
  private let heldStatusCode: UInt?
  private let heldStatusMessage: String?

  init(
    requestMethod: String = "GET",
    headers: [(String, String)],
    body: Data?,
    statusCode: UInt?,
    statusMessage: String?,
  ) {
    self.statusCode = statusCode.map { String($0) } ?? ""
    heldStatusCode = statusCode
    self.statusMessage = statusMessage ?? ""
    heldStatusMessage = statusMessage
    self.headers = headers.map { EditableHeader(held: $0) }
    self.body = BodyEditState(body, headers: headers)
    self.requestMethod = requestMethod
    held = BreakpointMessage(
      start: .response(status: statusCode ?? 200, requestMethod: requestMethod),
      headers: headers,
      body: body,
      isStreaming: body == nil && headers
        .contains { $0.0.lowercased() == "content-type" && $0.1.lowercased().hasPrefix("text/event-stream") },
    )
  }

  var hasBodyToEdit: Bool {
    held.start.allowsBody && body.wasHeldAsText
  }

  func addHeader() {
    headers.append(EditableHeader(name: "", value: ""))
  }

  func removeHeader(at offsets: IndexSet) {
    headers.remove(atOffsets: offsets)
  }

  var isEdited: Bool {
    reconstructStatusCode() != heldStatusCode || !statusMessage.hasSameBytes(as: heldStatusMessage ?? "")
      || !EditableHeader.areEqual(sentRows.map { ($0.name, $0.value) }, held.headers) || body.isEdited
  }

  var sentRows: [EditableHeader] {
    headers.filter(\.isSent)
  }

  private func reconstructStatusCode() -> UInt? {
    guard let code = UInt(statusCode.trimmingCharacters(in: .whitespaces)), (100 ... 999).contains(code) else {
      return heldStatusCode
    }
    return code
  }

  var start: BreakpointMessage.Start {
    .response(status: reconstructStatusCode() ?? 200, requestMethod: requestMethod)
  }

  var startLine: String {
    let code = reconstructStatusCode().map { String($0) } ?? "200"
    return "HTTP/1.1 \(code) \(statusMessage.isEmpty ? "OK" : statusMessage)"
  }

  func buildModifiedInterception(from original: BreakpointInterception) -> BreakpointInterception {
    let edited = edited
    var modified = original
    modified.headers = edited.headers
    modified.body = edited.body
    modified.statusCode = reconstructStatusCode()
    if !statusMessage.hasSameBytes(as: heldStatusMessage ?? "") {
      modified.statusMessage = statusMessage.isEmpty ? nil : statusMessage
    }
    return modified
  }
}

extension EditableHeader {
  fileprivate static func areEqual(_ lhs: [(String, String)], _ rhs: [(String, String)]) -> Bool {
    lhs.elementsEqual(rhs) { $0.0.hasSameBytes(as: $1.0) && $0.1.hasSameBytes(as: $1.1) }
  }
}
