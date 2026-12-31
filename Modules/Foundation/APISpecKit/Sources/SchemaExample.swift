import Foundation

enum SchemaExample {
  static let maximumDepth = 32
  static let maximumValues = 5000

  static func make(_ schema: SpecValue, references: inout References) -> SpecValue {
    var walk = Walk(references: references)
    let value = walk.value(schema, open: [], depth: 0)
    references = walk.references
    return value ?? .null
  }

  private struct Walk {
    var references: References
    var remaining: Int = maximumValues

    mutating func value(_ schema: SpecValue, open: Set<String>, depth: Int) -> SpecValue? {
      guard depth < maximumDepth, remaining > 0 else { return nil }
      remaining -= 1
      var schema = schema
      var open = open
      while let reference = schema["$ref"]?.string {
        guard open.insert(reference).inserted, let target = references.target(reference) else { return nil }
        schema = target
      }
      guard schema.isObject else {
        return .null
      }

      if let example = schema["example"] {
        return example
      }
      if let example = schema["examples"]?.items.first {
        return example
      }
      if let value = schema["default"] ?? schema["const"] ?? schema["enum"]?.items.first {
        return value
      }

      if let parts = schema["allOf"]?.items, !parts.isEmpty {
        return merged(schema, parts: parts, without: "allOf", open: open, depth: depth)
      }
      for key in ["oneOf", "anyOf"] {
        guard let options = schema[key]?.items, !options.isEmpty else { continue }
        guard let option = options.first(where: { !isNull($0) }) else { return .null }
        if schema["properties"] != nil {
          return merged(schema, parts: [option], without: key, open: open, depth: depth)
        }
        return value(option, open: open, depth: depth + 1)
      }

      switch SchemaExample.type(of: schema) {
      case "object":
        var members = [SpecValue.Member]()
        for property in schema["properties"]?.members ?? [] {
          if property.value["writeOnly"] == .bool(true) {
            continue
          }
          if let value = value(property.value, open: open, depth: depth + 1) {
            members.append(.init(property.key, value))
          }
        }
        return .object(members)

      case "array":
        if let prefix = schema["prefixItems"]?.items, !prefix.isEmpty {
          return .array(prefix.compactMap { value($0, open: open, depth: depth + 1) })
        }
        guard let items = schema["items"], let item = value(items, open: open, depth: depth + 1) else { return .array([]) }
        return .array([item])

      case "string":
        return .string(SchemaExample.text(format: schema["format"]?.string))

      case "integer":
        guard let bound = SchemaExample.lowerBound(schema)?.rounded(.up) else { return .int(0) }
        return Int(exactly: bound).map(SpecValue.int) ?? .double(bound)

      case "number":
        guard let bound = SchemaExample.lowerBound(schema) else { return .int(0) }
        return Int(exactly: bound).map(SpecValue.int) ?? .double(bound)

      case "boolean":
        return .bool(true)

      default:
        return .null
      }
    }

    private mutating func merged(
      _ schema: SpecValue,
      parts: [SpecValue],
      without key: String,
      open: Set<String>,
      depth: Int,
    ) -> SpecValue? {
      var parts = parts
      if schema["properties"] != nil {
        parts.insert(.object(schema.members.filter { $0.key != key }), at: 0)
      }
      var members = [SpecValue.Member]()
      var other: SpecValue?
      for part in parts {
        guard let value = value(part, open: open, depth: depth + 1) else { continue }
        guard value.isObject else {
          other = other ?? value
          continue
        }
        for member in value.members {
          if let index = members.firstIndex(where: { $0.key == member.key }) {
            members[index] = member
          } else {
            members.append(member)
          }
        }
      }
      return members.isEmpty ? other ?? .object([]) : .object(members)
    }

    private mutating func isNull(_ schema: SpecValue) -> Bool {
      guard let schema = references.resolve(schema) else { return false }
      return schema["type"]?.string == "null" || schema["const"] == .null
    }
  }

  static func type(of schema: SpecValue) -> String? {
    if let type = schema["type"]?.string {
      return type
    }
    if let types = schema["type"]?.items.compactMap(\.string), !types.isEmpty {
      return types.first { $0 != "null" } ?? "null"
    }
    if schema["properties"] != nil || schema["additionalProperties"] != nil {
      return "object"
    }
    if schema["items"] != nil || schema["prefixItems"] != nil {
      return "array"
    }
    return nil
  }

  private static func lowerBound(_ schema: SpecValue) -> Double? {
    if let minimum = double(schema["minimum"]), minimum > 0 {
      return schema["exclusiveMinimum"] == .bool(true) ? minimum + 1 : minimum
    }
    if let exclusive = double(schema["exclusiveMinimum"]), exclusive >= 0 {
      return exclusive + 1
    }
    return nil
  }

  private static func double(_ value: SpecValue?) -> Double? {
    switch value {
    case let .int(int): Double(int)
    case let .double(double): double.isFinite ? double : nil
    default: nil
    }
  }

  private static func text(format: String?) -> String {
    switch format {
    case "date-time": "2024-01-01T00:00:00Z"
    case "date": "2024-01-01"
    case "time": "00:00:00Z"
    case "uuid": "00000000-0000-0000-0000-000000000000"
    case "email": "user@example.com"
    case "uri",
         "url",
         "iri": "https://example.com"
    case "hostname": "example.com"
    case "ipv4": "192.0.2.1"
    case "ipv6": "2001:db8::1"
    case "byte",
         "binary": ""
    default: "string"
    }
  }
}
