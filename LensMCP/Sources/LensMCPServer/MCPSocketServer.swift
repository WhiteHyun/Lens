import Foundation
import LensMCPProtocol
import Synchronization

public struct ConnectedClient: Sendable, Equatable, Identifiable, Codable {
  public let id: UUID
  public let client: ClientIdentity?
  public let pid: Int32
  public let connectedAt: Date
  public var lastCallAt: Date?
}

public final class MCPSocketServer: Sendable {
  public typealias CallObserver = @Sendable (_ tool: String, _ client: ClientIdentity?, _ failed: Bool) -> Void

  public typealias AppSessionHandler = @Sendable (
    _ incoming: AsyncStream<WireFrame>,
    _ send: @escaping @Sendable (WireFrame) -> Void,
  ) -> Void

  public typealias StoreHandler = @Sendable (WireFrame) -> WireFrame?

  private let path: String
  private let appVersion: String
  private let toolbox: MCPToolbox
  private let wireVersion: Int
  private let appSignature: PeerSignature?
  private let appSession: AppSessionHandler?
  private let store: StoreHandler?
  private let onCall: CallObserver?
  private let acceptsAgents: Mutex<Bool>
  private let registry: Registry = .init()
  private let listener: Mutex<DispatchSourceRead?> = .init(nil)
  private let acceptQueue: DispatchQueue = .init(label: "lens.mcp.accept")

  public init(
    path: String,
    appVersion: String,
    toolbox: MCPToolbox,
    wireVersion: Int = MCPWire.version,
    acceptsAgents: Bool = true,
    appSignature: PeerSignature? = nil,
    appSession: AppSessionHandler? = nil,
    store: StoreHandler? = nil,
    onCall: CallObserver? = nil,
  ) {
    self.onCall = onCall
    self.path = path
    self.appVersion = appVersion
    self.toolbox = toolbox
    self.wireVersion = wireVersion
    self.acceptsAgents = Mutex(acceptsAgents)
    self.appSignature = appSignature
    self.appSession = appSession
    self.store = store
  }

  public func setAcceptsAgents(_ accepts: Bool) async {
    let changed = acceptsAgents.withLock { current in
      defer { current = accepts }
      return current != accepts
    }
    guard changed, !accepts else { return }
    await registry.disconnectAgents()
  }

  public var clientUpdates: AsyncStream<[ConnectedClient]> {
    get async { await registry.updates() }
  }

  public func connectedClients() async -> [ConnectedClient] {
    await registry.clients
  }

  public func setAccess(_ access: ToolAccess) async {
    await registry.setAccess(access)
  }

  public func start() throws {
    try FileManager.default.createDirectory(
      at: URL(filePath: path).deletingLastPathComponent(),
      withIntermediateDirectories: true,
    )
    let fd = try UnixSocket.listen(path: path)
    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
    source.setEventHandler { [self] in
      while let connection = UnixSocket.accept(fd) {
        let signature = appSignature
        serve(FrameChannel(socket: connection)) {
          signature?.isSatisfied(byPeerOf: connection) ?? false
        }
      }
    }
    source.setCancelHandler { Darwin.close(fd) }
    listener.withLock { current in
      current?.cancel()
      current = source
    }
    source.resume()
  }

  public func stop() {
    listener.withLock { current in
      current?.cancel()
      current = nil
    }
    unlink(path)
    Task { await registry.disconnectAll() }
  }

  private func serve(_ channel: FrameChannel, peerIsLens: @escaping @Sendable () -> Bool) {
    Task { [self, registry, toolbox, wireVersion, appVersion, appSession, store] in
      var clientID: UUID?
      var caller: ClientIdentity?
      var appFrames: AsyncStream<WireFrame>.Continuation?
      var isStore = false
      for await frame in channel.messages {
        if let appFrames {
          appFrames.yield(frame)
          continue
        }
        if isStore {
          if let reply = store?(frame) {
            channel.send(reply)
          }
          continue
        }
        switch MCPWire.Message(frame: frame) {
        case let .hello(wire, role, _, client, pid):
          if let refusal = refusal(wire: wire, role: role, peerIsLens: peerIsLens) {
            channel.send(MCPWire.Message.reject(reason: refusal).frame)
            channel.close()
            return
          }
          caller = client
          let id = await registry.add(client: client, pid: pid, role: role, channel: channel) { access in
            MCPWire.Message.welcome(wire: wireVersion, appVersion: appVersion, access: access)
          }
          if role == .mcp || role == .cli, !acceptsAgents.withLock({ $0 }) {
            await registry.remove(id)
            return
          }
          clientID = id
          isStore = role == .store
          if role == .app, let appSession {
            let (stream, continuation) = AsyncStream.makeStream(of: WireFrame.self)
            appFrames = continuation
            appSession(stream) { channel.send($0) }
          }

        case let .call(id, tool, arguments):
          guard let clientID else { continue }
          await registry.noteCall(clientID)
          Task { [caller, onCall] in
            let result = await toolbox.call(tool, arguments: arguments, client: caller)
            channel.send(MCPWire.Message.result(id: id, result: result).frame)
            if !result.requiresApp {
              onCall?(tool, caller, result.isError)
            }
          }

        default:
          continue
        }
      }
      appFrames?.finish()
      if let clientID {
        await registry.remove(clientID)
      }
      channel.close()
    }
  }

  private func refusal(wire: Int, role: MCPWire.Role, peerIsLens: () -> Bool) -> String? {
    guard wire == wireVersion else { return Self.outdatedReason }
    switch role {
    case .app, .store:
      return peerIsLens() ? nil : Self.notLensReason
    case .mcp, .cli:
      return acceptsAgents.withLock { $0 } ? nil : Self.mcpOffReason
    }
  }

  static let mcpOffReason = """
    Lens's MCP server is off. Turn it on in Lens under Settings > MCP, or run `lens mcp on`, then retry.
    """

  static let notLensReason = "Only Lens itself can connect as the app."

  static let outdatedReason = """
    Lens was updated and this MCP connection is out of date. Reconnect the Lens MCP server in your client \
    (in Claude Code: /mcp, select lens, Reconnect).
    """
}

private actor Registry {
  private(set) var clients: [ConnectedClient] = []
  private var channels: [UUID: FrameChannel] = [:]
  private var appChannels: [UUID: FrameChannel] = [:]
  private var observers: [UUID: AsyncStream<[ConnectedClient]>.Continuation] = [:]
  private var access: ToolAccess = .coreReadOnly

  func add(
    client: ClientIdentity?,
    pid: Int32,
    role: MCPWire.Role,
    channel: FrameChannel,
    welcome: (ToolAccess) -> MCPWire.Message,
  ) -> UUID {
    let id = UUID()
    guard role == .mcp || role == .cli else {
      channel.send(welcome(ToolAccess(control: true, fullTools: true)).frame)
      appChannels[id] = channel
      return id
    }
    channel.send(welcome(access).frame)
    let entry = ConnectedClient(id: id, client: client, pid: pid, connectedAt: Date(), lastCallAt: nil)
    clients.append(entry)
    channels[entry.id] = channel
    publish()
    return entry.id
  }

  func setAccess(_ access: ToolAccess) {
    guard access != self.access else { return }
    self.access = access
    let message = MCPWire.Message.access(access).frame
    for channel in channels.values {
      channel.send(message)
    }
  }

  func noteCall(_ id: UUID) {
    guard let index = clients.firstIndex(where: { $0.id == id }) else { return }
    clients[index].lastCallAt = Date()
    publish()
  }

  func remove(_ id: UUID) {
    appChannels.removeValue(forKey: id)?.close()
    guard channels[id] != nil else { return }
    clients.removeAll { $0.id == id }
    channels.removeValue(forKey: id)?.close()
    publish()
  }

  func disconnectAgents() {
    for channel in channels.values {
      channel.close()
    }
    channels.removeAll()
    clients.removeAll()
    publish()
  }

  func disconnectAll() {
    disconnectAgents()
    for channel in appChannels.values {
      channel.close()
    }
    appChannels.removeAll()
  }

  func updates() -> AsyncStream<[ConnectedClient]> {
    let (stream, continuation) = AsyncStream.makeStream(of: [ConnectedClient].self)
    let id = UUID()
    observers[id] = continuation
    continuation.yield(clients)
    continuation.onTermination = { _ in
      Task { await self.removeObserver(id) }
    }
    return stream
  }

  private func removeObserver(_ id: UUID) {
    observers.removeValue(forKey: id)
  }

  private func publish() {
    for observer in observers.values {
      observer.yield(clients)
    }
  }
}
