import Foundation

enum AddressScheme {
  static func completed(_ address: String) -> String? {
    let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
    let authority = String(typed.prefix { !"/?#".contains($0) })
    guard !authority.hasPrefix("{{"), let scheme = scheme(of: authority) else { return nil }
    return "\(scheme)://\(typed)"
  }

  private static func scheme(of authority: String) -> String? {
    if authority.wholeMatch(of: /\[[0-9A-Fa-f:.]+\](:([0-9]{1,5}|\{\{[^{}]+\}\}))?/) != nil {
      return "http"
    }
    guard
      let match = authority.wholeMatch(
        of: /(?<host>(?:[\p{L}\p{N}_-]|\{\{[^{}]+\}\})+(?:\.(?:[\p{L}\p{N}_-]|\{\{[^{}]+\}\})+)*)(?<port>:(?:[0-9]{1,5}|\{\{[^{}]+\}\}))?/
      )
    else { return nil }
    let host = match.host.lowercased()
    if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || isIPv4(host) {
      return "http"
    }
    let labels = host.split(separator: ".")
    let endsInNumber = labels.last?.allSatisfy(\.isNumber) ?? true
    return !endsInNumber && (labels.count > 1 || match.port != nil) ? "https" : nil
  }

  private static func isIPv4(_ host: String) -> Bool {
    let parts = host.split(separator: ".", omittingEmptySubsequences: false)
    return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
  }
}
