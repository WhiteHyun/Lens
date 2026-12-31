import Foundation

public enum RewriteActionType: String, Codable, Sendable, CaseIterable, Identifiable {
  case addHeader
  case removeHeader
  case modifyHeader
  case replaceBody
  case modifyBody
  case modifyURL
  case setStatusCode

  public var id: String {
    rawValue
  }
}

public enum RewritePhase: String, Codable, Sendable, CaseIterable, Identifiable {
  case request
  case response

  public var id: String {
    rawValue
  }
}

public struct RewriteAction: Identifiable, Codable, Sendable, Equatable {
  public let id: UUID
  public var type: RewriteActionType
  public var phase: RewritePhase

  public var headerName: String
  public var headerValue: String

  public var bodyContent: String

  public var findPattern: String
  public var replaceString: String

  public var statusCode: UInt

  public var useRegex: Bool

  public var isActionable: Bool {
    switch type {
    case .addHeader, .removeHeader, .modifyHeader:
      !headerName.isEmpty
    case .replaceBody:
      true
    case .modifyBody:
      !findPattern.isEmpty
    case .modifyURL:
      phase == .request && !findPattern.isEmpty
    case .setStatusCode:
      phase == .response && (100 ... 599).contains(Int(statusCode))
    }
  }

  public init(
    id: UUID = UUID(),
    type: RewriteActionType = .addHeader,
    phase: RewritePhase = .request,
    headerName: String = "",
    headerValue: String = "",
    bodyContent: String = "",
    findPattern: String = "",
    replaceString: String = "",
    statusCode: UInt = 200,
    useRegex: Bool = false,
  ) {
    self.id = id
    self.type = type
    self.phase = phase
    self.headerName = headerName
    self.headerValue = headerValue
    self.bodyContent = bodyContent
    self.findPattern = findPattern
    self.replaceString = replaceString
    self.statusCode = statusCode
    self.useRegex = useRegex
  }
}
