import Foundation
import LensFoundation
import Network
import ProxyEngine
import Synchronization

/// RFC 8252 7.3: the browser comes back from a login to a server on 127.0.0.1.
enum LoopbackAnswer {
  static func wait(
    on redirect: OAuth2Redirect,
    page: String,
    accepts: @escaping @Sendable (String) -> Bool,
    opened: @Sendable () async throws -> Void,
  ) async throws -> String {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(
      host: .ipv4(.loopback),
      port: NWEndpoint.Port(rawValue: redirect.port) ?? .any,
    )
    parameters.allowLocalEndpointReuse = true
    let listener: NWListener
    do {
      listener = try NWListener(using: parameters)
    } catch {
      throw OAuth2TokenError.port(redirect.port)
    }
    let queue = DispatchQueue(label: "com.whitehyun.Lens.oauth-answer")
    let readers = Readers()
    let (visits, continuation) = AsyncThrowingStream<Visit, any Error>.makeStream()
    listener.stateUpdateHandler = { state in
      switch state {
      case .ready:
        continuation.yield(.opened)
      case .failed, .waiting:
        continuation.finish(throwing: OAuth2TokenError.port(redirect.port))
      default:
        break
      }
    }
    listener.newConnectionHandler = { connection in
      readers.add(connection)
      connection.start(queue: queue)
      read(from: connection) { head in
        readers.remove(connection)
        guard let query = query(of: head, path: redirect.path), accepts(query) else {
          answer(connection, status: "404 Not Found", page: "")
          return
        }
        answer(connection, status: "200 OK", page: page)
        continuation.yield(.answered(query))
      }
    }
    listener.start(queue: queue)
    defer {
      listener.cancel()
      readers.cancelAll()
    }

    for try await visit in visits {
      switch visit {
      case .opened:
        try await opened()
      case let .answered(query):
        return query
      }
    }
    throw CancellationError()
  }

  private enum Visit {
    case opened
    case answered(String)
  }

  static func query(of head: String, path: String) -> String? {
    let line = head.prefix { !$0.isNewline }.split(separator: " ")
    guard line.count == 3, line[0] == "GET", let address = URLComponents(string: String(line[1])) else { return nil }
    guard (address.path.isEmpty ? "/" : address.path) == path else { return nil }
    return address.percentEncodedQuery ?? ""
  }

  private static func read(
    from connection: NWConnection,
    head: Data = .init(),
    then: @escaping @Sendable (String) -> Void,
  ) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, isComplete, error in
      let head = head + (data ?? Data())
      if head.range(of: Data("\r\n\r\n".utf8)) != nil {
        then(String(decoding: head, as: UTF8.self))
      } else if isComplete || error != nil || head.count > 32768 {
        connection.cancel()
      } else {
        read(from: connection, head: head, then: then)
      }
    }
  }

  private static func answer(_ connection: NWConnection, status: String, page: String) {
    let body = Data(page.utf8)
    let head = [
      "HTTP/1.1 \(status)",
      "Content-Type: text/html; charset=utf-8",
      "Content-Length: \(body.count)",
      "Cache-Control: no-store",
      "Referrer-Policy: no-referrer",
      "Connection: close",
    ].joined(separator: "\r\n") + "\r\n\r\n"
    connection.send(
      content: Data(head.utf8) + body,
      contentContext: .finalMessage,
      isComplete: true,
      completion: .contentProcessed { _ in connection.cancel() },
    )
  }
}

private final class Readers: Sendable {
  private let connections: Mutex<[ObjectIdentifier: NWConnection]> = .init([:])

  func add(_ connection: NWConnection) {
    connections.withLock { $0[ObjectIdentifier(connection)] = connection }
  }

  func remove(_ connection: NWConnection) {
    connections.withLock { $0[ObjectIdentifier(connection)] = nil }
  }

  func cancelAll() {
    let left = connections.withLock { connections in
      defer { connections.removeAll() }
      return Array(connections.values)
    }
    for connection in left {
      connection.cancel()
    }
  }
}
