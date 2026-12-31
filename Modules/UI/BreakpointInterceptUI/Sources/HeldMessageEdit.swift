import Foundation
import ProxyEngine

@MainActor
protocol HeldMessageEdit {
  var held: BreakpointMessage { get }
  var body: BodyEditState { get }
  var start: BreakpointMessage.Start { get }
  var startLine: String { get }
  var sentRows: [EditableHeader] { get }
}

extension HeldMessageEdit {
  var edited: BreakpointMessage {
    let (headers, body) = body.message(with: sentRows)
    return BreakpointMessage(start: start, headers: headers, body: body)
  }

  var sent: BreakpointMessage {
    edited.sent(inPlaceOf: held)
  }

  var headerChanges: HeaderChanges {
    HeaderChanges(from: sentRows, to: sent.headers)
  }

  func buildRawText() -> String {
    body.rawText(sent, startLine: startLine)
  }

  var isShownDecompressed: Bool {
    start.allowsBody && !body.isEdited && body.held?.isDecompressed == true
  }
}
