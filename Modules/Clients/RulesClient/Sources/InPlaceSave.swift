import Foundation

public struct InPlaceSave<Draft: Equatable & Sendable>: Equatable, Sendable {
  public var sent: Draft?
  public var next: Draft?
  public var savedCount = 0
  public var blockedCount = 0

  public init() {
  }

  public var isUnderWay: Bool {
    sent != nil
  }

  public func covers(_ draft: @autoclosure () -> Draft) -> Bool {
    guard let newest = next ?? sent else { return false }
    return newest == draft()
  }

  public mutating func begin(_ draft: Draft, isUnsaved: Bool) -> Bool {
    if let sent {
      next = draft == sent ? nil : draft
      return false
    }
    guard isUnsaved else {
      savedCount += 1
      return false
    }
    sent = draft
    return true
  }

  public mutating func end(succeeded: Bool) -> Draft? {
    let saved = succeeded ? sent : nil
    sent = succeeded ? next : nil
    next = nil
    return saved
  }
}
