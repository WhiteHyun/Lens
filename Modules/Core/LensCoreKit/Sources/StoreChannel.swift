import Foundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import SQLiteData
import Synchronization

nonisolated enum StoreEnvelope: Codable, Sendable {
  case hello(revision: Int)
  case command(StoreCommand)
  case reply(StoreReply)

  var frame: WireFrame? {
    try? PayloadFrameCoder.frame(self)
  }

  init?(frame: WireFrame) {
    guard let envelope = try? PayloadFrameCoder.decode(StoreEnvelope.self, from: frame) else { return nil }
    self = envelope
  }
}

public final nonisolated class StoreService: Sendable {
  private let open: @Sendable () throws -> any DatabaseWriter
  private let executor: Mutex<StoreExecutor?> = .init(nil)

  public init(open: @escaping @Sendable () throws -> any DatabaseWriter) {
    self.open = open
  }

  public var handler: MCPSocketServer.StoreHandler {
    { [self] frame in
      switch StoreEnvelope(frame: frame) {
      case .hello:
        StoreEnvelope.hello(revision: CoreProtocol.revision).frame
      case let .command(command):
        StoreEnvelope.reply(run(command)).frame
      case .reply, nil:
        nil
      }
    }
  }

  func run(_ command: StoreCommand) -> StoreReply {
    let ready: StoreExecutor
    do {
      ready = try executor.withLock { current in
        if let current {
          return current
        }
        let opened = try StoreExecutor(database: open())
        current = opened
        return opened
      }
    } catch {
      return .failed(.transfer(.databaseUnavailable(error.localizedDescription)))
    }
    return ready.run(command)
  }
}

public final nonisolated class StoreChannel: Sendable {
  public enum ConnectError: Error, Equatable {
    case unreachable
    case refused(String)
    case incompatible
  }

  private struct Connection {
    var socket: Int32
    var buffer: Data = .init()
  }

  private let connection: Mutex<Connection?>

  private init(socket: Int32) {
    connection = Mutex(Connection(socket: socket))
  }

  deinit {
    close()
  }

  public static func connect(
    socketPath: String = MCPWire.defaultSocketPath(),
    appVersion: String,
    timeout: TimeInterval = 10,
  ) throws(ConnectError) -> StoreChannel {
    guard let socket = try? UnixSocket.connect(path: socketPath) else { throw .unreachable }
    var limit = timeval(tv_sec: Int(timeout), tv_usec: 0)
    setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    let channel = StoreChannel(socket: socket)
    let hello = MCPWire.Message.hello(
      wire: MCPWire.version,
      role: .store,
      bridgeVersion: appVersion,
      client: nil,
      pid: ProcessInfo.processInfo.processIdentifier,
    ).frame
    switch channel.exchange(hello).flatMap(MCPWire.Message.init(frame:)) {
    case .welcome:
      break

    case let .reject(reason):
      channel.close()
      throw .refused(reason)

    default:
      channel.close()
      throw .unreachable
    }
    guard
      let frame = StoreEnvelope.hello(revision: CoreProtocol.revision).frame,
      case .hello(CoreProtocol.revision) = channel.exchange(frame).flatMap(StoreEnvelope.init(frame:))
    else {
      channel.close()
      throw .incompatible
    }
    return channel
  }

  public func send(_ command: StoreCommand) -> StoreReply {
    guard
      let frame = StoreEnvelope.command(command).frame,
      case let .reply(reply) = exchange(frame).flatMap(StoreEnvelope.init(frame:))
    else {
      return .failed(.transfer(.noReply))
    }
    return reply
  }

  public var isConnected: Bool {
    connection.withLock { $0 != nil }
  }

  public func close() {
    connection.withLock { current in
      if let socket = current?.socket {
        Darwin.close(socket)
      }
      current = nil
    }
  }

  private func exchange(_ frame: WireFrame) -> WireFrame? {
    connection.withLock { current in
      guard var open = current else { return nil }
      guard Self.write(WireFraming.encode(frame), to: open.socket), let answer = Self.read(&open) else {
        Darwin.close(open.socket)
        current = nil
        return nil
      }
      current = open
      return answer
    }
  }

  private static func write(_ data: Data, to socket: Int32) -> Bool {
    var sent = 0
    while sent < data.count {
      let count = data.withUnsafeBytes { bytes in
        Darwin.write(socket, bytes.baseAddress?.advanced(by: sent), data.count - sent)
      }
      if count <= 0 {
        if count < 0, errno == EINTR {
          continue
        }
        return false
      }
      sent += count
    }
    return true
  }

  private static func read(_ connection: inout Connection) -> WireFrame? {
    var chunk = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
      if let frames = try? WireFraming.decode(&connection.buffer), let frame = frames.first {
        return frame
      }
      let count = Darwin.read(connection.socket, &chunk, chunk.count)
      if count <= 0 {
        if count < 0, errno == EINTR {
          continue
        }
        return nil
      }
      connection.buffer.append(contentsOf: chunk[0 ..< count])
    }
  }
}
