import Foundation

public struct TrafficSearchCondition: Hashable, Sendable, Codable {
  public enum Field: String, Sendable, Codable, CaseIterable {
    case requestHeader
    case responseHeader
    case header
    case requestBody
    case responseBody
    case body

    public var isBody: Bool {
      switch self {
      case .requestBody, .responseBody, .body: true
      case .requestHeader, .responseHeader, .header: false
      }
    }

    var readsRequest: Bool {
      switch self {
      case .requestHeader, .header, .requestBody, .body: true
      case .responseHeader, .responseBody: false
      }
    }

    var readsResponse: Bool {
      switch self {
      case .responseHeader, .header, .responseBody, .body: true
      case .requestHeader, .requestBody: false
      }
    }
  }

  public var property: FilterProperty
  public var `operator`: FilterOperator
  public var value: String

  public init(property: FilterProperty, operator: FilterOperator, value: String) {
    self.property = property
    self.operator = `operator`
    self.value = value
  }

  public init?(_ rule: FilterRule) {
    guard rule.property.searchField != nil || rule.operator.isRegularExpression else { return nil }
    self.init(property: rule.property, operator: rule.operator, value: rule.value)
  }

  public func answer(for subject: TrafficSearchSubject) -> TrafficSearchAnswer {
    var prepared = PreparedSearchSubject(subject)
    return prepared.evaluate(PreparedSearchCondition(self))
  }
}

public enum TrafficSearchAnswer: UInt8, Sendable, Codable, Hashable {
  case notMet = 0
  case met = 1
  case unfinished = 2

  public init(_ isMet: Bool) {
    self = isMet ? .met : .notMet
  }

  public func and(_ other: Self) -> Self {
    if self == .notMet || other == .notMet {
      return .notMet
    }
    return self == .unfinished || other == .unfinished ? .unfinished : .met
  }

  public func or(_ other: Self) -> Self {
    if self == .met || other == .met {
      return .met
    }
    return self == .unfinished || other == .unfinished ? .unfinished : .notMet
  }
}

extension FilterProperty {
  public var searchField: TrafficSearchCondition.Field? {
    switch self {
    case .requestHeader: .requestHeader
    case .responseHeader: .responseHeader
    case .header: .header
    case .requestBody: .requestBody
    case .responseBody: .responseBody
    case .body: .body
    case .method, .status, .host, .path, .url, .contentType, .requestSize, .responseSize, .duration,
         .isWebSocket, .isHTTPS, .isSentByLens, .isDuplicate, .isNPlusOne:
      nil
    }
  }
}

extension FilterOperator {
  public var isRegularExpression: Bool {
    self == .matchesRegex || self == .doesNotMatchRegex
  }
}

extension [FilterRule] {
  public var searchConditions: [TrafficSearchCondition] {
    var seen = Set<TrafficSearchCondition>()
    return compactMap(TrafficSearchCondition.init).filter { seen.insert($0).inserted }
  }
}

public struct TrafficSearchSubject: Sendable {
  public var requestHeaders: [(String, String)]
  public var requestBody: Data?
  public var responseHeaders: [(String, String)]?
  public var responseBody: Data?
  public var modifiedResponseHeaders: [(String, String)]?
  public var modifiedResponseBody: Data?
  public var values: [FilterProperty: String]

  public init(
    requestHeaders: [(String, String)] = [],
    requestBody: Data? = nil,
    responseHeaders: [(String, String)]? = nil,
    responseBody: Data? = nil,
    modifiedResponseHeaders: [(String, String)]? = nil,
    modifiedResponseBody: Data? = nil,
    values: [FilterProperty: String] = [:],
  ) {
    self.requestHeaders = requestHeaders
    self.requestBody = requestBody
    self.responseHeaders = responseHeaders
    self.responseBody = responseBody
    self.modifiedResponseHeaders = modifiedResponseHeaders
    self.modifiedResponseBody = modifiedResponseBody
    self.values = values
  }
}

extension FilterableTransaction {
  public func searchSubject(for conditions: [TrafficSearchCondition]) -> TrafficSearchSubject {
    var subject = searchSubject
    for condition in conditions where condition.property.searchField == nil {
      if subject.values[condition.property] == nil {
        subject.values[condition.property] = FilterRule.value(of: condition.property, in: self)
      }
    }
    return subject
  }
}

extension HttpTransaction {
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
}

public struct TrafficSearchMatch: Sendable, Codable, Equatable {
  public let id: UUID
  public let answers: [TrafficSearchAnswer]

  public init(id: UUID, answers: [TrafficSearchAnswer]) {
    self.id = id
    self.answers = answers
  }
}

public enum TrafficSearch {
  public static let maxDecodedBodySize = 32 * 1024 * 1024

  @concurrent
  public static func evaluate(
    _ conditions: [TrafficSearchCondition],
    on subjects: [(id: UUID, subject: TrafficSearchSubject)],
  ) async -> [TrafficSearchMatch] {
    guard !conditions.isEmpty, !subjects.isEmpty else {
      return subjects.map { TrafficSearchMatch(id: $0.id, answers: []) }
    }
    let prepared = conditions.map(PreparedSearchCondition.init)
    let workers = max(1, min(ProcessInfo.processInfo.activeProcessorCount, subjects.count / 32))
    guard workers > 1 else {
      return evaluate(prepared, on: subjects[...])
    }

    let sliceLength = (subjects.count + workers - 1) / workers
    return await withTaskGroup(of: (Int, [TrafficSearchMatch]).self) { group in
      var start = 0
      var index = 0
      while start < subjects.count {
        let slice = subjects[start ..< min(start + sliceLength, subjects.count)]
        let sliceIndex = index
        group.addTask { (sliceIndex, evaluate(prepared, on: slice)) }
        start += sliceLength
        index += 1
      }
      var slices = [[TrafficSearchMatch]](repeating: [], count: index)
      for await (sliceIndex, matches) in group {
        slices[sliceIndex] = matches
      }
      return slices.flatMap(\.self)
    }
  }

  private static func evaluate(
    _ conditions: [PreparedSearchCondition],
    on subjects: ArraySlice<(id: UUID, subject: TrafficSearchSubject)>,
  ) -> [TrafficSearchMatch] {
    var matches = [TrafficSearchMatch]()
    matches.reserveCapacity(subjects.count)
    for (id, subject) in subjects {
      if Task.isCancelled {
        break
      }
      var prepared = PreparedSearchSubject(subject)
      matches.append(TrafficSearchMatch(id: id, answers: conditions.map { prepared.evaluate($0) }))
    }
    return matches
  }
}

struct PreparedSearchCondition: Sendable {
  let property: FilterProperty
  let field: TrafficSearchCondition.Field?
  let matcher: FilterTextMatcher

  init(_ condition: TrafficSearchCondition) {
    property = condition.property
    field = condition.property.searchField
    matcher = FilterTextMatcher(operator: condition.operator, value: condition.value)
  }
}

struct PreparedSearchSubject {
  private let subject: TrafficSearchSubject
  private var requestLines: [HeaderLine]?
  private var responseLines: [HeaderLine]?
  private var requestBody: Prepared = .notYet
  private var responseBody: Prepared = .notYet
  private var modifiedResponseBody: Prepared = .notYet

  private enum Prepared {
    case notYet
    case ready(SearchableBody?)
  }

  init(_ subject: TrafficSearchSubject) {
    self.subject = subject
  }

  mutating func evaluate(_ condition: PreparedSearchCondition) -> TrafficSearchAnswer {
    guard condition.matcher.isValid else { return .notMet }
    let found: Bool? =
      if let field = condition.field {
        field.isBody ? bodyMatches(field, condition.matcher) : headerMatches(field, condition.matcher)
      } else {
        condition.matcher.matches(subject.values[condition.property] ?? "")
      }
    guard let found else { return .unfinished }
    return TrafficSearchAnswer(condition.matcher.isNegated ? !found : found)
  }

  private static func anyMatch<Texts: Sequence>(_ texts: Texts, _ matches: (Texts.Element) -> Bool?) -> Bool? {
    var finished = true
    for text in texts {
      switch matches(text) {
      case true?: return true
      case false?: break
      case nil: finished = false
      }
    }
    return finished ? false : nil
  }

  private struct HeaderLine {
    let name: String
    let line: String
  }

  private mutating func headerMatches(_ field: TrafficSearchCondition.Field, _ matcher: FilterTextMatcher) -> Bool? {
    var lines = [HeaderLine]()
    if field.readsRequest {
      let request = requestLines ?? Self.lines(subject.requestHeaders)
      requestLines = request
      lines += request
    }
    if field.readsResponse {
      let response = responseLines
        ?? Self.lines((subject.responseHeaders ?? []) + (subject.modifiedResponseHeaders ?? []))
      responseLines = response
      lines += response
    }
    return Self.anyMatch(lines) { matcher.matchesHeader(name: $0.name, line: $0.line) }
  }

  private static func lines(_ headers: [(String, String)]) -> [HeaderLine] {
    headers.map { HeaderLine(name: $0.0, line: "\($0.0): \($0.1)") }
  }

  private mutating func bodyMatches(_ field: TrafficSearchCondition.Field, _ matcher: FilterTextMatcher) -> Bool? {
    var bodies = [SearchableBody]()
    if field.readsRequest, let body = Self.body(&requestBody, subject.requestBody, headers: subject.requestHeaders) {
      bodies.append(body)
    }
    if field.readsResponse {
      if let body = Self.body(&responseBody, subject.responseBody, headers: subject.responseHeaders ?? []) {
        bodies.append(body)
      }
      if
        let body = Self.body(
          &modifiedResponseBody,
          subject.modifiedResponseBody,
          headers: subject.modifiedResponseHeaders ?? [],
        ) {
        bodies.append(body)
      }
    }
    return Self.anyMatch(bodies) { $0.matches(matcher) }
  }

  private static func body(_ prepared: inout Prepared, _ data: Data?, headers: [(String, String)]) -> SearchableBody? {
    if case let .ready(body) = prepared {
      return body
    }
    let body = SearchableBody(data, headers: headers)
    prepared = .ready(body)
    return body
  }
}

final class TrafficSearchReader {
  private var subject: PreparedSearchSubject
  private var answers: [TrafficSearchCondition: TrafficSearchAnswer] = [:]

  init(_ subject: TrafficSearchSubject) {
    self.subject = PreparedSearchSubject(subject)
  }

  func answer(_ condition: TrafficSearchCondition) -> TrafficSearchAnswer {
    if let answer = answers[condition] {
      return answer
    }
    let answer = subject.evaluate(PreparedSearchCondition(condition))
    answers[condition] = answer
    return answer
  }
}

public final class SearchableBody {
  private let written: Spelling
  private var unescaped: Spelling??
  private let isJSON: Bool

  public init?(_ body: Data?, headers: [(String, String)]) {
    let contentTypeHeader = HTTPBodyText.header("content-type", in: headers)
    guard
      let data = HTTPBodyDecoder.searchableData(
        bodyData: body,
        contentTypeHeader: contentTypeHeader,
        contentEncodingHeader: HTTPBodyText.header("content-encoding", in: headers),
        maxDecodedSize: TrafficSearch.maxDecodedBodySize,
      )
    else { return nil }
    written = Spelling(data, contentTypeHeader: contentTypeHeader)
    isJSON = Self.isJSON(data, contentTypeHeader: contentTypeHeader)
  }

  public func contains(_ text: String) -> Bool {
    matches(FilterTextMatcher(operator: .contains, value: text)) == true
  }

  public var texts: [String] {
    [unescapedSpelling?.text, written.text].compactMap(\.self)
  }

  func matches(_ matcher: FilterTextMatcher) -> Bool? {
    let found = written.matches(matcher)
    guard found != true, let unescapedSpelling else { return found }
    switch unescapedSpelling.matches(matcher) {
    case true?: return true
    case false?: return found
    case nil: return nil
    }
  }

  private var unescapedSpelling: Spelling? {
    if let unescaped {
      return unescaped
    }
    let spelling = isJSON ? written.decodingEscapes() : nil
    unescaped = .some(spelling)
    return spelling
  }

  private static func isJSON(_ data: Data, contentTypeHeader: String?) -> Bool {
    switch ContentType(from: contentTypeHeader) {
    case .json:
      return true

    case .plainText, .html, .unknown:
      let first = data.first { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }
      return first == UInt8(ascii: "{") || first == UInt8(ascii: "[")

    case .xml, .image, .formUrlEncoded, .multipartFormData, .binary:
      return false
    }
  }

  private final class Spelling {
    private let data: Data
    private let contentTypeHeader: String?
    private let isUTF8: Bool
    private var decodedText: String??

    init(_ data: Data, contentTypeHeader: String?) {
      self.data = data
      self.contentTypeHeader = contentTypeHeader
      isUTF8 = HTTPCharset.encoding(forContentTypeHeader: contentTypeHeader) == .utf8
    }

    var text: String? {
      if let decodedText {
        return decodedText
      }
      var text = HTTPCharset.decodedString(data, contentTypeHeader: contentTypeHeader)
      text?.makeContiguousUTF8()
      decodedText = .some(text)
      return text
    }

    func decodingEscapes() -> Spelling? {
      if isUTF8 {
        return JSONEscapes.decodingUnicode(in: data).map { Spelling($0, contentTypeHeader: contentTypeHeader) }
      }
      return text.flatMap { JSONEscapes.decodingUnicode(in: Data($0.utf8)) }.map { Spelling($0, contentTypeHeader: nil) }
    }

    func matches(_ matcher: FilterTextMatcher) -> Bool? {
      if matcher.comparesBytes, isUTF8 {
        return data.withUnsafeBytes { matcher.matches(utf8: $0) }
      }
      guard let text else { return false }
      return matcher.matches(text)
    }
  }
}
