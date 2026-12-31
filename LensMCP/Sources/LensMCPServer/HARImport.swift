import Foundation
import ProxyEngine

public enum HARImport {
  public struct Result: Sendable {
    public var transactions: [TransactionSnapshot]
    public var skippedCount: Int
    public var creator: String?
  }

  public enum Failure: Error, Equatable, LocalizedError {
    case notHAR
    case noEntries

    public var errorDescription: String? {
      switch self {
      case .notHAR: "The file isn't a HAR file."
      case .noEntries: "The HAR file has no requests Lens can read."
      }
    }
  }

  public static func decode(_ data: Data) throws(Failure) -> Result {
    let file: HARFile
    do {
      file = try JSONDecoder().decode(HARFile.self, from: data)
    } catch {
      throw .notHAR
    }
    let dates = DateParser()
    var transactions = [TransactionSnapshot]()
    var skipped = 0
    for entry in file.log.entries {
      guard let entry = entry.value, let transaction = transaction(entry, dates: dates) else {
        skipped += 1
        continue
      }
      transactions.append(transaction)
    }
    guard !transactions.isEmpty else { throw .noEntries }
    transactions = transactions.enumerated()
      .sorted { ($0.element.startTime, $0.offset) < ($1.element.startTime, $1.offset) }
      .enumerated()
      .map { position, item in
        var transaction = item.element
        transaction.sequenceNumber = position + 1
        return transaction
      }
    let creator = file.log.creator
      .map { [$0.name, $0.version].compactMap(\.self).joined(separator: " ") }
      .flatMap { $0.isEmpty ? nil : $0 }
    return Result(transactions: transactions, skippedCount: skipped, creator: creator)
  }

  private static func transaction(_ entry: Entry, dates: DateParser) -> TransactionSnapshot? {
    guard
      let url = URL(string: entry.request.url),
      let host = url.host(),
      let start = dates.date(entry.startedDateTime)
    else { return nil }

    let requestHeaders = headers(entry.request.headers)
    let requestBody = entry.request.postData.flatMap { body(text: $0.text, encoding: $0.encoding) }
    let timings = entry.timings
    let sent = start.addingTimeInterval(seconds([timings?.blocked, timings?.dns, timings?.connect, timings?.send]))

    var snapshot = TransactionSnapshot(
      id: UUID(),
      sequenceNumber: 0,
      startTime: start,
      method: entry.request.method,
      url: url,
      host: host,
      requestHeaders: requestHeaders,
      requestBody: requestBody,
      requestSize: requestBody?.count ?? max(entry.request.bodySize ?? 0, 0),
      requestSentTime: sent,
      isHTTPS: url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "wss",
      connectionState: .failed,
    )

    guard let response = entry.response, response.status > 0 else { return snapshot }
    let responseHeaders = headers(response.headers)
    let responseBody = response.content.flatMap { body(text: $0.text, encoding: $0.encoding) }
    let firstByte = sent.addingTimeInterval(seconds([timings?.wait]))
    let completion: Date =
      if let receive = timings?.receive, receive >= 0 {
        firstByte.addingTimeInterval(receive / 1000)
      } else {
        start.addingTimeInterval(max(entry.time ?? 0, 0) / 1000)
      }
    snapshot.statusCode = response.status
    snapshot.statusMessage = response.statusText.flatMap { $0.isEmpty ? nil : $0 }
    snapshot.responseHeaders = responseHeaders
    snapshot.responseBody = responseBody
    snapshot.responseSize = responseBody?.count ?? max(response.content?.size ?? 0, 0)
    snapshot.firstByteTime = firstByte
    snapshot.completionTime = max(completion, firstByte)
    snapshot.connectionState = .completed
    snapshot.contentType = ContentType(from: responseHeaders.first { $0.0.lowercased() == "content-type" }?.1)
    return snapshot
  }

  private static func headers(_ headers: [Header]?) -> [(String, String)] {
    (headers ?? [])
      .filter { $0.name.lowercased() != "content-encoding" && !$0.name.hasPrefix(":") }
      .map { ($0.name, $0.value) }
  }

  private static func body(text: String?, encoding: String?) -> Data? {
    guard let text, !text.isEmpty else { return nil }
    if encoding?.lowercased() == "base64" {
      return Data(base64Encoded: text, options: .ignoreUnknownCharacters)
    }
    return Data(text.utf8)
  }

  private static func seconds(_ milliseconds: [Double?]) -> TimeInterval {
    milliseconds.compactMap(\.self).filter { $0 > 0 }.reduce(0, +) / 1000
  }

  private struct DateParser {
    let fractional: ISO8601DateFormatter = .init()
    let whole: ISO8601DateFormatter = .init()

    init() {
      fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      whole.formatOptions = [.withInternetDateTime]
    }

    func date(_ text: String) -> Date? {
      fractional.date(from: text) ?? whole.date(from: text)
    }
  }

  private struct Lenient<Value: Decodable>: Decodable {
    var value: Value?

    init(from decoder: any Decoder) {
      value = try? Value(from: decoder)
    }
  }

  private struct HARFile: Decodable {
    var log: Log
  }

  private struct Log: Decodable {
    var creator: Creator?
    var entries: [Lenient<Entry>]
  }

  private struct Creator: Decodable {
    var name: String?
    var version: String?
  }

  private struct Entry: Decodable {
    var startedDateTime: String
    var time: Double?
    var request: Request
    var response: Response?
    var timings: Timings?
  }

  private struct Request: Decodable {
    var method: String
    var url: String
    var headers: [Header]?
    var postData: PostData?
    var bodySize: Int?
  }

  private struct PostData: Decodable {
    var text: String?
    var encoding: String?
  }

  private struct Response: Decodable {
    var status: Int
    var statusText: String?
    var headers: [Header]?
    var content: Content?
  }

  private struct Content: Decodable {
    var size: Int?
    var text: String?
    var encoding: String?
  }

  private struct Header: Decodable {
    var name: String
    var value: String
  }

  private struct Timings: Decodable {
    var blocked: Double?
    var dns: Double?
    var connect: Double?
    var send: Double?
    var wait: Double?
    var receive: Double?
  }
}
