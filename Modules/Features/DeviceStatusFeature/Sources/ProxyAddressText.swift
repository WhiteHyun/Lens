import Foundation

public struct ProxyAddressText: Equatable, Sendable {
  public let address: String
  public let shownHost: String
  public let host: String
  public let port: String

  public init?(address: String) {
    guard let colon = address.lastIndex(of: ":") else { return nil }
    let shownHost = address[..<colon]
    var host = shownHost
    let port = address[address.index(after: colon)...]
    let isBracketed = host.hasPrefix("[") && host.hasSuffix("]")
    if isBracketed {
      host = host.dropFirst().dropLast()
    }
    guard !host.isEmpty, !port.isEmpty, isBracketed || !host.contains(":") else { return nil }
    guard port.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
    self.address = address
    self.shownHost = String(shownHost)
    self.host = String(host)
    self.port = String(port)
  }

  public var shellExport: String {
    let urlHost = host.contains(":") ? "[\(host.replacingOccurrences(of: "%", with: "%25"))]" : host
    let url = "http://\(urlHost):\(port)"
    return "export http_proxy=\(url) https_proxy=\(url)"
  }
}
