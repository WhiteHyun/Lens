import Foundation

public enum FilterCombinator: String, Codable, Sendable, CaseIterable, Identifiable {
  case and = "AND"
  case or = "OR"

  public var id: String {
    rawValue
  }

  public var displayText: String {
    switch self {
    case .and: "and"
    case .or: "or"
    }
  }
}

public enum FilterProperty: String, Codable, Sendable, CaseIterable, Identifiable {
  case method = "Method"
  case status = "Status"
  case host = "Host"
  case path = "Path"
  case url = "URL"
  case contentType = "Content Type"
  case requestSize = "Request Size"
  case responseSize = "Response Size"
  case duration = "Duration"
  case isWebSocket = "Is WebSocket"
  case isHTTPS = "Is HTTPS"
  case isSentByLens = "Sent by Lens"
  case isDuplicate = "Duplicate"
  case isNPlusOne = "N+1"
  case requestHeader = "Request Header"
  case responseHeader = "Response Header"
  case header = "Header"
  case requestBody = "Request Body"
  case responseBody = "Response Body"
  case body = "Body"

  public var id: String {
    rawValue
  }

  public var propertyType: PropertyType {
    switch self {
    case .method, .status, .host, .path, .url, .contentType,
         .requestHeader, .responseHeader, .header, .requestBody, .responseBody, .body:
      .string
    case .requestSize, .responseSize, .duration:
      .numeric
    case .isWebSocket, .isHTTPS, .isSentByLens, .isDuplicate, .isNPlusOne:
      .boolean
    }
  }

  public var icon: String {
    switch self {
    case .method: "arrow.left.arrow.right"
    case .status: "number"
    case .host: "server.rack"
    case .path: "folder"
    case .url: "link"
    case .contentType: "doc.text"
    case .requestSize: "arrow.up.circle"
    case .responseSize: "arrow.down.circle"
    case .duration: "clock"
    case .isWebSocket: "arrow.left.arrow.right.circle"
    case .isHTTPS: "lock.shield"
    case .isSentByLens: "paperplane"
    case .isDuplicate: "square.on.square"
    case .isNPlusOne: "square.stack.3d.down.right"
    case .requestHeader: "arrow.up.doc"
    case .responseHeader: "arrow.down.doc"
    case .header: "list.bullet.rectangle"
    case .requestBody: "arrow.up.doc.fill"
    case .responseBody: "arrow.down.doc.fill"
    case .body: "doc.text.magnifyingglass"
    }
  }

  public enum PropertyType {
    case string
    case numeric
    case boolean
  }
}

public enum FilterOperator: String, Codable, Sendable, CaseIterable, Identifiable {
  case `is`
  case isNot = "is not"
  case contains
  case doesNotContain = "does not contain"
  case startsWith = "starts with"
  case endsWith = "ends with"
  case matchesRegex = "matches regex"
  case doesNotMatchRegex = "does not match regex"

  case equals = "="
  case greaterThan = ">"
  case lessThan = "<"
  case greaterThanOrEqual = ">="
  case lessThanOrEqual = "<="

  case isTrue = "is true"
  case isFalse = "is false"

  public var id: String {
    rawValue
  }

  public static func availableOperators(for propertyType: FilterProperty.PropertyType) -> [FilterOperator] {
    switch propertyType {
    case .string:
      [.is, .isNot, .contains, .doesNotContain, .startsWith, .endsWith, .matchesRegex, .doesNotMatchRegex]
    case .numeric:
      [.equals, .greaterThan, .lessThan, .greaterThanOrEqual, .lessThanOrEqual]
    case .boolean:
      [.isTrue, .isFalse]
    }
  }
}

public struct FilterRule: Identifiable, Codable, Sendable, Equatable {
  public let id: UUID
  public var property: FilterProperty
  public var `operator`: FilterOperator
  public var value: String
  public var combinator: FilterCombinator

  public init(
    id: UUID = UUID(),
    property: FilterProperty,
    operator: FilterOperator,
    value: String = "",
    combinator: FilterCombinator = .and,
  ) {
    self.id = id
    self.property = property
    self.operator = `operator`
    self.value = value
    self.combinator = combinator
  }

  public func evaluate(
    against transaction: some FilterableTransaction,
    searchMatch: ((TrafficSearchCondition) -> TrafficSearchAnswer?)? = nil,
  ) -> Bool {
    answer(against: transaction, searchMatch: searchMatch) == .met
  }

  public func answer(
    against transaction: some FilterableTransaction,
    searchMatch: ((TrafficSearchCondition) -> TrafficSearchAnswer?)? = nil,
  ) -> TrafficSearchAnswer {
    if let condition = TrafficSearchCondition(self) {
      if let searchMatch {
        return searchMatch(condition) ?? .notMet
      }
      return condition.answer(for: transaction.searchSubject(for: [condition]))
    }
    return TrafficSearchAnswer(applyOperator(comparing: Self.value(of: property, in: transaction), to: value))
  }

  static func value(of property: FilterProperty, in transaction: some FilterableTransaction) -> String {
    switch property {
    case .method:
      return transaction.method

    case .status:
      return transaction.statusCode.map { String($0) } ?? ""

    case .host:
      return transaction.host

    case .path:
      return transaction.url.path

    case .url:
      return transaction.urlText

    case .contentType:
      return transaction.responseHeaders?.first { name, _ in name.lowercased() == "content-type" }?.1 ?? ""

    case .requestSize:
      return String(transaction.requestSize)

    case .responseSize:
      return String(transaction.responseSize ?? 0)

    case .duration:
      if let completion = transaction.completionTime {
        let duration = completion.timeIntervalSince(transaction.startTime)
        return String(format: "%.3f", duration)
      }
      return "0"

    case .isWebSocket:
      return transaction.isWebSocket ? "true" : "false"

    case .isHTTPS:
      return transaction.isHTTPS ? "true" : "false"

    case .isSentByLens:
      return transaction.isSentByLens ? "true" : "false"

    case .isDuplicate:
      return transaction.isDuplicate ? "true" : "false"

    case .isNPlusOne:
      return transaction.isNPlusOne ? "true" : "false"

    case .requestHeader, .responseHeader, .header, .requestBody, .responseBody, .body:
      return ""
    }
  }

  private func applyOperator(comparing actual: String, to expected: String) -> Bool {
    switch `operator` {
    case .is:
      actual.lowercased() == expected.lowercased()
    case .isNot:
      actual.lowercased() != expected.lowercased()
    case .contains:
      actual.lowercased().contains(expected.lowercased())
    case .doesNotContain:
      !actual.lowercased().contains(expected.lowercased())
    case .startsWith:
      actual.lowercased().hasPrefix(expected.lowercased())
    case .endsWith:
      actual.lowercased().hasSuffix(expected.lowercased())
    case .matchesRegex, .doesNotMatchRegex:
      false
    case .equals:
      compareNumeric(actual, expected, ==)
    case .greaterThan:
      compareNumeric(actual, expected, >)
    case .lessThan:
      compareNumeric(actual, expected, <)
    case .greaterThanOrEqual:
      compareNumeric(actual, expected, >=)
    case .lessThanOrEqual:
      compareNumeric(actual, expected, <=)
    case .isTrue:
      actual.lowercased() == "true"
    case .isFalse:
      actual.lowercased() == "false"
    }
  }

  private func compareNumeric(_ actual: String, _ expected: String, _ comparator: (Double, Double) -> Bool) -> Bool {
    guard
      let actualNum = Double(actual),
      let expectedNum = Double(expected)
    else {
      return false
    }
    return comparator(actualNum, expectedNum)
  }

  public var displayText: String {
    if property.propertyType == .boolean {
      return "\(property.rawValue) \(`operator`.rawValue)"
    }
    let unit =
      switch property {
      case .requestSize, .responseSize: " bytes"
      case .duration: " seconds"
      default: ""
      }
    return "\(property.rawValue) \(`operator`.rawValue) \(value)\(unit)"
  }

  public enum ValidationIssue: Equatable, Sendable {
    case missingValue
    case notANumber
    case statusNotWholeNumber
    case statusNotDigits
    case statusOutOfRange
    case invalidPattern
  }

  public var validationIssue: ValidationIssue? {
    if property.propertyType == .boolean {
      return nil
    }
    let input = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !input.isEmpty else { return .missingValue }

    switch `operator` {
    case .equals, .greaterThan, .lessThan, .greaterThanOrEqual, .lessThanOrEqual:
      guard let number = Double(input), number.isFinite, number >= 0 else {
        return .notANumber
      }
      if property == .status, Int(input) == nil {
        return .statusNotWholeNumber
      }

    case .matchesRegex, .doesNotMatchRegex:
      guard FilterRegex.compiled(value) != nil else { return .invalidPattern }

    default:
      if property == .status {
        guard input.utf8.allSatisfy({ (48 ... 57).contains($0) }), input.count <= 3 else {
          return .statusNotDigits
        }
        if `operator` == .is || `operator` == .isNot {
          guard let code = Int(input), (100 ... 599).contains(code) else {
            return .statusOutOfRange
          }
        }
      }
    }
    return nil
  }

  public var validationError: String? {
    switch validationIssue {
    case nil: nil
    case .missingValue: "Enter a value for \(property.rawValue.lowercased())."
    case .notANumber: "Enter a finite number of zero or more."
    case .statusNotWholeNumber: "Enter a whole-number HTTP status code."
    case .statusNotDigits: "Enter HTTP status digits, such as 200 or a prefix like 4."
    case .statusOutOfRange: "Enter an HTTP status code from 100 to 599."
    case .invalidPattern: "Enter a valid regular expression."
    }
  }
}
