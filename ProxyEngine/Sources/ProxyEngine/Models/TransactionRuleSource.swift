import Foundation

public struct TransactionRuleSource: Sendable {
  public let name: String
  public let pattern: String

  public init(_ transaction: HttpTransaction) {
    name = "\(transaction.method) \(transaction.url.path.isEmpty ? "/" : transaction.url.path)"
    let matchingURL = PatternMatcher.constructFullURL(host: transaction.host, uri: transaction.url.absoluteString)
    pattern = "^\(NSRegularExpression.escapedPattern(for: matchingURL))$"
  }
}

extension MapLocalRule {
  public init(replaying transaction: HttpTransaction) {
    let source = TransactionRuleSource(transaction)
    let headers = transaction.responseHeaders ?? []
    let contentType = headers.first { $0.0.lowercased() == "content-type" }?.1
    let encoding = headers.first { $0.0.lowercased() == "content-encoding" }?.1
    let body = HTTPBodyDecoder.inspect(
      bodyData: transaction.responseBody,
      contentType: transaction.contentType,
      contentTypeHeader: contentType,
      contentEncodingHeader: encoding,
    )?.renderableData
    let isEmptyResponse = transaction.connectionState == .completed && (transaction.responseBody?.isEmpty ?? true)
    let text = body.flatMap { String(data: $0, encoding: .utf8) } ?? (isEmptyResponse ? "" : nil)
    self.init(
      name: source.name,
      matchPattern: source.pattern,
      matchMethod: transaction.method,
      matchMode: .regex,
      responseSource: text == nil ? .localFile : .inlineBody,
      responseBody: text,
      responseContentType: contentType,
      statusCode: transaction.statusCode ?? 200,
    )
  }
}
