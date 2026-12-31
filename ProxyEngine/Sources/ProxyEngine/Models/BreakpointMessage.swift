import Foundation

public struct BreakpointMessage: Sendable {
  public enum Start: Sendable, Equatable {
    case request(method: String)
    case response(status: UInt, requestMethod: String)

    public var allowsBody: Bool {
      switch self {
      case .request: true
      case let .response(_, requestMethod): !isBodilessStatus && requestMethod != "HEAD"
      }
    }

    fileprivate var isBodilessStatus: Bool {
      guard case let .response(status, _) = self else { return false }
      return (100 ..< 200).contains(status) || status == 204 || status == 304
    }
  }

  public var start: Start
  public var headers: [(String, String)]
  public var body: Data?
  public let isStreaming: Bool

  public init(start: Start, headers: [(String, String)], body: Data?, isStreaming: Bool = false) {
    self.start = start
    self.headers = headers
    self.body = body
    self.isStreaming = isStreaming
  }

  public func sent(inPlaceOf held: Self) -> Self {
    var sent = self
    guard start.allowsBody else {
      sent.body = nil
      if start.isBodilessStatus {
        sent.headers.removeAll { Self.isFraming($0.0) }
      }
      return sent
    }

    let framing = headers.filter { Self.isFraming($0.0) }
    let heldFraming = held.headers.filter { Self.isFraming($0.0) }
    let needsFraming = start != held.start && (heldFraming.isEmpty || held.start.isBodilessStatus)
    if held.isStreaming || (keepsBody(of: held) && !needsFraming), Self.areEqual(framing, heldFraming) {
      return sent
    }

    let place = headers.prefix { !Self.isFraming($0.0) }.count
    let length = ("Content-Length", "\(body?.count ?? 0)")
    sent.headers.removeAll { Self.isFraming($0.0) }
    sent.headers.insert(contentsOf: held.isStreaming ? heldFraming : [length], at: place)
    return sent
  }

  func keepsBody(of held: Self) -> Bool {
    (body ?? Data()) == (held.body ?? Data())
  }

  func keepsHeaders(of held: Self) -> Bool {
    Self.areEqual(headers, held.headers)
  }

  private static func isFraming(_ name: String) -> Bool {
    ["content-length", "transfer-encoding"].contains(name.lowercased())
  }

  private static func areEqual(_ lhs: [(String, String)], _ rhs: [(String, String)]) -> Bool {
    lhs.elementsEqual(rhs) { $0.0.utf8.elementsEqual($1.0.utf8) && $0.1.utf8.elementsEqual($1.1.utf8) }
  }
}
