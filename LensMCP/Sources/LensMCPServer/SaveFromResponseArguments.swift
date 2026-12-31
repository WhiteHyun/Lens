import Foundation
import LensMCPProtocol

extension ToolArguments {
  func saveFromResponse(
    _ key: String,
    keeping existing: [SaveFromResponseRule],
  ) throws(ToolFailure) -> [SaveFromResponseRule]? {
    guard let entries = try array(key) else { return nil }
    let sources = SaveFromResponseRule.Source.allCases.map(\.rawValue).joined(separator: ", ")
    var unused = existing
    var rules = [SaveFromResponseRule]()
    for (index, entry) in entries.enumerated() {
      let place = "`\(key)[\(index)]`"
      guard let fields = entry.objectValue else {
        throw ToolFailure(message: "\(place) must be an object with variable, source and expression.")
      }
      func text(_ name: String) throws(ToolFailure) -> String {
        guard let value = fields[name], value != .null else {
          throw ToolFailure(message: "\(place) needs `\(name)`.")
        }
        guard let string = value.stringValue else {
          throw ToolFailure(message: "\(place): `\(name)` must be a string.")
        }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
          throw ToolFailure(message: "\(place) needs `\(name)`.")
        }
        return trimmed
      }
      let variable = try text("variable")
      let sourceName = try text("source")
      guard let source = SaveFromResponseRule.Source(rawValue: sourceName) else {
        throw ToolFailure(message: "\(place): `source` must be one of \(sources).")
      }
      let expression = try text("expression")
      let same = unused.firstIndex {
        $0.variable == variable && $0.source == source && $0.expression == expression
      }
      let id = same.map { unused.remove(at: $0).id } ?? UUID()
      rules.append(SaveFromResponseRule(id: id, variable: variable, source: source, expression: expression))
    }
    return rules
  }
}

extension MCPToolbox {
  static func json(_ rules: [SaveFromResponseRule]) -> JSONValue {
    .array(rules.map { rule in
      [
        "variable": .string(rule.variable),
        "source": .string(rule.source.rawValue),
        "expression": .string(rule.expression),
      ]
    })
  }
}
