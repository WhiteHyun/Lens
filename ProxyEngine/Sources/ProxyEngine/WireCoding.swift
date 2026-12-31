import Foundation

extension KeyedEncodingContainer {
  mutating func encodeHeaders(_ headers: [(String, String)], forKey key: Key) throws {
    try encode(headers.map { [$0.0, $0.1] }, forKey: key)
  }

  mutating func encodeHeadersIfPresent(_ headers: [(String, String)]?, forKey key: Key) throws {
    try encodeIfPresent(headers?.map { [$0.0, $0.1] }, forKey: key)
  }
}

extension KeyedDecodingContainer {
  func decodeHeaders(forKey key: Key) throws -> [(String, String)] {
    try decode([[String]].self, forKey: key).map { pair in
      guard pair.count == 2 else {
        throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "A header is a [name, value] pair")
      }
      return (pair[0], pair[1])
    }
  }

  func decodeHeadersIfPresent(forKey key: Key) throws -> [(String, String)]? {
    try contains(key) && !decodeNil(forKey: key) ? decodeHeaders(forKey: key) : nil
  }
}

extension TrafficRow: Codable {
  private enum CodingKeys: String, CodingKey {
    case id
    case sequenceNumber
    case startTime
    case method
    case url
    case host
    case requestHeaders
    case requestSize
    case hasRequestBody
    case statusCode
    case statusMessage
    case responseHeaders
    case responseSize
    case hasResponseBody
    case requestSentTime
    case firstByteTime
    case completionTime
    case isHTTPS
    case connectionState
    case contentType
    case clientAddress
    case clientApp
    case isSentByLens
    case isCancelled
    case failureReason
    case duplicateOf
    case nPlusOneGroup
    case isWebSocket
    case webSocketMessageCount
    case isBreakpointed
    case breakpointPhase
    case highlightColor
    case appliedRules
    case modifiedResponse
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    sequenceNumber = try container.decode(Int.self, forKey: .sequenceNumber)
    startTime = try container.decode(Date.self, forKey: .startTime)
    method = try container.decode(String.self, forKey: .method)
    url = try container.decode(URL.self, forKey: .url)
    host = try container.decode(String.self, forKey: .host)
    requestHeaders = try container.decodeHeaders(forKey: .requestHeaders)
    requestSize = try container.decode(Int.self, forKey: .requestSize)
    hasRequestBody = try container.decode(Bool.self, forKey: .hasRequestBody)
    statusCode = try container.decodeIfPresent(Int.self, forKey: .statusCode)
    statusMessage = try container.decodeIfPresent(String.self, forKey: .statusMessage)
    responseHeaders = try container.decodeHeadersIfPresent(forKey: .responseHeaders)
    responseSize = try container.decodeIfPresent(Int.self, forKey: .responseSize)
    hasResponseBody = try container.decode(Bool.self, forKey: .hasResponseBody)
    requestSentTime = try container.decodeIfPresent(Date.self, forKey: .requestSentTime)
    firstByteTime = try container.decodeIfPresent(Date.self, forKey: .firstByteTime)
    completionTime = try container.decodeIfPresent(Date.self, forKey: .completionTime)
    isHTTPS = try container.decode(Bool.self, forKey: .isHTTPS)
    connectionState = try container.decode(ConnectionState.self, forKey: .connectionState)
    contentType = try container.decode(ContentType.self, forKey: .contentType)
    clientAddress = try container.decodeIfPresent(String.self, forKey: .clientAddress)
    clientApp = try container.decodeIfPresent(TrafficClientApp.self, forKey: .clientApp)
    isSentByLens = try container.decode(Bool.self, forKey: .isSentByLens)
    isCancelled = try container.decodeIfPresent(Bool.self, forKey: .isCancelled) ?? false
    failureReason = try container.decodeIfPresent(FailureReason.self, forKey: .failureReason) ?? .unknown
    duplicateOf = try container.decodeIfPresent(UUID.self, forKey: .duplicateOf)
    nPlusOneGroup = try container.decodeIfPresent(UUID.self, forKey: .nPlusOneGroup)
    isWebSocket = try container.decode(Bool.self, forKey: .isWebSocket)
    webSocketMessageCount = try container.decode(Int.self, forKey: .webSocketMessageCount)
    isBreakpointed = try container.decode(Bool.self, forKey: .isBreakpointed)
    breakpointPhase = try container.decodeIfPresent(BreakpointPhase.self, forKey: .breakpointPhase)
    highlightColor = try container.decodeIfPresent(HighlightColor.self, forKey: .highlightColor)
    appliedRules = try container.decode([AppliedRule].self, forKey: .appliedRules)
    modifiedResponse = try container.decodeIfPresent(ModifiedResponse.self, forKey: .modifiedResponse)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(sequenceNumber, forKey: .sequenceNumber)
    try container.encode(startTime, forKey: .startTime)
    try container.encode(method, forKey: .method)
    try container.encode(url, forKey: .url)
    try container.encode(host, forKey: .host)
    try container.encodeHeaders(requestHeaders, forKey: .requestHeaders)
    try container.encode(requestSize, forKey: .requestSize)
    try container.encode(hasRequestBody, forKey: .hasRequestBody)
    try container.encodeIfPresent(statusCode, forKey: .statusCode)
    try container.encodeIfPresent(statusMessage, forKey: .statusMessage)
    try container.encodeHeadersIfPresent(responseHeaders, forKey: .responseHeaders)
    try container.encodeIfPresent(responseSize, forKey: .responseSize)
    try container.encode(hasResponseBody, forKey: .hasResponseBody)
    try container.encodeIfPresent(requestSentTime, forKey: .requestSentTime)
    try container.encodeIfPresent(firstByteTime, forKey: .firstByteTime)
    try container.encodeIfPresent(completionTime, forKey: .completionTime)
    try container.encode(isHTTPS, forKey: .isHTTPS)
    try container.encode(connectionState, forKey: .connectionState)
    try container.encode(contentType, forKey: .contentType)
    try container.encodeIfPresent(clientAddress, forKey: .clientAddress)
    try container.encodeIfPresent(clientApp, forKey: .clientApp)
    try container.encode(isSentByLens, forKey: .isSentByLens)
    try container.encodeIfPresent(isCancelled ? true : nil, forKey: .isCancelled)
    try container.encodeIfPresent(failureReason == .unknown ? nil : failureReason, forKey: .failureReason)
    try container.encodeIfPresent(duplicateOf, forKey: .duplicateOf)
    try container.encodeIfPresent(nPlusOneGroup, forKey: .nPlusOneGroup)
    try container.encode(isWebSocket, forKey: .isWebSocket)
    try container.encode(webSocketMessageCount, forKey: .webSocketMessageCount)
    try container.encode(isBreakpointed, forKey: .isBreakpointed)
    try container.encodeIfPresent(breakpointPhase, forKey: .breakpointPhase)
    try container.encodeIfPresent(highlightColor, forKey: .highlightColor)
    try container.encode(appliedRules, forKey: .appliedRules)
    try container.encodeIfPresent(modifiedResponse, forKey: .modifiedResponse)
  }
}

extension ModifiedResponse: Codable {
  private enum CodingKeys: String, CodingKey {
    case statusCode
    case statusMessage
    case headers
    case body
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let statusCode = try container.decode(Int.self, forKey: .statusCode)
    let statusMessage = try container.decodeIfPresent(String.self, forKey: .statusMessage)
    let headers = try container.decodeHeaders(forKey: .headers)
    let body = try container.decodeIfPresent(Data.self, forKey: .body)
    self.init(statusCode: statusCode, statusMessage: statusMessage, headers: headers, body: body)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(statusCode, forKey: .statusCode)
    try container.encodeIfPresent(statusMessage, forKey: .statusMessage)
    try container.encodeHeaders(headers, forKey: .headers)
    try container.encodeIfPresent(body, forKey: .body)
  }
}

extension BreakpointInterception: Codable {
  private enum CodingKeys: String, CodingKey {
    case id
    case transactionId
    case createdAt
    case phase
    case matchedRule
    case method
    case url
    case host
    case headers
    case body
    case statusCode
    case statusMessage
    case requestHeaders
    case requestBody
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    transactionId = try container.decode(UUID.self, forKey: .transactionId)
    createdAt = try container.decode(Date.self, forKey: .createdAt)
    phase = try container.decode(BreakpointPhase.self, forKey: .phase)
    matchedRule = try container.decode(BreakpointRule.self, forKey: .matchedRule)
    method = try container.decode(String.self, forKey: .method)
    url = try container.decode(String.self, forKey: .url)
    host = try container.decode(String.self, forKey: .host)
    headers = try container.decodeHeaders(forKey: .headers)
    body = try container.decodeIfPresent(Data.self, forKey: .body)
    statusCode = try container.decodeIfPresent(UInt.self, forKey: .statusCode)
    statusMessage = try container.decodeIfPresent(String.self, forKey: .statusMessage)
    requestHeaders = try container.decodeHeadersIfPresent(forKey: .requestHeaders)
    requestBody = try container.decodeIfPresent(Data.self, forKey: .requestBody)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(transactionId, forKey: .transactionId)
    try container.encode(createdAt, forKey: .createdAt)
    try container.encode(phase, forKey: .phase)
    try container.encode(matchedRule, forKey: .matchedRule)
    try container.encode(method, forKey: .method)
    try container.encode(url, forKey: .url)
    try container.encode(host, forKey: .host)
    try container.encodeHeaders(headers, forKey: .headers)
    try container.encodeIfPresent(body, forKey: .body)
    try container.encodeIfPresent(statusCode, forKey: .statusCode)
    try container.encodeIfPresent(statusMessage, forKey: .statusMessage)
    try container.encodeHeadersIfPresent(requestHeaders, forKey: .requestHeaders)
    try container.encodeIfPresent(requestBody, forKey: .requestBody)
  }
}
