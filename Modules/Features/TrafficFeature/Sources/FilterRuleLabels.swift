import Foundation
import ProxyEngine

extension TrafficScope {
  var title: String {
    switch self {
    case .all: String(localized: "All")
    case .api: String(localized: "API")
    case .errors: String(localized: "Errors")
    case .slow: String(localized: "Slow")
    }
  }

  var explanation: String {
    switch self {
    case .all: String(localized: "Show every request; keep the search and advanced filters")
    case .api: String(localized: "Leave out pages and the images, scripts and other files they load")
    case .errors: String(localized: "Only requests that failed or were answered 4XX or 5XX")
    case .slow: String(localized: "Only requests that took 1 second or longer")
    }
  }
}

extension TrafficSearchTarget {
  var title: String {
    switch self {
    case .urlAndHost: String(localized: "URL and Host")
    case .headers: String(localized: "Headers")
    case .bodies: String(localized: "Bodies")
    }
  }

  var placeholder: String {
    switch self {
    case .urlAndHost: String(localized: "Search URL or host")
    case .headers: String(localized: "Search headers")
    case .bodies: String(localized: "Search bodies")
    }
  }
}

extension FilterProperty {
  var label: String {
    switch self {
    case .method: String(localized: "Method")
    case .status: String(localized: "Status")
    case .host: String(localized: "Host")
    case .path: String(localized: "Path")
    case .url: String(localized: "URL")
    case .contentType: String(localized: "Content Type")
    case .requestSize: String(localized: "Request Size")
    case .responseSize: String(localized: "Response Size")
    case .duration: String(localized: "Duration")
    case .isWebSocket: String(localized: "Is WebSocket")
    case .isHTTPS: String(localized: "Is HTTPS")
    case .isSentByLens: String(localized: "Sent by Lens")
    case .isDuplicate: String(localized: "Duplicate")
    case .isNPlusOne: String(localized: "N+1")
    case .requestHeader: String(localized: "Request Header")
    case .responseHeader: String(localized: "Response Header")
    case .header: String(localized: "Header")
    case .requestBody: String(localized: "Request Body")
    case .responseBody: String(localized: "Response Body")
    case .body: String(localized: "Body")
    }
  }
}

extension FilterOperator {
  var label: String {
    switch self {
    case .is: String(localized: "is")
    case .isNot: String(localized: "is not")
    case .contains: String(localized: "contains")
    case .doesNotContain: String(localized: "does not contain")
    case .startsWith: String(localized: "starts with")
    case .endsWith: String(localized: "ends with")
    case .matchesRegex: String(localized: "matches regex")
    case .doesNotMatchRegex: String(localized: "does not match regex")
    case .isTrue: String(localized: "is true")
    case .isFalse: String(localized: "is false")
    case .equals, .greaterThan, .lessThan, .greaterThanOrEqual, .lessThanOrEqual: rawValue
    }
  }
}

extension FilterRule {
  var label: String {
    if property.propertyType == .boolean {
      return booleanLabel
    }
    let property = property.label
    let value =
      switch self.property {
      case .requestSize, .responseSize: String(localized: "\(value) bytes")
      case .duration: String(localized: "\(value) seconds")
      default: value
      }
    return switch `operator` {
    case .is: String(localized: "\(property) is \(value)")
    case .isNot: String(localized: "\(property) is not \(value)")
    case .contains: String(localized: "\(property) contains \(value)")
    case .doesNotContain: String(localized: "\(property) does not contain \(value)")
    case .startsWith: String(localized: "\(property) starts with \(value)")
    case .endsWith: String(localized: "\(property) ends with \(value)")
    case .matchesRegex: String(localized: "\(property) matches regex \(value)")
    case .doesNotMatchRegex: String(localized: "\(property) does not match regex \(value)")
    case .equals, .greaterThan, .lessThan, .greaterThanOrEqual, .lessThanOrEqual, .isTrue, .isFalse:
      "\(property) \(`operator`.label) \(value)"
    }
  }

  private var booleanLabel: String {
    switch (property, `operator`) {
    case (.isWebSocket, .isTrue): String(localized: "WebSocket")
    case (.isWebSocket, .isFalse): String(localized: "Not WebSocket")
    case (.isHTTPS, .isTrue): String(localized: "HTTPS")
    case (.isHTTPS, .isFalse): String(localized: "Not HTTPS")
    case (.isSentByLens, .isTrue): String(localized: "Sent by Lens")
    case (.isSentByLens, .isFalse): String(localized: "Not Sent by Lens")
    case (.isDuplicate, .isTrue): String(localized: "Duplicates")
    case (.isDuplicate, .isFalse): String(localized: "No Duplicates")
    case (.isNPlusOne, .isTrue): String(localized: "N+1 Calls")
    case (.isNPlusOne, .isFalse): String(localized: "No N+1 Calls")
    default: "\(property.label) \(`operator`.label)"
    }
  }

  var validationMessage: String? {
    switch validationIssue {
    case nil, .missingValue: nil
    case .notANumber: String(localized: "Enter a finite number of zero or more.")
    case .statusNotWholeNumber: String(localized: "Enter a whole-number HTTP status code.")
    case .statusNotDigits: String(localized: "Enter HTTP status digits, such as 200 or a prefix like 4.")
    case .statusOutOfRange: String(localized: "Enter an HTTP status code from 100 to 599.")
    case .invalidPattern: String(localized: "Enter a valid regular expression.")
    }
  }
}

extension ContentType {
  var label: String {
    switch self {
    case .json, .xml, .html: displayName
    case .image: String(localized: "Image")
    case .formUrlEncoded: String(localized: "Form")
    case .multipartFormData: String(localized: "Multipart")
    case .plainText: String(localized: "Text")
    case .binary: String(localized: "Binary")
    case .unknown: String(localized: "Unknown")
    }
  }
}
