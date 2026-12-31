import Foundation

public enum JSONPrettyPrinter {
  public static func prettyPrint(_ data: Data) -> String? {
    let numbers = JSONNumberSpelling()
    guard
      let jsonObject = try? JSONSerialization.jsonObject(with: numbers.protecting(data)),
      let prettyData = try? JSONSerialization.data(
        withJSONObject: jsonObject,
        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes],
      )
    else { return nil }
    return String(data: numbers.restoring(prettyData), encoding: .utf8)
  }
}
