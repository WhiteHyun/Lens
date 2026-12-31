import Foundation
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensSync
import ProxyEngine
import SyncClient

@MainActor
@Observable
public final class RemoteCoreClient: CoreClient {
  public enum ConnectError: Error, Equatable {
    case unreachable
    case refused(String)
    case noWelcome
    case incompatible
  }

  public private(set) var proxyListener: ProxyListener = .init()

  @ObservationIgnored private let channel: FrameChannel
  @ObservationIgnored private var nextID = 1
  @ObservationIgnored private var pending: [Int: CheckedContinuation<CoreReply?, Never>] = [:]
  @ObservationIgnored private var trafficSubscribers: [Int: AsyncStream<TrafficMirrorBatch>.Continuation] = [:]
  @ObservationIgnored private var queueSubscribers: [Int: AsyncStream<BreakpointQueueSnapshot>.Continuation] = [:]
  @ObservationIgnored private var deviceSubscribers: [Int: AsyncStream<ProxyDevices>.Continuation] = [:]
  @ObservationIgnored private var matchCountSubscribers:
    [Int: AsyncStream<[UUID: MapLocalMatchCount]>.Continuation] = [:]
  @ObservationIgnored private var recordingSubscribers: [Int: AsyncStream<RecordingEvent>.Continuation] = [:]
  @ObservationIgnored private var probeSubscribers: [Int: AsyncStream<TrafficRow>.Continuation] = [:]
  @ObservationIgnored private var clientSubscribers: [Int: AsyncStream<[ConnectedClient]>.Continuation] = [:]
  @ObservationIgnored private var activitySubscribers: [Int: AsyncStream<[MCPActivityLog.Entry]>.Continuation] = [:]
  @ObservationIgnored private var syncSubscribers: [Int: AsyncStream<SpacesSync>.Continuation] = [:]
  @ObservationIgnored private var toolCallSubscription: Int?
  @ObservationIgnored private var toolHandler: (@MainActor (CoreToolCall) async -> ToolResult)?
  @ObservationIgnored private var listenerSubscription: Int?
  @ObservationIgnored private var refreshesInFlight = 0
  @ObservationIgnored private var reader: Task<Void, Never>?
  @ObservationIgnored private var isClosed = false
  @ObservationIgnored private var handshake: CheckedContinuation<MCPWire.Message?, Never>?
  @ObservationIgnored private var firstListener: CheckedContinuation<Void, Never>?
  @ObservationIgnored public var onDisconnect: (@MainActor () -> Void)?

  private init(channel: FrameChannel) {
    self.channel = channel
  }

  deinit {
    channel.close()
  }

  public static func connect(
    socketPath: String = MCPWire.defaultSocketPath(),
    appVersion: String,
    handshakeTimeout: Duration = .seconds(3),
    revision: Int = CoreProtocol.revision,
  ) async throws(ConnectError) -> RemoteCoreClient {
    guard let fd = try? UnixSocket.connect(path: socketPath) else { throw .unreachable }
    let channel = FrameChannel(socket: fd)
    channel.send(MCPWire.Message.hello(
      wire: MCPWire.version,
      role: .app,
      bridgeVersion: appVersion,
      client: nil,
      pid: ProcessInfo.processInfo.processIdentifier,
    ).frame)

    let client = RemoteCoreClient(channel: channel)
    let timeout = Task {
      try? await Task.sleep(for: handshakeTimeout)
      guard !Task.isCancelled else { return }
      channel.close()
    }
    let answer = await withCheckedContinuation { continuation in
      client.handshake = continuation
      client.reader = Task { [weak client] in
        for await frame in channel.messages {
          guard let client else { return }
          client.receive(frame)
        }
        client?.closed()
      }
    }
    switch answer {
    case .welcome:
      guard
        case let .hello(coreRevision) = await client.ask(.hello(revision: revision)),
        coreRevision == revision
      else {
        timeout.cancel()
        client.disconnect()
        throw .incompatible
      }
      await withCheckedContinuation { continuation in
        client.firstListener = continuation
        client.listenerSubscription = client.send(.subscribeProxyListener)
      }
      timeout.cancel()
      guard !client.isClosed else { throw .noWelcome }
      return client

    case let .reject(reason):
      timeout.cancel()
      client.disconnect()
      throw .refused(reason)

    default:
      timeout.cancel()
      client.disconnect()
      throw .noWelcome
    }
  }

  public func disconnect() {
    channel.close()
  }

  @discardableResult
  private func send(_ request: CoreRequest) -> Int {
    let (id, frame) = framed(request)
    if let frame {
      channel.send(frame)
    }
    return id
  }

  private func framed(_ request: CoreRequest) -> (id: Int, frame: WireFrame?) {
    let id = nextID
    nextID += 1
    let envelope = CoreEnvelope(type: CoreEnvelope.requestType, id: id, request: request)
    return (id, try? CoreFrameCoder.frame(envelope))
  }

  private func ask(_ request: CoreRequest) async -> CoreReply? {
    guard !isClosed else { return nil }
    let id = send(request)
    return await withCheckedContinuation { pending[id] = $0 }
  }

  private func receive(_ frame: WireFrame) {
    if let handshake {
      self.handshake = nil
      handshake.resume(returning: MCPWire.Message(frame: frame))
      return
    }
    guard let envelope = try? CoreFrameCoder.envelope(from: frame) else { return }
    switch envelope.type {
    case CoreEnvelope.replyType:
      guard let id = envelope.id else { return }
      pending.removeValue(forKey: id)?.resume(returning: envelope.reply)

    case CoreEnvelope.eventType:
      guard let id = envelope.id else { return }
      switch envelope.event {
      case let .traffic(batch):
        trafficSubscribers[id]?.yield(batch)

      case let .breakpointQueue(snapshot):
        queueSubscribers[id]?.yield(snapshot)

      case let .mapLocalMatchCounts(counts):
        matchCountSubscribers[id]?.yield(counts)

      case let .proxyDevices(devices):
        deviceSubscribers[id]?.yield(devices)

      case let .recording(event):
        recordingSubscribers[id]?.yield(event)

      case let .probe(row):
        probeSubscribers[id]?.yield(row)

      case let .mcpClients(list):
        clientSubscribers[id]?.yield(list)

      case let .mcpActivity(list):
        activitySubscribers[id]?.yield(list)

      case let .sync(state):
        syncSubscribers[id]?.yield(state)

      case let .toolCall(call):
        guard id == toolCallSubscription, let toolHandler else { return }
        Task {
          let result = await toolHandler(call)
          send(.toolResult(call: call.call, CoreToolAnswer(result)))
        }

      case let .proxyListener(listener):
        guard id == listenerSubscription else { return }
        if refreshesInFlight == 0 {
          proxyListener = listener
        }
        firstListener?.resume()
        firstListener = nil

      case nil:
        break
      }

    default:
      break
    }
  }

  private func closed() {
    isClosed = true
    channel.close()
    handshake?.resume(returning: nil)
    handshake = nil
    firstListener?.resume()
    firstListener = nil
    if proxyListener.isRunning {
      proxyListener = ProxyListener(generation: proxyListener.generation &+ 1)
    }
    let waiting = pending
    pending.removeAll()
    for continuation in waiting.values {
      continuation.resume(returning: nil)
    }
    for value in trafficSubscribers.values {
      value.finish()
    }
    trafficSubscribers.removeAll()
    for value in queueSubscribers.values {
      value.finish()
    }
    queueSubscribers.removeAll()
    for value in matchCountSubscribers.values {
      value.finish()
    }
    matchCountSubscribers.removeAll()
    for value in deviceSubscribers.values {
      value.finish()
    }
    deviceSubscribers.removeAll()
    for value in recordingSubscribers.values {
      value.finish()
    }
    recordingSubscribers.removeAll()
    for value in probeSubscribers.values {
      value.finish()
    }
    probeSubscribers.removeAll()
    for value in clientSubscribers.values {
      value.finish()
    }
    clientSubscribers.removeAll()
    for value in activitySubscribers.values {
      value.finish()
    }
    activitySubscribers.removeAll()
    for value in syncSubscribers.values {
      value.finish()
    }
    syncSubscribers.removeAll()
    onDisconnect?()
    onDisconnect = nil
  }

  public func startProxy(with configuration: ProxyConfiguration) async throws -> ProxyEndpoint {
    switch await ask(.startProxy(configuration)) {
    case let .proxyStarted(endpoint, listener):
      proxyListener = listener
      return endpoint

    case let .failed(failure):
      throw failure.isCancellation ? CancellationError() : failure

    default:
      throw CoreUnavailable()
    }
  }

  public func stopProxy() async throws {
    switch await ask(.stopProxy) {
    case let .listener(listener):
      proxyListener = listener
    case let .failed(failure):
      throw failure
    default:
      proxyListener = ProxyListener(generation: proxyListener.generation &+ 1)
    }
  }

  @discardableResult
  public func refreshAdvertisedEndpoint() -> ProxyEndpoint? {
    guard let bound = proxyListener.bound else { return nil }
    let endpoint = advertisedEndpoint(for: bound)
    proxyListener.advertised = endpoint
    refreshesInFlight += 1
    Task {
      let reply = await ask(.refreshAdvertisedEndpoint)
      refreshesInFlight -= 1
      if case let .listener(listener) = reply {
        proxyListener = listener
      }
    }
    return endpoint
  }

  public func advertisedEndpoint(for endpoint: ProxyEndpoint) -> ProxyEndpoint {
    ProxyCoordinator.advertisedEndpoint(for: endpoint) { ProxyCoordinator.resolveLocalIPAddress(for: $0) }
  }

  public func setInspectedHosts(_ hosts: [String]) {
    send(.setInspectedHosts(hosts))
  }

  public func clearTraffic(_ ids: Set<UUID>?, removal: UUID) async -> TrafficRemovalResult? {
    guard case let .removed(result) = await ask(.clearTraffic(ids.map(Array.init), removal: removal)) else {
      return nil
    }
    return result
  }

  public func deleteTransactions(_ ids: Set<UUID>, removal: UUID) async -> TrafficRemovalResult? {
    guard case let .removed(result) = await ask(.deleteTransactions(Array(ids), removal: removal)) else {
      return nil
    }
    return result
  }

  public func restoreTraffic(_ removal: UUID) async -> Bool {
    guard case .flag(true) = await ask(.restoreTraffic(removal)) else { return false }
    return true
  }

  public func setCapturePaused(_ paused: Bool) {
    send(.setCapturePaused(paused))
  }

  public func setHighlightColor(_ color: HighlightColor?, forTransaction id: UUID) {
    send(.setHighlightColor(color, transaction: id))
  }

  public func setBreakpointsArmed(_ armed: Bool) {
    send(.setBreakpointsArmed(armed))
  }

  public func resumeInterception(_ id: UUID, with modified: BreakpointInterception) {
    send(.resumeInterception(id, with: modified))
  }

  public func resumeInterceptionUnchanged(_ id: UUID) {
    send(.resumeInterceptionUnchanged(id))
  }

  public func dropInterception(_ id: UUID) {
    send(.dropInterception(id))
  }

  public func breakpointQueue() -> AsyncStream<BreakpointQueueSnapshot> {
    let (stream, continuation) = AsyncStream.makeStream(of: BreakpointQueueSnapshot.self)
    guard !isClosed else {
      continuation.finish()
      return stream
    }
    queueSubscribers[send(.subscribeBreakpointQueue)] = continuation
    return stream
  }

  public func setTeamWorkspaceRules(_ rules: TeamWorkspaceRules) {
    send(.teamWorkspaceRules(rules))
  }

  public func setTeamUser(_ user: UUID?) {
    send(.setTeamUser(user))
  }

  public func rulesChanged(inSpace spaceID: UUID) {
    send(.rulesChanged(space: spaceID))
  }

  public func proxyDevices() -> AsyncStream<ProxyDevices> {
    let (stream, continuation) = AsyncStream.makeStream(of: ProxyDevices.self)
    guard !isClosed else {
      continuation.finish()
      return stream
    }
    deviceSubscribers[send(.subscribeProxyDevices)] = continuation
    return stream
  }

  public func answerProxyDevice(_ address: String, allows: Bool) {
    send(.answerProxyDevice(address: address, allows: allows))
  }

  public func forgetProxyDevices() {
    send(.forgetProxyDevices)
  }

  public func mapLocalMatchCounts() -> AsyncStream<[UUID: MapLocalMatchCount]> {
    let (stream, continuation) = AsyncStream.makeStream(of: [UUID: MapLocalMatchCount].self)
    guard !isClosed else {
      continuation.finish()
      return stream
    }
    matchCountSubscribers[send(.subscribeMapLocalMatchCounts)] = continuation
    return stream
  }

  public func currentMapLocalMatchCounts() async -> [UUID: MapLocalMatchCount] {
    guard case let .mapLocalMatchCounts(counts) = await ask(.currentMapLocalMatchCounts) else { return [:] }
    return counts
  }

  public func resetMapLocalMatchCounts(_ ruleIDs: Set<UUID>) {
    send(.resetMapLocalMatchCounts(Array(ruleIDs)))
  }

  public func trafficBatches() -> AsyncStream<TrafficMirrorBatch> {
    let (stream, continuation) = AsyncStream.makeStream(of: TrafficMirrorBatch.self)
    guard !isClosed else {
      continuation.finish()
      return stream
    }
    trafficSubscribers[send(.subscribeTraffic)] = continuation
    return stream
  }

  public func currentBreakpointQueue() async -> BreakpointQueueSnapshot {
    guard case let .breakpointQueue(queue) = await ask(.currentBreakpointQueue) else {
      return BreakpointQueueSnapshot(isArmed: false, interceptions: [])
    }
    return queue
  }

  public func bodies(for transactionID: UUID) async -> TrafficBodies? {
    guard case let .bodies(bodies) = await ask(.bodies(transaction: transactionID)) else { return nil }
    return bodies
  }

  public func searchMatches(_ conditions: [TrafficSearchCondition], in ids: [UUID]) async -> [TrafficSearchMatch]? {
    guard case let .searchMatches(matches) = await ask(.searchMatches(conditions, ids: ids)) else { return nil }
    return matches
  }

  public func mcpClients() -> AsyncStream<[ConnectedClient]> {
    let (stream, continuation) = AsyncStream.makeStream(of: [ConnectedClient].self)
    guard !isClosed else {
      continuation.finish()
      return stream
    }
    clientSubscribers[send(.subscribeMCPClients)] = continuation
    return stream
  }

  public func mcpActivity() -> AsyncStream<[MCPActivityLog.Entry]> {
    let (stream, continuation) = AsyncStream.makeStream(of: [MCPActivityLog.Entry].self)
    guard !isClosed else {
      continuation.finish()
      return stream
    }
    activitySubscribers[send(.subscribeMCPActivity)] = continuation
    return stream
  }

  public func syncClient() async -> SyncClient? {
    guard case .flag(true) = await ask(.syncAvailable) else { return nil }
    return SyncClient(
      states: { [weak self] in await self?.syncStates() ?? AsyncStream { $0.finish() } },
      setEnabled: { [weak self] enabled in await self?.flag(.setEnabled(enabled)) ?? false },
      syncNow: { [weak self] in await self?.flag(.syncNow) ?? false },
      fetchRemoteChanges: { [weak self] in await self?.flag(.fetchRemoteChanges) ?? false },
      refreshAccountStatus: { [weak self] in _ = await self?.ask(.sync(.refreshAccountStatus)) },
      refreshSharing: { [weak self] in await self?.flag(.refreshSharing) ?? false },
      dismissAccountChange: { [weak self] in _ = self?.send(.sync(.dismissAccountChange)) },
      dismissError: { [weak self] in _ = self?.send(.sync(.dismissError)) },
    )
  }

  public func setSyncFollowed(_ followed: Bool) async {
    _ = await ask(.syncFollowed(followed))
  }

  private func syncStates() -> AsyncStream<SpacesSync> {
    let (stream, continuation) = AsyncStream.makeStream(of: SpacesSync.self)
    guard !isClosed else {
      continuation.finish()
      return stream
    }
    let id = send(.subscribeSync)
    syncSubscribers[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.endSyncStates(id)
      }
    }
    return stream
  }

  private func endSyncStates(_ id: Int) {
    guard syncSubscribers.removeValue(forKey: id) != nil else { return }
    send(.unsubscribe(id))
  }

  private func flag(_ command: CoreSyncCommand) async -> Bool {
    if case let .flag(value) = await ask(.sync(command)) {
      return value
    }
    return false
  }

  public func sharingClient() async -> SpaceSharingClient? {
    guard case .flag(true) = await ask(.sharingAvailable) else { return nil }
    let call: (CoreSharingCommand) async throws -> CoreReply = { [weak self] command in
      guard let self else { throw CoreUnavailable() }
      return try await sharing(command)
    }
    return SpaceSharingClient(
      spaceIDs: {
        guard case let .sharingSpaceIDs(ids) = try await call(.spaceIDs) else { throw CoreUnavailable() }
        return ids
      },
      context: { space in
        guard case let .sharingContext(context) = try await call(.context(space: space)) else {
          throw CoreUnavailable()
        }
        return context.map { SpaceSharingContext(record: $0.record, projection: $0.projection) }
      },
      prepareForSharing: { _ = try await call(.prepare) },
      createShare: { record in
        guard case let .share(data?) = try await call(.createShare(record)) else { throw CoreUnavailable() }
        return try CloudShareArchive.share(data)
      },
      existingShare: { space in
        guard case let .share(data) = try await call(.existingShare(space: space)) else { throw CoreUnavailable() }
        return try data.map(CloudShareArchive.share)
      },
      acceptShare: { invitation in _ = try await call(.acceptShare(CloudShareArchive.data(invitation))) },
      stopSharing: { record in _ = try await call(.stopSharing(record)) },
      refreshAfterSharing: { _ = try await call(.refreshAfterSharing) },
    )
  }

  private func sharing(_ command: CoreSharingCommand) async throws -> CoreReply {
    switch await ask(.sharing(command)) {
    case let .failed(failure): throw failure
    case let reply?: return reply
    case nil: throw CoreUnavailable()
    }
  }

  public func serveToolCalls(_ handler: @escaping @MainActor (CoreToolCall) async -> ToolResult) {
    toolHandler = handler
    guard toolCallSubscription == nil, !isClosed else { return }
    toolCallSubscription = send(.serveToolCalls)
  }

  public func watchProbe(_ matcher: CaptureProbeMatcher) -> AsyncStream<TrafficRow> {
    let (stream, continuation) = AsyncStream.makeStream(of: TrafficRow.self)
    guard !isClosed else {
      continuation.finish()
      return stream
    }
    let id = send(.watchProbe(matcher))
    probeSubscribers[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.endProbeWatch(id)
      }
    }
    return stream
  }

  private func endProbeWatch(_ id: Int) {
    guard probeSubscribers.removeValue(forKey: id) != nil else { return }
    send(.unsubscribe(id))
  }

  public func recordingEvents() -> RecordingSubscription {
    guard !isClosed else { return .none }
    let (stream, continuation) = AsyncStream.makeStream(of: RecordingEvent.self)
    let id = send(.subscribeRecording)
    recordingSubscribers[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.endRecording(id)
      }
    }
    return RecordingSubscription(events: stream) { [weak self] in
      await self?.finishRecording(id)
    }
  }

  private func finishRecording(_ id: Int) async {
    guard recordingSubscribers[id] != nil else { return }
    _ = await ask(.unsubscribe(id))
    recordingSubscribers.removeValue(forKey: id)?.finish()
  }

  private func endRecording(_ id: Int) {
    guard recordingSubscribers.removeValue(forKey: id) != nil else { return }
    send(.unsubscribe(id))
  }

  public func recordingStateChanged(_ isRecording: Bool) {
    send(.recordingStateChanged(isRecording))
  }

  public func fullCapture() async -> [TrafficBodies] {
    var capture = [TrafficBodies]()
    var after: CapturePosition?
    while case let .capturePage(page, next) = await ask(.capturePage(after: after)) {
      capture += page
      guard let next else { return capture }
      after = next
    }
    return capture
  }

  public func sendRequest(_ request: RepeatableRequest, appliesRules: Bool, transactionID: UUID) async -> String? {
    guard !Task.isCancelled else { return Self.cancelled }
    let request = CoreRequest.sendRequest(request, appliesRules: appliesRules, transactionID: transactionID)
    let reply = await askUntilCancelled(request, cancel: .cancelSend(transactionID))
    guard !Task.isCancelled else { return Self.cancelled }
    guard case let .sendResult(failure) = reply else {
      return "Lens's core stopped before sending the request. Try again."
    }
    return failure
  }

  public func cancelSend(_ transactionID: UUID) {
    send(.cancelSend(transactionID))
  }

  public func flush() {
    channel.flush()
  }

  private static let cancelled = "The request was cancelled."

  private func askUntilCancelled(_ request: CoreRequest, cancel: CoreRequest) async -> CoreReply? {
    guard !isClosed else { return nil }
    let id = send(request)
    let (_, cancelling) = framed(cancel)
    return await withTaskCancellationHandler {
      await withCheckedContinuation { pending[id] = $0 }
    } onCancel: { [channel] in
      if let cancelling {
        channel.send(cancelling)
      }
      Task { @MainActor in
        self.pending.removeValue(forKey: id)?.resume(returning: nil)
      }
    }
  }
}
