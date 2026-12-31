import Foundation
import ProxyEngine

nonisolated extension RuleDevice {
  public var name: String {
    client.localizedName()
  }

  public var symbolName: String {
    client.symbolName
  }

  public var detail: String? {
    simulator?.system ?? id.address
  }

  public var fullName: String {
    [name, detail].compactMap(\.self).joined(separator: " · ")
  }
}

nonisolated extension [RuleDevice] {
  public var summary: String {
    guard let first else { return "" }
    return count == 1 ? first.name : String(localized: "\(first.name) and \(count - 1) more")
  }
}
