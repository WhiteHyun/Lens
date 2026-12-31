import Foundation

public nonisolated enum JSONNode: Identifiable {
  case object(id: String, children: [(key: String, value: Self)])
  case array(id: String, elements: [Self])
  case string(id: String, value: String)
  case number(id: String, value: NSNumber)
  case bool(id: String, value: Bool)
  case null(id: String)

  public var id: String {
    switch self {
    case let .object(id, _): id
    case let .array(id, _): id
    case let .string(id, _): id
    case let .number(id, _): id
    case let .bool(id, _): id
    case let .null(id): id
    }
  }

  public static func parse(_ data: Data) -> Self? {
    guard let json = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else {
      return nil
    }
    return fromAny(json, path: "$")
  }

  private static func fromAny(_ value: Any, path: String) -> Self {
    switch value {
    case let dict as NSDictionary:
      let children: [(key: String, value: Self)] = dict.allKeys.compactMap { rawKey in
        guard let key = rawKey as? String, let val = dict[key] else { return nil }
        return (key: key, value: fromAny(val, path: "\(path).\(key)"))
      }
      return .object(id: path, children: children)

    case let arr as [Any]:
      let elements = arr.enumerated().map { index, element in
        fromAny(element, path: "\(path)[\(index)]")
      }
      return .array(id: path, elements: elements)

    case let str as String:
      return .string(id: path, value: str)

    case let num as NSNumber:
      if num === kCFBooleanTrue || num === kCFBooleanFalse {
        return .bool(id: path, value: num.boolValue)
      }
      return .number(id: path, value: num)

    case is NSNull:
      return .null(id: path)

    default:
      return .string(id: path, value: String(describing: value))
    }
  }
}
