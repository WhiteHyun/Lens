import Foundation

public struct AppVersion: Hashable, Sendable {
  private let components: [Int]

  public init(_ major: Int, _ minor: Int, _ patch: Int = 0) {
    self.init(components: [major, minor, patch])
  }

  public init?(_ string: String) {
    let parts = string.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
    var numbers = [Int]()
    for part in parts {
      guard !part.isEmpty, part.allSatisfy(\.isASCIIDigit), let number = Int(part) else { return nil }
      numbers.append(number)
    }
    self.init(components: numbers)
  }

  private init(components: [Int]) {
    var trimmed = components
    while trimmed.last == 0 {
      trimmed.removeLast()
    }
    self.components = trimmed
  }

  public var displayString: String {
    var shown = components
    while shown.count < 2 {
      shown.append(0)
    }
    return shown.map(String.init).joined(separator: ".")
  }
}

extension AppVersion: Comparable {
  public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
    for index in 0 ..< max(lhs.components.count, rhs.components.count) {
      let left = index < lhs.components.count ? lhs.components[index] : 0
      let right = index < rhs.components.count ? rhs.components[index] : 0
      if left != right {
        return left < right
      }
    }
    return false
  }
}

extension AppVersion: CustomStringConvertible {
  public var description: String {
    displayString
  }
}

extension Character {
  fileprivate var isASCIIDigit: Bool {
    isASCII && isNumber
  }
}
