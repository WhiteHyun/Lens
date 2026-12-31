import Foundation
import ProxyEngine

nonisolated struct BodySubject: Hashable, Sendable {
  enum Part: Hashable, Sendable {
    case request
    case response
    case modified
  }

  let transactionID: UUID
  let part: Part
}

nonisolated struct BodyEndpoint: Hashable, Sendable {
  let part: BodySubject.Part
  let host: String
  let route: String

  init(part: BodySubject.Part, host: String, route: String) {
    self.part = part
    self.host = host
    self.route = route
  }

  @MainActor
  init(_ transaction: HttpTransaction, part: BodySubject.Part) {
    self.init(
      part: part,
      host: [transaction.url.host(percentEncoded: false)?.lowercased(), transaction.url.port.map(String.init)]
        .compactMap(\.self)
        .joined(separator: ":"),
      route: TransactionCopyService.methodAndPath(
        for: transaction,
        idPlaceholder: TransactionCopyService.idPlaceholder,
      ),
    )
  }
}

nonisolated enum BodyArrival: Equatable, Sendable {
  case here
  case onItsWay
  case awaited
  case none
  case gone
  case failed(FailureReason)
  case cancelled

  @MainActor
  static func request(of transaction: HttpTransaction, isGone: Bool) -> BodyArrival {
    let isFetched = transaction.bodiesLoaded
    if transaction.requestBody?.isEmpty == false {
      return .here
    }
    guard !isFetched, transaction.hasRequestBody else { return .none }
    return isGone ? .gone : .onItsWay
  }

  @MainActor
  static func response(of transaction: HttpTransaction, isGone: Bool) -> BodyArrival {
    let isFetched = transaction.bodiesLoaded
    _ = transaction.responseSize
    if transaction.responseBody?.isEmpty == false {
      return .here
    }
    if !isFetched, transaction.hasResponseBody {
      return isGone ? .gone : .onItsWay
    }
    if transaction.connectionState == .failed {
      return transaction.isCancelled ? .cancelled : .failed(transaction.failureReason)
    }
    return isAwaitingResponse(transaction) ? .awaited : .none
  }

  @MainActor
  static func isResponseOver(_ transaction: HttpTransaction) -> Bool {
    transaction.connectionState != .failed && !isAwaitingResponse(transaction)
  }

  @MainActor
  static func modified(_ body: Data?, of transaction: HttpTransaction, isGone: Bool) -> BodyArrival {
    let isFetched = transaction.bodiesLoaded
    if body?.isEmpty == false {
      return .here
    }
    guard !isFetched else { return .none }
    return isGone ? .gone : .onItsWay
  }

  @MainActor
  static func isAwaitingResponse(_ transaction: HttpTransaction) -> Bool {
    guard transaction.completionTime == nil else { return false }
    return switch transaction.connectionState {
    case .connecting, .requestSent, .responseHeaderReceived, .breakpointed: true
    case .completed, .failed, .webSocket: false
    }
  }
}

extension HttpTransaction {
  func passedItsBodyOn(under modified: ModifiedResponse) -> Bool {
    guard
      modified.body == nil, modified.statusCode >= 200, ![204, 304].contains(modified.statusCode),
      appliedRules.contains(where: { $0.kind == .breakpoint && $0.phase == .response })
    else { return false }
    let type = HTTPBodyText.header("content-type", in: responseHeaders ?? [])
    return type?.lowercased().hasPrefix("text/event-stream") == true
  }
}

nonisolated struct HTTPBodyInput: Equatable, Sendable {
  let data: Data?
  let contentType: ContentType
  let contentTypeHeader: String?
  let contentEncodingHeader: String?
  var isWhole = true

  var size: Int {
    data?.count ?? 0
  }

  func decode() -> HTTPBodyDecoder.DecodedBody? {
    HTTPBodyDecoder.inspect(
      bodyData: data,
      contentType: contentType,
      contentTypeHeader: contentTypeHeader,
      contentEncodingHeader: contentEncodingHeader,
    )
  }

  func shownText() -> String? {
    guard let decoded = decode(), let bytes = decoded.renderableData else { return nil }
    return HTTPBodyString.shownText(of: bytes, type: decoded.contentType, contentTypeHeader: contentTypeHeader)
  }

  var isSmallJSON: Bool {
    guard
      contentType == .json, contentEncodingHeader == nil,
      let data, data.count <= 512,
      data.first == UInt8(ascii: "{") || data.first == UInt8(ascii: "[")
    else { return false }
    return data.count(where: { $0 == UInt8(ascii: "{") || $0 == UInt8(ascii: "[") }) <= 16
  }

  @concurrent
  func open(
    _ plan: BodyOpeningPlan = BodyOpeningPlan(),
    before timeIsUp: (@Sendable () async -> Void)? = nil,
  ) async -> sending (body: PreparedHTTPBody, opening: BodyOpening)? {
    var search: BodyOpeningSearch?
    defer { search?.stop() }
    let body = makeBody { text in
      search = BodyOpeningSearch(plan, in: text)
    }
    guard let body else { return nil }
    let opening = await search?.result(before: timeIsUp) ?? plan.late
    guard !Task.isCancelled else { return nil }
    return (body, opening)
  }

  func makeBody(foundText: (BodyText) -> Void = { _ in }) -> PreparedHTTPBody? {
    guard !Task.isCancelled, let decoded = decode(), !Task.isCancelled else { return nil }
    guard let bytes = decoded.renderableData else {
      return PreparedHTTPBody(decoded: decoded)
    }
    switch decoded.contentType {
    case .json, .binary, .unknown:
      if let pretty = JSONPrettyPrinter.prettyPrint(bytes) {
        guard !Task.isCancelled else { return nil }
        let lines = JSONLines(prettyJSON: pretty)
        foundText(BodyText(lines))
        let json = PreparedContent(lines)
        guard !Task.isCancelled else { return nil }
        return PreparedHTTPBody(decoded: decoded, json: json)
      }

    default:
      break
    }
    guard !Task.isCancelled else { return nil }
    let shown = HTTPBodyString.shownText(of: bytes, type: decoded.contentType, contentTypeHeader: contentTypeHeader)
    guard let text = shown else {
      return PreparedHTTPBody(decoded: decoded, image: image(in: decoded))
    }
    foundText(BodyText(text))
    let form = decoded.contentType == .formUrlEncoded && isWhole ? FormBody(bytes) : nil
    return PreparedHTTPBody(decoded: decoded, text: text, form: form)
  }

  private func image(in decoded: HTTPBodyDecoder.DecodedBody) -> BodyImage? {
    guard case .image = decoded.contentType, isWhole else { return nil }
    return decoded.renderableData.flatMap(BodyImage.init)
  }
}

nonisolated extension HTTPBodyInput {
  init(_ data: Data?, headers: [(String, String)], contentType: ContentType, isOver: Bool = true) {
    let isWhole =
      switch contentType {
      case .formUrlEncoded, .image:
        isOver && Self.length(in: headers) <= data?.count ?? 0
      default:
        true
      }
    self.init(
      data: data,
      contentType: contentType,
      contentTypeHeader: HTTPBodyText.header("content-type", in: headers),
      contentEncodingHeader: HTTPBodyText.header("content-encoding", in: headers),
      isWhole: isWhole,
    )
  }

  private static func length(in headers: [(String, String)]) -> Int {
    HTTPBodyText.header("content-length", in: headers).flatMap(Int.init) ?? 0
  }
}

nonisolated enum HTTPBodyString {
  static func isText(_ bytes: Data, type: ContentType, contentTypeHeader: String?) -> Bool {
    let isGuess = type == .plainText && ContentType(from: contentTypeHeader) != .plainText
    if HTTPBodyText.isTextual(type), !isGuess {
      return true
    }
    return HTTPBodyDecoder.isProbablyText(bytes) && !bytes.contains(0)
  }

  static func shownText(of bytes: Data, type: ContentType, contentTypeHeader: String?) -> String? {
    guard type == .multipartFormData || isText(bytes, type: type, contentTypeHeader: contentTypeHeader)
    else { return nil }
    return text(of: bytes, contentTypeHeader: contentTypeHeader)
  }

  static func text(of bytes: Data, contentTypeHeader: String?) -> String? {
    if HTTPCharset.encoding(forContentTypeHeader: contentTypeHeader) == .utf8 {
      let cut = cutLength(of: bytes)
      let rest = bytes.dropLast(cut)
      if cut > 0, rest.contains(where: { $0 >= 0x80 }), let text = String(data: rest, encoding: .utf8) {
        return text
      }
    }
    return HTTPCharset.decodedString(bytes, contentTypeHeader: contentTypeHeader)
  }

  private static func cutLength(of bytes: Data) -> Int {
    for (back, byte) in bytes.suffix(3).reversed().enumerated() where byte & 0xC0 != 0x80 {
      let length =
        switch byte {
        case 0xF0...: 4
        case 0xE0...: 3
        case 0xC0...: 2
        default: 1
        }
      return length > back + 1 ? back + 1 : 0
    }
    return 0
  }
}

nonisolated struct PreparedHTTPBody {
  let decoded: HTTPBodyDecoder.DecodedBody
  var json: PreparedContent?
  var text: String?
  var form: FormBody?
  var image: BodyImage?

  var isText: Bool {
    json != nil || text != nil
  }

  var shownText: BodyText? {
    if let json {
      return BodyText(json.lines)
    }
    return text.map { BodyText($0) }
  }
}

@MainActor
final class SmallJSONBody {
  private var last: (input: HTTPBodyInput, body: PreparedHTTPBody)?

  func document(for input: HTTPBodyInput) -> PreparedHTTPBody? {
    if let last, last.input == input {
      return last.body
    }
    guard input.isSmallJSON, let body = input.makeBody() else { return nil }
    last = (input, body)
    return body
  }
}

nonisolated struct RawBodyInput: Equatable, Sendable {
  enum Source: Equatable, Sendable {
    case response(HTTPBodyInput)
    case decoded(Data, String?)
  }

  let prefix: [String]
  let source: Source

  @concurrent
  func makeText() async -> String? {
    guard !Task.isCancelled else { return nil }
    var lines = prefix
    switch source {
    case let .response(input):
      if let text = input.shownText() {
        lines.append(text)
      } else if let raw = input.data, !raw.isEmpty {
        lines.append("<\(raw.count) bytes>")
      }

    case let .decoded(bytes, header):
      lines.append(HTTPBodyString.text(of: bytes, contentTypeHeader: header) ?? "<Unable to decode body>")
    }
    guard !Task.isCancelled else { return nil }
    return lines.joined(separator: "\n")
  }
}

nonisolated struct BodyRequest: Equatable, Sendable {
  let subject: BodySubject
  let endpoint: BodyEndpoint
  let input: HTTPBodyInput
  let head: [String]
  let mode: ResponseBodyMode
  let isDump: Bool
  var baseURL: URL?

  var isRaw: Bool {
    isDump || mode == .raw
  }

  var bodyStart: Int {
    isRaw ? head.reduce(0) { $0 + $1.utf16.count + 1 } : 0
  }
}

nonisolated struct BodyTarget: Equatable, Sendable {
  let request: BodyRequest
  let arrival: BodyArrival

  var isReady: Bool {
    switch arrival {
    case .here: true
    case .awaited, .none, .failed, .cancelled: request.isDump && request.head.contains { !$0.isEmpty }
    case .onItsWay, .gone: false
    }
  }
}

struct BodyPage: Identifiable {
  enum Content {
    case json(PreparedContent)
    case text(String)
    case form([KVRow], text: String)
    case html(String)
    case image(BodyImage)
    case binary(HexDump)
    case undecodable(HTTPBodyDecoder.DecodedBody)
  }

  let id: UUID = .init()
  let request: BodyRequest
  let mode: ResponseBodyMode
  let decoded: HTTPBodyDecoder.DecodedBody?
  let content: Content
  let opening: BodyOpening

  init(_ request: BodyRequest, raw text: String, decoded: HTTPBodyDecoder.DecodedBody?, opening: BodyOpening) {
    self.request = request
    mode = .raw
    self.decoded = decoded
    content = .text(text)
    self.opening = opening
  }

  init(_ request: BodyRequest, _ body: PreparedHTTPBody, opening: BodyOpening) {
    self.request = request
    let mode = Self.shownMode(for: request.mode, of: body.decoded)
    self.mode = mode
    decoded = body.decoded
    content = Self.content(of: body, in: mode)
    self.opening = opening
  }

  static func shownMode(for mode: ResponseBodyMode, of decoded: HTTPBodyDecoder.DecodedBody) -> ResponseBodyMode {
    ResponseBodyMode.modes(for: decoded.contentType).contains(mode) ? mode : .pretty
  }

  private static func content(of body: PreparedHTTPBody, in mode: ResponseBodyMode) -> Content {
    guard let bytes = body.decoded.renderableData else { return .undecodable(body.decoded) }
    if let image = body.image {
      return .image(image)
    }
    if let json = body.json {
      return .json(json)
    }
    guard let text = body.text else { return .binary(HexDump(bytes)) }
    if mode == .pretty, let form = body.form {
      return .form(form.rows, text: text)
    }
    return mode == .preview ? .html(text) : .text(text)
  }

  func shownContent(isSearched: Bool) -> Content {
    if isSearched, case let .form(_, text) = content {
      return .text(text)
    }
    return content
  }

  var size: Int {
    max(request.input.size, decoded?.renderedData.count ?? 0, image?.size ?? 0)
  }

  var modes: [ResponseBodyMode] {
    switch content {
    case .json, .text, .form, .html: decoded?.contentType == .html ? ResponseBodyMode.allCases : [.pretty, .raw]
    case .image, .binary, .undecodable: []
    }
  }

  var image: BodyImage? {
    if case let .image(image) = content {
      return image
    }
    return nil
  }

  var isText: Bool {
    switch content {
    case .json, .text, .form: true
    case .html, .image, .binary, .undecodable: false
    }
  }

  var isPreview: Bool {
    if case .html = content {
      return true
    }
    return false
  }
}
