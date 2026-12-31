import Foundation
import Yams

public enum SpecDocument {
  static let maximumBytes = 32 * 1024 * 1024
  static let maximumValues = 2_000_000

  public static func read(_ data: Data) throws(APISpecReadError) -> SpecValue {
    guard data.count <= maximumBytes else { throw .tooLarge }
    guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
      throw .notText
    }
    return try read(text)
  }

  public static func read(_ text: String) throws(APISpecReadError) -> SpecValue {
    let node: Node?
    do {
      node = try Yams.compose(yaml: text)
    } catch {
      throw .syntax(Self.describe(error))
    }
    guard let node else { throw .notASpec }
    var budget = maximumValues
    return try value(of: node, budget: &budget)
  }

  private static func value(of node: Node, budget: inout Int) throws(APISpecReadError) -> SpecValue {
    budget -= 1
    guard budget > 0 else { throw .tooLarge }
    switch node {
    case let .scalar(scalar):
      return self.scalar(scalar)

    case let .sequence(sequence):
      var items = [SpecValue]()
      items.reserveCapacity(sequence.count)
      for item in sequence {
        try items.append(value(of: item, budget: &budget))
      }
      return .array(items)

    case let .mapping(mapping):
      var members = [SpecValue.Member]()
      var merged = [SpecValue.Member]()
      members.reserveCapacity(mapping.count)
      for (key, item) in mapping {
        let value = try value(of: item, budget: &budget)
        if case let .scalar(scalar) = key, scalar.style == .plain, scalar.string == "<<" {
          switch value {
          case .object: merged += value.members
          case .array: merged += value.items.flatMap(\.members)
          default: break
          }
          continue
        }
        guard case let .scalar(scalar) = key else { continue }
        if let index = members.firstIndex(where: { $0.key == scalar.string }) {
          members[index].value = value
        } else {
          members.append(.init(scalar.string, value))
        }
      }
      for member in merged where !members.contains(where: { $0.key == member.key }) {
        members.append(member)
      }
      return .object(members)

    case .alias:
      return .null
    }
  }

  private static func scalar(_ scalar: Node.Scalar) -> SpecValue {
    let text = scalar.string
    guard scalar.style == .plain || scalar.style == .any else { return .string(text) }
    if scalar.tag.rawValue == Tag.Name.str.rawValue {
      return .string(text)
    }
    switch text {
    case "",
         "~",
         "null",
         "Null",
         "NULL":
      return .null

    case "true",
         "True",
         "TRUE":
      return .bool(true)

    case "false",
         "False",
         "FALSE":
      return .bool(false)

    case ".nan",
         ".NaN",
         ".NAN":
      return .double(.nan)

    case ".inf",
         ".Inf",
         ".INF",
         "+.inf",
         "+.Inf",
         "+.INF":
      return .double(.infinity)

    case "-.inf",
         "-.Inf",
         "-.INF":
      return .double(-.infinity)

    default:
      break
    }
    guard let first = text.unicodeScalars.first, first == "-" || first == "+" || first == "." || ("0" ... "9").contains(first)
    else { return .string(text) }
    if text.wholeMatch(of: #/[-+]?[0-9]+/#) != nil {
      return Int(text).map(SpecValue.int) ?? Double(text).map(SpecValue.double) ?? .string(text)
    }
    if text.wholeMatch(of: #/[-+]?(\.[0-9]+|[0-9]+(\.[0-9]*)?)([eE][-+]?[0-9]+)?/#) != nil, let double = Double(text) {
      return .double(double)
    }
    return .string(text)
  }

  private static func describe(_ error: any Error) -> String {
    guard let error = error as? YamlError else { return error.localizedDescription }
    switch error {
    case let .scanner(_, problem, mark, _),
         let .parser(_, problem, mark, _),
         let .composer(_, problem, mark, _):
      return "line \(mark.line): \(problem)"

    case let .reader(problem, _, _, _):
      return problem

    default:
      return String(describing: error)
    }
  }
}
