import CodeEditorUI
import Foundation
import LensFoundation
import ProxyEngine

@Observable
@MainActor
final class BodyEditState {
  var text: String
  var format: CodeEditorFormat
  private(set) var held: HeldBody?
  @ObservationIgnored private(set) var reading: Task<Void, Never>?
  let wasHeldAsText: Bool

  private let data: Data?

  init(_ data: Data?, headers: [(String, String)]) {
    self.data = data
    let short = HeldBody(short: data, headers: headers)
    held = short
    wasHeldAsText = data?.isEmpty == false && short?.isText != false
    text = short?.text ?? ""
    format = short?.format ?? HeldBody.format(of: "", headers: headers)
    guard short == nil else { return }
    reading = Task { [weak self] in
      let body = await HeldBody.read(data, headers: headers)
      self?.show(body)
    }
  }

  deinit {
    reading?.cancel()
  }

  private func show(_ body: HeldBody) {
    held = body
    text = body.text
    format = body.format
  }

  var isEmpty: Bool {
    held?.isText == true && text.isEmpty
  }

  var isEdited: Bool {
    guard let held else { return false }
    return text.utf16.count != held.text.utf16.count || !text.hasSameBytes(as: held.text)
  }

  func message(with rows: [EditableHeader]) -> (headers: [(String, String)], body: Data?) {
    let headers = rows.map { ($0.name, $0.value) }
    guard isEdited else { return (headers, data) }
    var heldEncoding: String.Encoding?
    if case let .text(encoding) = held?.content {
      heldEncoding = encoding
    }
    let sent = EditedBodyText.message(text, headers: headers, heldEncoding: heldEncoding) { rows[$0].isSetByHand }
    return (sent.headers, text.isEmpty ? nil : sent.body)
  }

  func rawText(_ sent: BreakpointMessage, startLine: String) -> String {
    var raw = startLine + "\r\n"
    for header in sent.headers {
      raw += "\(header.0): \(header.1)\r\n"
    }
    raw += "\r\n"
    guard let body = sent.body, !body.isEmpty else { return raw }
    return raw + (text.isEmpty ? "<\(body.count) bytes>" : text)
  }

  var placeholder: LocalizedStringResource? {
    guard text.isEmpty, let held, let data else { return nil }
    let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
    switch held.content {
    case .text:
      return nil
    case .binary:
      return "This body isn't text (\(size)). It goes on as it was held unless you type another one."
    case let .compressed(encodings):
      return "Lens can't decompress this body (\(encodings), \(size)). It goes on as it was held unless you type another one."
    }
  }
}
