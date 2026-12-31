import Foundation
import ProxyEngine

struct RedactedTransaction: FilterableTransaction {
  let base: TransactionSnapshot
  let redactor: Redactor

  var urlText: String {
    redactor.url(base.url)
  }

  var responseHeaders: [(String, String)]? {
    base.responseHeaders.map(redacted)
  }

  var searchSubject: TrafficSearchSubject {
    TrafficSearchSubject(
      requestHeaders: redacted(base.requestHeaders),
      requestBody: base.requestBody,
      responseHeaders: base.responseHeaders.map(redacted),
      responseBody: base.responseBody,
      modifiedResponseHeaders: (base.modifiedResponse?.headers).map(redacted),
      modifiedResponseBody: base.modifiedResponse?.body,
    )
  }

  private func redacted(_ headers: [(String, String)]) -> [(String, String)] {
    headers.map { name, value in (name, redactor.headerValue(name: name, value: value)) }
  }

  var method: String {
    base.method
  }

  var statusCode: Int? {
    base.statusCode
  }

  var host: String {
    base.host
  }

  var url: URL {
    base.url
  }

  var requestSize: Int {
    base.requestSize
  }

  var responseSize: Int? {
    base.responseSize
  }

  var startTime: Date {
    base.startTime
  }

  var completionTime: Date? {
    base.completionTime
  }

  var isWebSocket: Bool {
    base.isWebSocket
  }

  var isHTTPS: Bool {
    base.isHTTPS
  }

  var isSentByLens: Bool {
    base.isSentByLens
  }

  var isDuplicate: Bool {
    base.isDuplicate
  }

  var isNPlusOne: Bool {
    base.isNPlusOne
  }
}
