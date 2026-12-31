import Foundation
import Security

public struct PeerSignature: Sendable {
  public let requirement: String

  public init(requirement: String) {
    self.requirement = requirement
  }

  public static func lens(bundleID: String, teamID: String) -> Self {
    Self(requirement: """
      anchor apple generic and identifier "\(bundleID)" and certificate leaf[subject.OU] = "\(teamID)"
      """)
  }

  public func isSatisfied(byPeerOf fd: Int32) -> Bool {
    var token = audit_token_t()
    var length = socklen_t(MemoryLayout<audit_token_t>.size)
    guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else { return false }
    let tokenData = withUnsafeBytes(of: &token) { Data($0) }
    let attributes = [kSecGuestAttributeAudit: tokenData] as CFDictionary
    var code: SecCode?
    guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return false }
    var compiled: SecRequirement?
    guard
      SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess,
      let compiled
    else { return false }
    return SecCodeCheckValidity(code, [], compiled) == errSecSuccess
  }
}
