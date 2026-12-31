import Foundation
import LensMCPProtocol

struct ToolFailure: Error {
  let message: String
}

struct ToolArguments {
  private let values: [String: JSONValue]

  init(_ arguments: JSONValue) throws(ToolFailure) {
    switch arguments {
    case .null:
      values = [:]
    case let .object(object):
      values = object
    default:
      throw ToolFailure(message: "Tool arguments must be a JSON object.")
    }
  }

  func string(_ key: String) throws(ToolFailure) -> String? {
    guard let value = present(key) else { return nil }
    guard let string = value.stringValue else {
      throw ToolFailure(message: "`\(key)` must be a string.")
    }
    return string
  }

  func int(_ key: String, in range: ClosedRange<Int>, default defaultValue: Int) throws(ToolFailure) -> Int {
    guard let value = present(key) else { return defaultValue }
    guard let number = value.intValue, range.contains(number) else {
      throw ToolFailure(message: "`\(key)` must be an integer from \(range.lowerBound) to \(range.upperBound).")
    }
    return number
  }

  func bool(_ key: String, default defaultValue: Bool) throws(ToolFailure) -> Bool {
    guard let value = present(key) else { return defaultValue }
    guard case let .bool(flag) = value else {
      throw ToolFailure(message: "`\(key)` must be true or false.")
    }
    return flag
  }

  func optionalBool(_ key: String) throws(ToolFailure) -> Bool? {
    guard present(key) != nil else { return nil }
    return try bool(key, default: false)
  }

  func optionalInt(_ key: String, in range: ClosedRange<Int>) throws(ToolFailure) -> Int? {
    guard present(key) != nil else { return nil }
    return try int(key, in: range, default: range.lowerBound)
  }

  func array(_ key: String) throws(ToolFailure) -> [JSONValue]? {
    guard let value = present(key) else { return nil }
    guard let array = value.arrayValue else {
      throw ToolFailure(message: "`\(key)` must be an array.")
    }
    return array
  }

  func object(_ key: String) throws(ToolFailure) -> [String: JSONValue]? {
    guard let value = present(key) else { return nil }
    guard let object = value.objectValue else {
      throw ToolFailure(message: "`\(key)` must be an object.")
    }
    return object
  }

  func headers(_ key: String) throws(ToolFailure) -> [(String, String)]? {
    guard let entries = try array(key) else { return nil }
    var headers = [(String, String)]()
    for entry in entries {
      guard
        let pair = entry.arrayValue, pair.count == 2,
        let name = pair[0].stringValue, !name.isEmpty,
        let value = pair[1].stringValue
      else {
        throw ToolFailure(message: "`\(key)` must be a list of [name, value] string pairs.")
      }
      headers.append((name, value))
    }
    return headers
  }

  func uuid(_ key: String, describing what: String) throws(ToolFailure) -> UUID {
    guard let string = try string(key) else {
      throw ToolFailure(message: "`\(key)` is required: pass \(what).")
    }
    guard let id = UUID(uuidString: string) else {
      throw ToolFailure(message: "`\(key)` must be \(what).")
    }
    return id
  }

  func uuid(optional key: String, describing what: String) throws(ToolFailure) -> UUID? {
    guard try string(key) != nil else { return nil }
    return try uuid(key, describing: what)
  }

  func strings(_ key: String) throws(ToolFailure) -> [String]? {
    guard let values = try array(key) else { return nil }
    return try values.map { value throws(ToolFailure) in
      guard let text = value.stringValue else { throw ToolFailure(message: "`\(key)` must be a list of strings.") }
      return text
    }
  }

  func transactionID(_ key: String) throws(ToolFailure) -> UUID? {
    guard let string = try string(key) else { return nil }
    guard let id = UUID(uuidString: string) else {
      throw ToolFailure(message: "`\(key)` must be a transaction id from list_transactions or get_status.")
    }
    return id
  }

  private func present(_ key: String) -> JSONValue? {
    guard let value = values[key], !value.isNull else { return nil }
    return value
  }
}
