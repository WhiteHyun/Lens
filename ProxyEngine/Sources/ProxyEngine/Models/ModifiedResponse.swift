import Foundation

public struct ModifiedResponse: Sendable {
  public let statusCode: Int
  public let statusMessage: String?
  public let headers: [(String, String)]
  public var body: Data?

  public init(statusCode: Int, statusMessage: String?, headers: [(String, String)], body: Data?) {
    self.statusCode = statusCode
    self.statusMessage = statusMessage
    self.headers = headers
    self.body = body
  }
}
