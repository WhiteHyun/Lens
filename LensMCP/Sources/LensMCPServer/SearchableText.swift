import Foundation
import ProxyEngine

enum SearchableText {
  static func matches(_ needle: String, in transaction: TransactionSnapshot, redactor: Redactor) -> [String] {
    func has(_ text: String) -> Bool {
      text.range(of: needle, options: .caseInsensitive) != nil
    }

    var names = has(redactor.url(transaction.url)) ? ["url"] : []
    let headers = transaction.requestHeaders.map { ("request_header", $0, $1) }
      + (transaction.responseHeaders ?? []).map { ("response_header", $0, $1) }
    names += headers
      .filter { has("\($1): \(redactor.headerValue(name: $1, value: $2))") }
      .map { side, name, _ in "\(side):\(name)" }
    let bodies: [(String, Data?, [(String, String)])] = [
      ("request_body", transaction.requestBody, transaction.requestHeaders),
      ("response_body", transaction.responseBody, transaction.responseHeaders ?? []),
      ("modified_response_body", transaction.modifiedResponse?.body, transaction.modifiedResponse?.headers ?? []),
    ]
    names += bodies
      .filter { _, body, headers in SearchableBody(body, headers: headers)?.contains(needle) == true }
      .map(\.0)
    return names
  }
}
