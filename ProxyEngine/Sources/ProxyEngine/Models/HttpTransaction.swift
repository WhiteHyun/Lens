import Foundation

@Observable
// swiftlint:disable:next no_unchecked_sendable
public final class HttpTransaction: Identifiable, @unchecked Sendable {
  public let id: UUID
  public internal(set) var sequenceNumber: Int
  public let startTime: Date

  public var method: String
  public var url: URL
  public var host: String
  public var requestHeaders: [(String, String)]
  @ObservationIgnored public var requestBody: Data?
  public var requestSize: Int
  public internal(set) var hasRequestBody = false

  public var statusCode: Int?
  public var statusMessage: String?
  public var responseHeaders: [(String, String)]?
  @ObservationIgnored public var responseBody: Data?
  public var responseSize: Int?
  public var hasResponseBody: Bool = false

  public var requestSentTime: Date?
  public var firstByteTime: Date?
  public var completionTime: Date?

  public var isHTTPS: Bool
  public var connectionState: ConnectionState
  public var contentType: ContentType
  public var clientAddress: String?
  public var clientApp: TrafficClientApp?
  public var isSentByLens: Bool = false

  public internal(set) var isCancelled: Bool = false

  public internal(set) var failureReason: FailureReason = .unknown

  public var duplicateOf: UUID?

  public var isDuplicate: Bool {
    duplicateOf != nil
  }

  public var nPlusOneGroup: UUID?

  public var isNPlusOne: Bool {
    nPlusOneGroup != nil
  }

  public var isUninspectedTunnel: Bool {
    method == "CONNECT"
  }

  public var isWebSocket: Bool = false
  @ObservationIgnored public var webSocketMessages: [WebSocketMessage] = []
  public var webSocketMessageCount: Int = 0

  public var isBreakpointed: Bool = false
  public var breakpointPhase: BreakpointPhase?

  public var highlightColor: HighlightColor?

  public internal(set) var bodiesLoaded = true

  public var appliedRules: [AppliedRule] = []

  public var modifiedResponse: ModifiedResponse?

  public var duration: TimeInterval? {
    guard let completion = completionTime else { return nil }
    return completion.timeIntervalSince(startTime)
  }

  @discardableResult
  public func noteAppliedRule(_ rule: AppliedRule) -> Bool {
    let alreadyPresent = appliedRules.contains {
      $0.ruleID == rule.ruleID && $0.phase == rule.phase && $0.kind == rule.kind
    }
    guard !alreadyPresent else { return false }
    appliedRules.append(rule)
    return true
  }

  public init(
    id: UUID = UUID(),
    sequenceNumber: Int,
    startTime: Date = Date(),
    method: String,
    url: URL,
    host: String,
    requestHeaders: [(String, String)],
    requestBody: Data?,
    requestSize: Int,
    isHTTPS: Bool,
    connectionState: ConnectionState = .requestSent,
    clientAddress: String? = nil,
    clientApp: TrafficClientApp? = nil,
  ) {
    self.id = id
    self.sequenceNumber = sequenceNumber
    self.startTime = startTime
    self.method = method
    self.url = url
    self.host = host
    self.requestHeaders = requestHeaders
    self.requestBody = requestBody
    hasRequestBody = requestBody != nil
    self.requestSize = requestSize
    self.isHTTPS = isHTTPS
    self.connectionState = connectionState
    self.clientAddress = clientAddress
    self.clientApp = clientApp
    contentType = .unknown
  }
}

public enum ConnectionState: String, Sendable, Codable {
  case connecting
  case requestSent
  case responseHeaderReceived
  case completed
  case failed
  case breakpointed
  case webSocket
}

public enum ContentType: Sendable, Equatable, Codable {
  case json
  case xml
  case html
  case image(String)
  case formUrlEncoded
  case multipartFormData
  case plainText
  case binary
  case unknown

  private static let textualApplicationTypes: Set<String> = [
    "application/javascript",
    "application/x-javascript",
    "application/ecmascript",
    "application/typescript",
    "application/sql",
    "application/graphql",
  ]

  public init(from contentTypeHeader: String?) {
    guard let header = contentTypeHeader?.lowercased() else {
      self = .unknown
      return
    }

    let mimeType = header
      .split(separator: ";", maxSplits: 1)
      .first?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? header

    if mimeType == "application/json" || mimeType.hasSuffix("+json") {
      self = .json
    } else if mimeType == "text/xml" || mimeType == "application/xml" || mimeType.hasSuffix("+xml") {
      self = .xml
    } else if mimeType == "text/html" {
      self = .html
    } else if mimeType.hasPrefix("image/") {
      let subtype = mimeType.components(separatedBy: "image/").last ?? "unknown"
      self = .image(subtype)
    } else if mimeType == "application/x-www-form-urlencoded" {
      self = .formUrlEncoded
    } else if mimeType == "multipart/form-data" {
      self = .multipartFormData
    } else if mimeType == "application/octet-stream" {
      self = .binary
    } else if mimeType == "text/plain" || mimeType.hasPrefix("text/") || Self.textualApplicationTypes.contains(mimeType) {
      self = .plainText
    } else {
      self = .unknown
    }
  }

  public func matches(_ other: Self) -> Bool {
    switch (self, other) {
    case (.json, .json), (.xml, .xml), (.html, .html),
         (.formUrlEncoded, .formUrlEncoded), (.multipartFormData, .multipartFormData),
         (.plainText, .plainText), (.binary, .binary), (.unknown, .unknown):
      true
    case (.image, .image):
      true
    default:
      false
    }
  }

  public var displayName: String {
    switch self {
    case .json: "JSON"
    case .xml: "XML"
    case .html: "HTML"
    case .image: "Image"
    case .formUrlEncoded: "Form"
    case .multipartFormData: "Multipart"
    case .plainText: "Text"
    case .binary: "Binary"
    case .unknown: "Unknown"
    }
  }

  public static let filterOptions: [Self] = [
    .json,
    .xml,
    .html,
    .image(""),
    .formUrlEncoded,
    .multipartFormData,
    .plainText,
    .binary,
  ]
}

public enum BreakpointPhase: Sendable, Codable {
  case request
  case response
}

public struct WebSocketMessage: Identifiable, Sendable, Codable {
  public let id: UUID
  public let timestamp: Date
  public let direction: Direction
  public let opcode: Opcode
  public let payload: Data

  public init(
    id: UUID = UUID(),
    timestamp: Date = Date(),
    direction: Direction,
    opcode: Opcode,
    payload: Data,
  ) {
    self.id = id
    self.timestamp = timestamp
    self.direction = direction
    self.opcode = opcode
    self.payload = payload
  }

  public enum Direction: String, Sendable, Codable {
    case sent
    case received
  }

  public enum Opcode: String, Sendable, Codable {
    case text
    case binary
    case ping
    case pong
    case close
    case continuation
  }
}
