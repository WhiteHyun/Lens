import Foundation
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensSync
import ProxyEngine
import SyncClient
import Synchronization

public nonisolated enum CoreProtocol {
  public static let revision = 31
}

public enum CoreRequest: Codable, Sendable {
  case hello(revision: Int)
  case startProxy(ProxyConfiguration)
  case stopProxy
  case refreshAdvertisedEndpoint
  case setInspectedHosts([String])
  case subscribeProxyDevices
  case answerProxyDevice(address: String, allows: Bool)
  case forgetProxyDevices
  case clearTraffic([UUID]?, removal: UUID)
  case deleteTransactions([UUID], removal: UUID)
  case restoreTraffic(UUID)
  case setCapturePaused(Bool)
  case setHighlightColor(HighlightColor?, transaction: UUID)
  case setBreakpointsArmed(Bool)
  case resumeInterception(UUID, with: BreakpointInterception)
  case resumeInterceptionUnchanged(UUID)
  case dropInterception(UUID)
  case rulesChanged(space: UUID)
  case setTeamUser(UUID?)
  case teamWorkspaceRules(TeamWorkspaceRules)
  case subscribeMapLocalMatchCounts
  case currentMapLocalMatchCounts
  case resetMapLocalMatchCounts([UUID])
  case bodies(transaction: UUID)
  case searchMatches([TrafficSearchCondition], ids: [UUID])
  case currentBreakpointQueue
  case sendRequest(RepeatableRequest, appliesRules: Bool, transactionID: UUID)
  case cancelSend(UUID)
  case subscribeTraffic
  case subscribeBreakpointQueue
  case subscribeProxyListener
  case watchProbe(CaptureProbeMatcher)
  case subscribeRecording
  case unsubscribe(Int)
  case capturePage(after: CapturePosition?)
  case recordingStateChanged(Bool)
  case subscribeMCPClients
  case subscribeMCPActivity
  case serveToolCalls
  case toolResult(call: Int, CoreToolAnswer)
  case syncAvailable
  case subscribeSync
  case sync(CoreSyncCommand)
  case syncFollowed(Bool)
  case sharingAvailable
  case sharing(CoreSharingCommand)
}

public enum CoreSharingCommand: Codable, Sendable {
  case spaceIDs
  case context(space: UUID)
  case prepare
  case createShare(SpaceRecord)
  case existingShare(space: UUID)
  case acceptShare(Data)
  case stopSharing(SpaceRecord)
  case refreshAfterSharing
}

public struct CoreSharingContext: Codable, Sendable {
  public var record: SpaceRecord
  public var projection: SpaceAccessProjection
}

public enum CoreSyncCommand: Codable, Sendable {
  case setEnabled(Bool)
  case syncNow
  case fetchRemoteChanges
  case refreshAccountStatus
  case refreshSharing
  case dismissAccountChange
  case dismissError
}

public enum CoreReply: Codable, Sendable {
  case done
  case hello(revision: Int)
  case proxyStarted(ProxyEndpoint, ProxyListener)
  case listener(ProxyListener)
  case failed(CoreFailure)
  case bodies(TrafficBodies?)
  case searchMatches([TrafficSearchMatch]?)
  case breakpointQueue(BreakpointQueueSnapshot)
  case mapLocalMatchCounts([UUID: MapLocalMatchCount])
  case removed(TrafficRemovalResult?)
  case capturePage([TrafficBodies], next: CapturePosition?)
  case sendResult(String?)
  case flag(Bool)
  case sharingSpaceIDs([UUID])
  case sharingContext(CoreSharingContext?)
  case share(Data?)
}

public struct CapturePosition: Codable, Sendable {
  public var id: UUID
  public var sequenceNumber: Int
}

public enum CoreEvent: Codable, Sendable {
  case traffic(TrafficMirrorBatch)
  case breakpointQueue(BreakpointQueueSnapshot)
  case mapLocalMatchCounts([UUID: MapLocalMatchCount])
  case proxyListener(ProxyListener)
  case proxyDevices(ProxyDevices)
  case recording(RecordingEvent)
  case probe(TrafficRow)
  case toolCall(CoreToolCall)
  case mcpClients([ConnectedClient])
  case mcpActivity([MCPActivityLog.Entry])
  case sync(SpacesSync)
}

public struct CoreToolCall: Codable, Sendable {
  public var call: Int
  public var tool: String
  public var arguments: JSONValue
  public var client: ClientIdentity?
}

public struct CoreToolAnswer: Codable, Sendable {
  public var texts: [String]
  public var isError: Bool

  public init(_ result: ToolResult) {
    texts = result.texts
    isError = result.isError
  }

  public var result: ToolResult {
    ToolResult(texts: texts, isError: isError)
  }
}

public struct CoreFailure: Codable, Sendable, LocalizedError, CustomStringConvertible {
  public var message: String
  public var description: String
  public var isCancellation: Bool
  public var isExplained: Bool
  private var syncError: PersonalSyncConfigurationError?

  public init(_ error: any Error) {
    syncError = error is CloudShareArchive.Unreadable ? .unreadableShare : error as? PersonalSyncConfigurationError
    let localized = error as? any LocalizedError
    message = [error.localizedDescription, localized?.recoverySuggestion]
      .compactMap(\.self)
      .filter { !$0.isEmpty }
      .joined(separator: "\n\n")
    description = String(describing: error)
    isCancellation = error is CancellationError
    isExplained = localized?.errorDescription != nil
  }

  public var errorDescription: String? {
    syncError?.localizedDescription ?? message
  }
}

struct CoreEnvelope: Codable {
  static let requestType = "core.request"
  static let replyType = "core.reply"
  static let eventType = "core.event"

  var type: String
  var id: Int?
  var request: CoreRequest?
  var reply: CoreReply?
  var event: CoreEvent?
}

nonisolated enum PayloadFrameCoder {
  struct Malformed: Error {
  }

  static func frame(_ value: some Encodable) throws -> WireFrame {
    let payload = Mutex(Data())
    let encoder = JSONEncoder()
    encoder.dataEncodingStrategy = .custom { data, encoder in
      let offset = payload.withLock { buffer in
        defer { buffer.append(data) }
        return buffer.count
      }
      var container = encoder.singleValueContainer()
      try container.encode([offset, data.count])
    }
    let header = try encoder.encode(value)
    return WireFrame(header: header, payload: payload.withLock { $0 })
  }

  static func decode<Value: Decodable>(_: Value.Type, from frame: WireFrame) throws -> Value {
    let decoder = JSONDecoder()
    let payload = frame.payload
    decoder.dataDecodingStrategy = .custom { decoder in
      let range = try decoder.singleValueContainer().decode([Int].self)
      guard
        range.count == 2, range[0] >= 0, range[1] >= 0,
        range[0] + range[1] <= payload.count
      else { throw Malformed() }
      let start = payload.startIndex + range[0]
      return payload.subdata(in: start ..< start + range[1])
    }
    return try decoder.decode(Value.self, from: frame.header)
  }
}

enum CoreFrameCoder {
  static func frame(_ envelope: CoreEnvelope) throws -> WireFrame {
    try PayloadFrameCoder.frame(envelope)
  }

  static func envelope(from frame: WireFrame) throws -> CoreEnvelope? {
    let envelope = try PayloadFrameCoder.decode(CoreEnvelope.self, from: frame)
    return envelope.type.hasPrefix("core.") ? envelope : nil
  }
}

@MainActor
public final class CoreAppSession {
  private let core: ProxyCoordinator
  private let send: @Sendable (WireFrame) -> Void
  private let clients: (@Sendable () async -> AsyncStream<[ConnectedClient]>)?
  private let activity: MCPActivityLog?
  private let sync: SyncClient?
  private let sharing: SpaceSharingClient?
  private let syncFollowed: (@MainActor (Bool) async -> Void)?
  private var followsSync = false
  private var subscriptions: [Int: Task<Void, Never>] = [:]
  private var recordings: [Int: RecordingSubscription] = [:]
  private var sends: [UUID: Task<Void, Never>] = [:]
  private var toolCallSubscription: Int?
  private var nextToolCall = 1
  private var toolCalls: [Int: CheckedContinuation<ToolResult?, Never>] = [:]
  private var isEnded = false
  private var ownsProxy = false

  public init(
    core: ProxyCoordinator,
    send: @escaping @Sendable (WireFrame) -> Void,
    clients: (@Sendable () async -> AsyncStream<[ConnectedClient]>)? = nil,
    activity: MCPActivityLog? = nil,
    sync: SyncClient? = nil,
    sharing: SpaceSharingClient? = nil,
    syncFollowed: (@MainActor (Bool) async -> Void)? = nil,
  ) {
    self.sharing = sharing
    self.syncFollowed = syncFollowed
    self.core = core
    self.send = send
    self.clients = clients
    self.activity = activity
    self.sync = sync
  }

  static let capturePageBytes = 32 * 1024 * 1024

  public static func handler(core: ProxyCoordinator) -> MCPSocketServer.AppSessionHandler {
    { incoming, send in
      Task { @MainActor in
        await CoreAppSession(core: core, send: send).run(incoming)
      }
    }
  }

  public func run(_ incoming: AsyncStream<WireFrame>) async {
    for await frame in incoming {
      guard
        let envelope = try? CoreFrameCoder.envelope(from: frame),
        envelope.type == CoreEnvelope.requestType,
        let id = envelope.id,
        let request = envelope.request
      else { continue }
      handle(request, id: id)
    }
    core.trafficStore.forgetRemoved()
    for subscription in subscriptions.values {
      subscription.cancel()
    }
    for recording in recordings.values {
      await recording.finish()
    }
    if ownsProxy, core.proxyListener.isRunning {
      try? await core.stopProxy()
    }
    if followsSync {
      await syncFollowed?(false)
    }
    isEnded = true
    let waiting = toolCalls
    toolCalls.removeAll()
    for call in waiting.values {
      call.resume(returning: .error(
        "The Lens app closed before it answered. Check whether the change took effect, then try again."
      ))
    }
  }

  private func handle(_ request: CoreRequest, id: Int) {
    let client: any CoreClient = core
    let reply: CoreReply
    switch request {
    case .hello:
      reply = .hello(revision: CoreProtocol.revision)

    case let .startProxy(configuration):
      Task {
        do {
          let wasRunning = core.proxyListener.isRunning
          let endpoint = try await core.startProxy(with: configuration)
          if !wasRunning {
            self.ownsProxy = true
          }
          self.reply(.proxyStarted(endpoint, core.proxyListener), to: id)
        } catch {
          self.reply(.failed(CoreFailure(error)), to: id)
        }
      }
      return

    case .stopProxy:
      Task {
        do {
          try await core.stopProxy()
          self.ownsProxy = false
          self.reply(.listener(core.proxyListener), to: id)
        } catch {
          self.reply(.failed(CoreFailure(error)), to: id)
        }
      }
      return

    case .refreshAdvertisedEndpoint:
      client.refreshAdvertisedEndpoint()
      reply = .listener(core.proxyListener)

    case let .setInspectedHosts(hosts):
      client.setInspectedHosts(hosts)
      reply = .done

    case .subscribeProxyDevices:
      let send = send
      subscriptions[id] = Task {
        for await devices in client.proxyDevices() {
          Self.emit(.proxyDevices(devices), subscription: id, send)
        }
      }
      reply = .done

    case let .answerProxyDevice(address, allows):
      client.answerProxyDevice(address, allows: allows)
      reply = .done

    case .forgetProxyDevices:
      client.forgetProxyDevices()
      reply = .done

    case let .clearTraffic(ids, removal):
      reply = .removed(core.clearTraffic(ids.map(Set.init), removal: removal))

    case let .deleteTransactions(ids, removal):
      reply = .removed(core.deleteTransactions(Set(ids), removal: removal))

    case let .restoreTraffic(removal):
      reply = .flag(core.restoreTraffic(removal))

    case let .setCapturePaused(paused):
      client.setCapturePaused(paused)
      reply = .done

    case let .setHighlightColor(color, transaction):
      client.setHighlightColor(color, forTransaction: transaction)
      reply = .done

    case let .setBreakpointsArmed(armed):
      client.setBreakpointsArmed(armed)
      reply = .done

    case let .resumeInterception(interceptionID, modified):
      client.resumeInterception(interceptionID, with: modified)
      reply = .done

    case let .resumeInterceptionUnchanged(interceptionID):
      client.resumeInterceptionUnchanged(interceptionID)
      reply = .done

    case let .dropInterception(interceptionID):
      client.dropInterception(interceptionID)
      reply = .done

    case let .teamWorkspaceRules(rules):
      client.setTeamWorkspaceRules(rules)
      reply = .done

    case let .setTeamUser(user):
      client.setTeamUser(user)
      reply = .done

    case let .rulesChanged(space):
      client.rulesChanged(inSpace: space)
      reply = .done

    case let .recordingStateChanged(isRecording):
      client.recordingStateChanged(isRecording)
      reply = .done

    case .serveToolCalls:
      toolCallSubscription = id
      reply = .done

    case .subscribeMCPActivity:
      let send = send
      if let entries = activity?.updates() {
        subscriptions[id] = Task {
          for await list in entries {
            Self.emit(.mcpActivity(list), subscription: id, send)
          }
        }
      }
      reply = .done

    case .subscribeMCPClients:
      let send = send
      subscriptions[id] = Task { [clients] in
        guard let clients else { return }
        for await list in await clients() {
          Self.emit(.mcpClients(list), subscription: id, send)
        }
      }
      reply = .done

    case let .toolResult(call, answer):
      toolCalls.removeValue(forKey: call)?.resume(returning: answer.result)
      return

    case .sharingAvailable:
      reply = .flag(sharing != nil)

    case let .sharing(command):
      guard let sharing else {
        reply = .failed(CoreFailure(CoreUnavailable()))
        break
      }
      Task {
        do {
          try await self.reply(Self.run(command, on: sharing), to: id)
        } catch {
          self.reply(.failed(CoreFailure(error)), to: id)
        }
      }
      return

    case .syncAvailable:
      reply = .flag(sync != nil)

    case let .syncFollowed(followed):
      followsSync = followed
      Task {
        await self.syncFollowed?(followed)
        self.reply(.done, to: id)
      }
      return

    case .subscribeSync:
      let send = send
      if let sync {
        subscriptions[id] = Task {
          for await state in await sync.states() {
            Self.emit(.sync(state), subscription: id, send)
          }
        }
      }
      reply = .done

    case let .sync(command):
      guard let sync else {
        reply = .done
        break
      }
      Task {
        switch command {
        case let .setEnabled(enabled):
          await self.reply(.flag(sync.setEnabled(enabled)), to: id)

        case .syncNow:
          await self.reply(.flag(sync.syncNow()), to: id)

        case .fetchRemoteChanges:
          await self.reply(.flag(sync.fetchRemoteChanges()), to: id)

        case .refreshAccountStatus:
          await sync.refreshAccountStatus()
          self.reply(.done, to: id)

        case .refreshSharing:
          await self.reply(.flag(sync.refreshSharing()), to: id)

        case .dismissAccountChange:
          sync.dismissAccountChange()
          self.reply(.done, to: id)

        case .dismissError:
          sync.dismissError()
          self.reply(.done, to: id)
        }
      }
      return

    case .currentBreakpointQueue:
      reply = .breakpointQueue(core.breakpointEngine.queueSnapshot)

    case let .bodies(transaction):
      Task { await self.reply(.bodies(client.bodies(for: transaction)), to: id) }
      return

    case let .searchMatches(conditions, ids):
      Task { await self.reply(.searchMatches(client.searchMatches(conditions, in: ids)), to: id) }
      return

    case let .capturePage(position):
      let page = core.capturePage(after: position, byteBudget: Self.capturePageBytes)
      reply = .capturePage(page.bodies, next: page.next)

    case let .sendRequest(request, appliesRules, transactionID):
      sends[transactionID] = Task {
        let failure = await client.sendRequest(request, appliesRules: appliesRules, transactionID: transactionID)
        self.sends[transactionID] = nil
        self.reply(.sendResult(failure), to: id)
      }
      return

    case let .cancelSend(transactionID):
      if let send = sends[transactionID] {
        send.cancel()
      } else {
        client.cancelSend(transactionID)
      }
      reply = .done

    case .subscribeTraffic:
      let send = send
      subscriptions[id] = Task {
        for await batch in client.trafficBatches() {
          Self.emit(.traffic(batch), subscription: id, send)
        }
      }
      reply = .done

    case .subscribeBreakpointQueue:
      let send = send
      subscriptions[id] = Task {
        for await snapshot in client.breakpointQueue() {
          Self.emit(.breakpointQueue(snapshot), subscription: id, send)
        }
      }
      reply = .done

    case .subscribeMapLocalMatchCounts:
      let send = send
      subscriptions[id] = Task {
        for await counts in client.mapLocalMatchCounts() {
          Self.emit(.mapLocalMatchCounts(counts), subscription: id, send)
        }
      }
      reply = .done

    case .currentMapLocalMatchCounts:
      reply = .mapLocalMatchCounts(core.mapLocalEngine.matchCounts)

    case let .resetMapLocalMatchCounts(ruleIDs):
      client.resetMapLocalMatchCounts(Set(ruleIDs))
      reply = .done

    case .subscribeProxyListener:
      let send = send
      subscriptions[id] = Task { [core] in
        for await listener in core.proxyListenerUpdates() {
          Self.emit(.proxyListener(listener), subscription: id, send)
        }
      }
      reply = .done

    case let .watchProbe(matcher):
      let send = send
      let rows = client.watchProbe(matcher)
      subscriptions[id] = Task {
        for await row in rows {
          Self.emit(.probe(row), subscription: id, send)
        }
      }
      reply = .done

    case .subscribeRecording:
      let send = send
      let recording = client.recordingEvents()
      recordings[id] = recording
      subscriptions[id] = Task {
        for await event in recording.events {
          Self.emit(.recording(event), subscription: id, send)
        }
      }
      reply = .done

    case let .unsubscribe(subscription):
      guard let recording = recordings.removeValue(forKey: subscription) else {
        subscriptions.removeValue(forKey: subscription)?.cancel()
        reply = .done
        break
      }
      let sending = subscriptions.removeValue(forKey: subscription)
      Task {
        await recording.finish()
        await sending?.value
        self.reply(.done, to: id)
      }
      return
    }
    self.reply(reply, to: id)
  }

  public var servesToolCalls: Bool {
    toolCallSubscription != nil && !isEnded
  }

  public func callTool(_ tool: String, arguments: JSONValue, client: ClientIdentity?) async -> ToolResult? {
    guard let subscription = toolCallSubscription, !isEnded else { return nil }
    let call = nextToolCall
    nextToolCall += 1
    let event = CoreToolCall(call: call, tool: tool, arguments: arguments, client: client)
    return await withCheckedContinuation { continuation in
      toolCalls[call] = continuation
      Self.emit(.toolCall(event), subscription: subscription, send)
    }
  }

  private func reply(_ reply: CoreReply, to id: Int) {
    if let frame = try? CoreFrameCoder.frame(CoreEnvelope(type: CoreEnvelope.replyType, id: id, reply: reply)) {
      send(frame)
    }
  }

  private static func run(_ command: CoreSharingCommand, on sharing: SpaceSharingClient) async throws -> CoreReply {
    switch command {
    case .spaceIDs:
      return try await .sharingSpaceIDs(sharing.spaceIDs())

    case let .context(space):
      let context = try await sharing.context(space)
      return .sharingContext(context.map { CoreSharingContext(record: $0.record, projection: $0.projection) })

    case .prepare:
      try await sharing.prepareForSharing()

    case let .createShare(record):
      return try await .share(CloudShareArchive.data(sharing.createShare(record)))

    case let .existingShare(space):
      return try await .share(sharing.existingShare(space).map(CloudShareArchive.data))

    case let .acceptShare(invitation):
      try await sharing.acceptShare(CloudShareArchive.metadata(invitation))

    case let .stopSharing(record):
      try await sharing.stopSharing(record)

    case .refreshAfterSharing:
      try await sharing.refreshAfterSharing()
    }
    return .done
  }

  private static func emit(_ event: CoreEvent, subscription: Int, _ send: @Sendable (WireFrame) -> Void) {
    if let frame = try? CoreFrameCoder.frame(CoreEnvelope(type: CoreEnvelope.eventType, id: subscription, event: event)) {
      send(frame)
    }
  }
}
