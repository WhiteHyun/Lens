import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL

public enum FailureReason: String, Sendable, Codable, CaseIterable {
  case hostNotFound
  case connectionRefused
  case noRoute
  case timedOut
  case certificateNotTrusted
  case serverClosed
  case clientClosed
  case localServiceProtected
  case unknown

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self = Self(rawValue: value) ?? .unknown
  }

  public var englishSentence: String? {
    switch self {
    case .hostNotFound: "The server’s name couldn’t be found."
    case .connectionRefused: "The server refused the connection."
    case .noRoute: "The server can’t be reached over this network."
    case .timedOut: "The server didn’t answer in time."
    case .certificateNotTrusted: "The server’s certificate isn’t trusted."
    case .serverClosed: "The server closed the connection before the whole response arrived."
    case .clientClosed: "The app that sent the request closed the connection before the whole response arrived."
    case .localServiceProtected: "Lens doesn’t let other devices reach this Mac’s own services."
    case .unknown: nil
    }
  }

  public init?(englishSentence: String) {
    guard let reason = Self.allCases.first(where: { $0.englishSentence == englishSentence }) else { return nil }
    self = reason
  }
}

extension FailureReason {
  public init(_ error: any Error) {
    switch error {
    case let error as NIOConnectionError:
      self.init(attempts: error.connectionErrors.map(\.error))

    case let error as IOError:
      self.init(errno: error.errnoCode)

    case let error as URLError:
      self.init(url: error.code)

    case let NIOSSLError.handshakeFailed(.sslError(stack)):
      self.init(handshake: stack)

    case let error as NIOSSLExtraError where error == .failedToValidateHostname:
      self = .certificateNotTrusted

    case MITMSetupError.localServiceProtected:
      self = .localServiceProtected

    case ChannelError.connectTimeout, MITMSetupError.originTLSHandshakeTimedOut:
      self = .timedOut

    case HTTPParserError.invalidEOFState, NIOSSLError.uncleanShutdown, MITMSetupError.originClosedBeforeTLSHandshake:
      self = .serverClosed

    default:
      self = .unknown
    }
  }

  init(attempts: [any Error]) {
    guard !attempts.isEmpty else {
      self = .hostNotFound
      return
    }
    let reasons = attempts.map { Self($0) }
    let telling: [Self] = [.connectionRefused, .timedOut, .serverClosed, .noRoute]
    self = telling.first { reasons.contains($0) } ?? .unknown
  }

  private init(errno code: CInt) {
    self =
      switch code {
      case ECONNREFUSED: .connectionRefused
      case EHOSTDOWN, EHOSTUNREACH, ENETDOWN, ENETUNREACH: .noRoute
      case ETIMEDOUT: .timedOut
      case ECONNABORTED, ECONNRESET, EPIPE: .serverClosed
      default: .unknown
      }
  }

  private init(url code: URLError.Code) {
    self =
      switch code {
      case .cannotFindHost, .dnsLookupFailed: .hostNotFound
      case .cannotConnectToHost: .connectionRefused
      case .notConnectedToInternet: .noRoute
      case .timedOut: .timedOut
      case .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
           .serverCertificateUntrusted: .certificateNotTrusted
      case .networkConnectionLost: .serverClosed
      default: .unknown
      }
  }

  private init(handshake stack: NIOBoringSSLErrorStack) {
    if stack.contains(where: { $0.description.contains("CERTIFICATE_VERIFY_FAILED") }) {
      self = .certificateNotTrusted
    } else {
      self = stack.contains(.eofDuringHandshake) ? .serverClosed : .unknown
    }
  }
}
