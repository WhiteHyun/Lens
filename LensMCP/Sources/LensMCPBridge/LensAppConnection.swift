import Foundation
import LensMCPProtocol

public actor LensAppConnection {
  private enum State {
    case disconnected
    case connected(FrameChannel)
    case rejected(String)
  }

  public static let notReachableMessage = """
    Lens is not reachable. Open Lens and turn on Settings > MCP (the MCP server is off by default), then retry this tool call.
    """

  private let socketPath: String
  private let role: MCPWire.Role
  private let bridgeVersion: String
  private let wireVersion: Int
  private let timeout: Duration
  private var client: ClientIdentity?
  private var introduced = false
  private var state: State = .disconnected
  private var handshake: CheckedContinuation<Void, Never>?
  private var connecting: Task<Void, Never>?
  private var pending: [Int: CheckedContinuation<ToolResult, Never>] = [:]
  public private(set) var access: ToolAccess = .coreReadOnly
  private var accessObservers: [UUID: AsyncStream<ToolAccess>.Continuation] = [:]
  private var nextID = 1
  private let launchApp: (@Sendable () async -> Bool)?
  private let launchWait: Duration
  private var lastLaunch: ContinuousClock.Instant?
  private var launching: Task<Void, Never>?
  private let openApp: (@Sendable () async -> Bool)?
  private var lastAppOpen: ContinuousClock.Instant?
  private var lastAppOpenWorked = false

  public init(
    socketPath: String,
    role: MCPWire.Role = .mcp,
    bridgeVersion: String,
    client: ClientIdentity?,
    wireVersion: Int = MCPWire.version,
    timeout: Duration = .seconds(30),
    launchApp: (@Sendable () async -> Bool)? = nil,
    openApp: (@Sendable () async -> Bool)? = nil,
    launchWait: Duration = .seconds(20),
  ) {
    self.socketPath = socketPath
    self.role = role
    self.bridgeVersion = bridgeVersion
    self.client = client
    self.wireVersion = wireVersion
    self.timeout = timeout
    self.launchApp = launchApp
    self.openApp = openApp
    self.launchWait = launchWait
  }

  func introduce(_ identity: ClientIdentity?) async {
    if !introduced {
      introduced = true
      client = identity
    }
    await connect()
  }

  func call(_ tool: String, arguments: JSONValue, from caller: ClientIdentity?) async -> ToolResult {
    guard caller != client else { return await call(tool, arguments: arguments) }
    let other = LensAppConnection(
      socketPath: socketPath,
      role: role,
      bridgeVersion: bridgeVersion,
      client: caller,
      wireVersion: wireVersion,
      timeout: timeout,
      launchApp: launchApp,
      openApp: openApp,
      launchWait: launchWait,
    )
    let result = await other.call(tool, arguments: arguments)
    await other.close()
    return result
  }

  func close() {
    if case let .connected(channel) = state {
      channel.close()
    }
  }

  public func connect() async {
    if case .connected = state {
      return
    }
    if let connecting {
      await connecting.value
      return
    }
    let attempt = Task { await openConnection() }
    connecting = attempt
    await attempt.value
    connecting = nil
  }

  public func connect(launchingIfNeeded: Bool) async {
    await connect()
    guard launchingIfNeeded, case .disconnected = state, let launchApp else { return }
    if let launching {
      await launching.value
      return
    }
    if let lastLaunch, ContinuousClock.now - lastLaunch < .seconds(30) {
      return
    }
    lastLaunch = .now
    let attempt = Task { await launchAndWait(launchApp) }
    launching = attempt
    await attempt.value
    launching = nil
  }

  private func launchAndWait(_ launchApp: @Sendable () async -> Bool) async {
    guard await launchApp() else { return }
    let deadline = ContinuousClock.now + launchWait
    while ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(250))
      await connect()
      if case .disconnected = state {} else {
        return
      }
    }
  }

  private func openConnection() async {
    guard let fd = try? UnixSocket.connect(path: socketPath) else {
      state = .disconnected
      return
    }
    let channel = FrameChannel(socket: fd)
    Task { [weak self] in
      for await frame in channel.messages {
        await self?.receive(frame, on: channel)
      }
      await self?.closed(channel)
    }
    channel.send(MCPWire.Message.hello(
      wire: wireVersion,
      role: role,
      bridgeVersion: bridgeVersion,
      client: client,
      pid: ProcessInfo.processInfo.processIdentifier,
    ).frame)

    let deadline = Task { [weak self] in
      try? await Task.sleep(for: .seconds(3))
      await self?.finishHandshake()
    }
    await withCheckedContinuation { continuation in
      handshake = continuation
    }
    deadline.cancel()
    if case .connected = state {
      return
    }
    if case .disconnected = state {
      channel.close()
    }
  }

  static func timeout(for tool: String, arguments: JSONValue, default defaultTimeout: Duration) -> Duration {
    if LensToolCatalog.approvalTools.contains(tool) {
      let seconds = arguments["timeout_seconds"]?.intValue.flatMap { $0 > 0 ? $0 : nil } ?? 30
      return max(defaultTimeout, LensToolCatalog.networkApprovalWindow + .seconds(seconds) + .seconds(5))
    }
    guard let seconds = arguments["timeout_seconds"]?.intValue, seconds > 0 else { return defaultTimeout }
    return max(defaultTimeout, .seconds(seconds) + .seconds(5))
  }

  public var isReachable: Bool {
    if case .disconnected = state {
      return false
    }
    return true
  }

  public func call(_ tool: String, arguments: JSONValue) async -> ToolResult {
    let result = await callOnce(tool, arguments: arguments)
    guard result.requiresApp else { return result }
    return await callWithApp(tool, arguments: arguments, refused: result)
  }

  private func callWithApp(_ tool: String, arguments: JSONValue, refused: ToolResult) async -> ToolResult {
    guard let openApp else { return refused }
    if lastAppOpen.map({ ContinuousClock.now - $0 >= .seconds(30) }) ?? true {
      lastAppOpen = .now
      lastAppOpenWorked = await openApp()
    }
    guard lastAppOpenWorked else { return refused }
    let deadline = ContinuousClock.now + launchWait
    while ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(500))
      let result = await callOnce(tool, arguments: arguments)
      guard result.requiresApp else { return result }
    }
    return refused
  }

  private func callOnce(_ tool: String, arguments: JSONValue) async -> ToolResult {
    if case .connected = state {} else {
      await connect(launchingIfNeeded: true)
    }
    switch state {
    case .disconnected:
      return .error(Self.notReachableMessage)
    case let .rejected(reason):
      return .error(reason)
    case let .connected(channel):
      let id = nextID
      nextID += 1
      channel.send(MCPWire.Message.call(id: id, tool: tool, arguments: arguments).frame)
      let timeout = Self.timeout(for: tool, arguments: arguments, default: timeout)
      let timer = Task { [weak self, timeout] in
        try? await Task.sleep(for: timeout)
        await self?.resolve(id, with: .error("Lens did not answer \(tool) within \(timeout). Try again."))
      }
      let result = await withCheckedContinuation { continuation in
        pending[id] = continuation
      }
      timer.cancel()
      return result
    }
  }

  public func accessChanges() -> AsyncStream<ToolAccess> {
    let (stream, continuation) = AsyncStream.makeStream(of: ToolAccess.self)
    let id = UUID()
    accessObservers[id] = continuation
    continuation.onTermination = { _ in
      Task { await self.removeAccessObserver(id) }
    }
    return stream
  }

  private func removeAccessObserver(_ id: UUID) {
    accessObservers.removeValue(forKey: id)
  }

  private func report(_ access: ToolAccess) {
    self.access = access
    for observer in accessObservers.values {
      observer.yield(access)
    }
  }

  private func receive(_ frame: WireFrame, on channel: FrameChannel) {
    switch MCPWire.Message(frame: frame) {
    case let .welcome(_, _, access):
      state = .connected(channel)
      report(access)
      finishHandshake()

    case let .access(access):
      report(access)

    case let .reject(reason):
      state = .rejected(reason)
      finishHandshake()

    case let .result(id, result):
      resolve(id, with: result)

    default:
      break
    }
  }

  private func closed(_ channel: FrameChannel) {
    channel.close()
    if case let .connected(current) = state, current === channel {
      state = .disconnected
      if access != .coreReadOnly {
        report(.coreReadOnly)
      }
    }
    finishHandshake()
    let waiting = pending
    pending.removeAll()
    for continuation in waiting.values {
      continuation.resume(returning: .error("Lens closed the MCP connection (it quit or MCP was turned off). Retry the call."))
    }
  }

  private func finishHandshake() {
    handshake?.resume()
    handshake = nil
  }

  private func resolve(_ id: Int, with result: ToolResult) {
    pending.removeValue(forKey: id)?.resume(returning: result)
  }
}
