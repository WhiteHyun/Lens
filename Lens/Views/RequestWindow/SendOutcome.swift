import Foundation
import ProxyEngine
import RequestWindowFeature
import TrafficFeature

enum SendOutcome: Equatable {
  case answered(code: Int?, time: String)
  case cancelled(code: Int?)
  case failed
  case sending
  case unavailable

  @MainActor
  init(_ send: RequestEditor.LastSend, row: HttpTransaction?, isSending: Bool) {
    if send.failure != nil {
      self = .failed
    } else if let cancellation = send.cancellation {
      self = .cancelled(code: cancellation.hasResponse ? row?.statusCode : nil)
    } else if let row, row.statusCode != nil || [.completed, .failed].contains(row.connectionState) || !isSending {
      self = .answered(code: row.statusCode, time: TrafficTransactionRow.durationLabel(row))
    } else {
      self = isSending ? .sending : .unavailable
    }
  }

  var text: String {
    switch self {
    case let .answered(code, time):
      [code.map(String.init), time].compactMap(\.self).joined(separator: " · ")

    case let .cancelled(code):
      [code.map(String.init), String(localized: "Cancelled")].compactMap(\.self).joined(separator: " · ")

    case .failed: String(localized: "Failed")

    case .sending: String(localized: "Sending…")

    case .unavailable: String(localized: "Unavailable")
    }
  }
}
