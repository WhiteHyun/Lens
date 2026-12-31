import Foundation
import ProxyEngine

public protocol TrafficSnapshotProvider: Sendable {
  func snapshot() async -> TrafficSnapshot
  func version() async -> Int
  func redaction() async -> RedactionPolicy
}

extension TrafficSnapshotProvider {
  public func redaction() async -> RedactionPolicy {
    await snapshot().redaction
  }
}

public struct TrafficSnapshot: Sendable {
  public var status: LensStatus
  public var redaction: RedactionPolicy
  public var transactions: [TransactionSnapshot]

  public init(status: LensStatus, redaction: RedactionPolicy, transactions: [TransactionSnapshot]) {
    self.status = status
    self.redaction = redaction
    self.transactions = transactions
  }
}

public struct LensStatus: Sendable, Equatable {
  public var appVersion: String
  public var isProxyRunning: Bool
  public var proxyEndpoint: String?
  public var isSystemProxyOn = false
  public var isCapturePaused: Bool
  public var isRecording: Bool
  public var captureLimitBytes: Int
  public var pausedBreakpoints: Int
  public var peopleBreakpointsPassThrough = false
  public var inspectedHosts: [String] = []

  public init(
    appVersion: String,
    isProxyRunning: Bool,
    proxyEndpoint: String?,
    isCapturePaused: Bool,
    isRecording: Bool,
    captureLimitBytes: Int,
    pausedBreakpoints: Int = 0,
  ) {
    self.appVersion = appVersion
    self.isProxyRunning = isProxyRunning
    self.proxyEndpoint = proxyEndpoint
    self.isCapturePaused = isCapturePaused
    self.isRecording = isRecording
    self.captureLimitBytes = captureLimitBytes
    self.pausedBreakpoints = pausedBreakpoints
  }
}

public struct RedactionPolicy: Sendable, Equatable {
  public var isEnabled: Bool
  public var extraHeaderNames: [String]

  public init(isEnabled: Bool, extraHeaderNames: [String]) {
    self.isEnabled = isEnabled
    self.extraHeaderNames = extraHeaderNames
  }
}

public struct TransactionSnapshot: Sendable, FilterableTransaction {
  public var id: UUID
  public var sequenceNumber: Int
  public var startTime: Date
  public var method: String
  public var url: URL
  public var host: String
  public var requestHeaders: [(String, String)]
  public var requestBody: Data?
  public var requestSize: Int
  public var statusCode: Int?
  public var statusMessage: String?
  public var responseHeaders: [(String, String)]?
  public var responseBody: Data?
  public var responseSize: Int?
  public var requestSentTime: Date?
  public var firstByteTime: Date?
  public var completionTime: Date?
  public var isHTTPS: Bool
  public var connectionState: ConnectionState
  public var contentType: ContentType
  public var clientAddress: String?
  public var clientApp: TrafficClientApp?
  public var isSentByLens: Bool
  public var duplicateOf: UUID?
  public var isWebSocket: Bool
  public var webSocketMessages: [WebSocketMessage]
  public var appliedRules: [AppliedRule]
  public var modifiedResponse: ModifiedResponse?

  public var isDuplicate: Bool {
    duplicateOf != nil
  }

  public var nPlusOneGroup: UUID?
  public var isNPlusOne: Bool {
    nPlusOneGroup != nil
  }

  public var searchSubject: TrafficSearchSubject {
    TrafficSearchSubject(
      requestHeaders: requestHeaders,
      requestBody: requestBody,
      responseHeaders: responseHeaders,
      responseBody: responseBody,
      modifiedResponseHeaders: modifiedResponse?.headers,
      modifiedResponseBody: modifiedResponse?.body,
    )
  }

  public init(
    id: UUID,
    sequenceNumber: Int,
    startTime: Date,
    method: String,
    url: URL,
    host: String,
    requestHeaders: [(String, String)],
    requestBody: Data?,
    requestSize: Int,
    statusCode: Int? = nil,
    statusMessage: String? = nil,
    responseHeaders: [(String, String)]? = nil,
    responseBody: Data? = nil,
    responseSize: Int? = nil,
    requestSentTime: Date? = nil,
    firstByteTime: Date? = nil,
    completionTime: Date? = nil,
    isHTTPS: Bool,
    connectionState: ConnectionState,
    contentType: ContentType = .unknown,
    clientAddress: String? = nil,
    clientApp: TrafficClientApp? = nil,
    isSentByLens: Bool = false,
    duplicateOf: UUID? = nil,
    nPlusOneGroup: UUID? = nil,
    isWebSocket: Bool = false,
    webSocketMessages: [WebSocketMessage] = [],
    appliedRules: [AppliedRule] = [],
    modifiedResponse: ModifiedResponse? = nil,
  ) {
    self.id = id
    self.sequenceNumber = sequenceNumber
    self.startTime = startTime
    self.method = method
    self.url = url
    self.host = host
    self.requestHeaders = requestHeaders
    self.requestBody = requestBody
    self.requestSize = requestSize
    self.statusCode = statusCode
    self.statusMessage = statusMessage
    self.responseHeaders = responseHeaders
    self.responseBody = responseBody
    self.responseSize = responseSize
    self.requestSentTime = requestSentTime
    self.firstByteTime = firstByteTime
    self.completionTime = completionTime
    self.isHTTPS = isHTTPS
    self.connectionState = connectionState
    self.contentType = contentType
    self.clientAddress = clientAddress
    self.clientApp = clientApp
    self.isSentByLens = isSentByLens
    self.duplicateOf = duplicateOf
    self.nPlusOneGroup = nPlusOneGroup
    self.isWebSocket = isWebSocket
    self.webSocketMessages = webSocketMessages
    self.appliedRules = appliedRules
    self.modifiedResponse = modifiedResponse
  }

  public var duration: TimeInterval? {
    completionTime.map { $0.timeIntervalSince(startTime) }
  }

  public init(copying transaction: HttpTransaction) {
    self.init(
      id: transaction.id,
      sequenceNumber: transaction.sequenceNumber,
      startTime: transaction.startTime,
      method: transaction.method,
      url: transaction.url,
      host: transaction.host,
      requestHeaders: transaction.requestHeaders,
      requestBody: transaction.requestBody,
      requestSize: transaction.requestSize,
      statusCode: transaction.statusCode,
      statusMessage: transaction.statusMessage,
      responseHeaders: transaction.responseHeaders,
      responseBody: transaction.responseBody,
      responseSize: transaction.responseSize,
      requestSentTime: transaction.requestSentTime,
      firstByteTime: transaction.firstByteTime,
      completionTime: transaction.completionTime,
      isHTTPS: transaction.isHTTPS,
      connectionState: transaction.connectionState,
      contentType: transaction.contentType,
      clientAddress: transaction.clientAddress,
      clientApp: transaction.clientApp,
      isSentByLens: transaction.isSentByLens,
      duplicateOf: transaction.duplicateOf,
      nPlusOneGroup: transaction.nPlusOneGroup,
      isWebSocket: transaction.isWebSocket,
      webSocketMessages: transaction.webSocketMessages,
      appliedRules: transaction.appliedRules,
      modifiedResponse: transaction.modifiedResponse,
    )
  }
}
