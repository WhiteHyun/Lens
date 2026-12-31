import Foundation
import LensFoundation
import ProxyEngine

extension FailureReason {
  public nonisolated var sentence: LocalizedStringResource {
    switch self {
    case .hostNotFound: "The server’s name couldn’t be found."
    case .connectionRefused: "The server refused the connection."
    case .noRoute: "The server can’t be reached over this network."
    case .timedOut: "The server didn’t answer in time."
    case .certificateNotTrusted: "The server’s certificate isn’t trusted."
    case .serverClosed: "The server closed the connection before the whole response arrived."
    case .clientClosed: "The app that sent the request closed the connection before the whole response arrived."
    case .localServiceProtected: "Lens doesn’t let other devices reach this Mac’s own services."
    case .unknown: "Failed before the whole response arrived."
    }
  }

  public nonisolated static func localized(_ answer: String) -> String {
    guard let reason = FailureReason(englishSentence: answer) else { return answer }
    return catalogText(reason.sentence)
  }
}
