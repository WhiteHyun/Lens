import Foundation
import ObjectiveC
import Security

enum CodesignCheck {
  private static let expectedBundleIDs = ["com.whitehyun.Lens", "com.whitehyun.Lens.dev"]
  private static let expectedTeamID = "2ZQR76M3UH"

  static func isValid(connection: NSXPCConnection) -> Bool {
    guard let tokenData = auditTokenData(of: connection) else {
      return false
    }

    let attributes = [kSecGuestAttributeAudit: tokenData] as CFDictionary
    var code: SecCode?
    guard
      SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess,
      let guestCode = code
    else {
      return false
    }

    let identifiers = expectedBundleIDs.map { "identifier \"\($0)\"" }.joined(separator: " or ")
    let requirementString = """
      (\(identifiers)) and \
      anchor apple generic and \
      certificate leaf[subject.OU] = "\(expectedTeamID)"
      """

    var requirement: SecRequirement?
    guard
      SecRequirementCreateWithString(requirementString as CFString, [], &requirement) == errSecSuccess,
      let req = requirement
    else {
      return false
    }

    return SecCodeCheckValidity(guestCode, [], req) == errSecSuccess
  }

  private static func auditTokenData(of connection: NSXPCConnection) -> Data? {
    let selector = NSSelectorFromString("auditToken")
    guard
      connection.responds(to: selector),
      let method = class_getInstanceMethod(type(of: connection), selector)
    else {
      return nil
    }

    let imp = method_getImplementation(method)
    typealias AuditTokenIMP = @convention(c) (AnyObject, Selector) -> audit_token_t
    let fn = unsafeBitCast(imp, to: AuditTokenIMP.self)
    var token = fn(connection, selector)
    return Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
  }
}
