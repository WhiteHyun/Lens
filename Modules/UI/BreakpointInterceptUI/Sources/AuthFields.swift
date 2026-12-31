import Foundation

enum AuthType: String, CaseIterable, Identifiable {
  case none = "None"
  case bearer = "Bearer"
  case basic = "Basic"
  case other = "Other"

  var id: String {
    rawValue
  }

  var title: String {
    switch self {
    case .none: String(localized: "None")
    case .bearer, .basic: rawValue
    case .other: String(localized: "Other")
    }
  }
}

struct AuthFields: Equatable {
  var type: AuthType = .none
  var bearerToken = ""
  var basicUsername = ""
  var basicPassword = ""
  var otherValue = ""

  init(headerValue: String?) {
    guard let headerValue else { return }
    if headerValue.hasPrefix("Bearer ") {
      type = .bearer
      bearerToken = String(headerValue.dropFirst("Bearer ".count))
    } else if let credentials = Self.basicCredentials(in: headerValue) {
      type = .basic
      (basicUsername, basicPassword) = credentials
    } else {
      type = .other
      otherValue = headerValue
    }
  }

  var headerValue: String? {
    switch type {
    case .none:
      nil

    case .bearer:
      bearerToken.isEmpty ? nil : "Bearer \(bearerToken)"

    case .basic:
      basicUsername.isEmpty && basicPassword.isEmpty
        ? nil
        : "Basic \(Data("\(basicUsername):\(basicPassword)".utf8).base64EncodedString())"

    case .other:
      otherValue.isEmpty ? nil : otherValue
    }
  }

  private static func basicCredentials(in value: String) -> (String, String)? {
    guard
      value.hasPrefix("Basic "),
      let data = Data(base64Encoded: String(value.dropFirst("Basic ".count))),
      let text = String(data: data, encoding: .utf8),
      let colon = text.firstIndex(of: ":")
    else { return nil }
    return (String(text[..<colon]), String(text[text.index(after: colon)...]))
  }
}
