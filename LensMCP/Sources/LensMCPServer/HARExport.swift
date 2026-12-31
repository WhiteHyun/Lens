import Foundation
import LensMCPProtocol
import ProxyEngine

public enum HARExport {
  public static let fileExtension = "har"

  public static func encoded(
    _ transactions: [TransactionSnapshot],
    creatorVersion: String,
    bodyLimit: Int? = nil,
    redaction: RedactionPolicy = .init(isEnabled: false, extraHeaderNames: []),
  ) -> Data {
    let writer = Writer(bodyLimit: bodyLimit, redactor: Redactor(policy: redaction))
    let log: JSONValue = [
      "log": [
        "version": "1.2",
        "creator": ["name": "Lens", "version": .string(creatorVersion)],
        "entries": .array(transactions.map(writer.entry)),
      ]
    ]
    return Data(log.encoded().utf8)
  }

  private struct Writer {
    let bodyLimit: Int?
    let redactor: Redactor

    func entry(_ transaction: TransactionSnapshot) -> JSONValue {
      let sent = transaction.requestSentTime ?? transaction.startTime
      let wait = transaction.firstByteTime.map { milliseconds($0.timeIntervalSince(sent)) } ?? 0
      var receive = 0.0
      if let firstByte = transaction.firstByteTime, let completion = transaction.completionTime {
        receive = milliseconds(completion.timeIntervalSince(firstByte))
      }
      return [
        "startedDateTime": .string(MCPToolbox.timestamp(transaction.startTime)),
        "time": .double(transaction.duration.map(milliseconds) ?? 0),
        "request": request(transaction),
        "response": response(transaction),
        "cache": [:],
        "timings": [
          "blocked": -1,
          "dns": -1,
          "connect": -1,
          "ssl": -1,
          "send": .double(milliseconds(sent.timeIntervalSince(transaction.startTime))),
          "wait": .double(wait),
          "receive": .double(receive),
        ],
      ]
    }

    private func request(_ transaction: TransactionSnapshot) -> JSONValue {
      let url = redactor.url(transaction.url)
      var request: [String: JSONValue] = [
        "method": .string(transaction.method),
        "url": .string(url),
        "httpVersion": "HTTP/1.1",
        "cookies": [],
        "headers": headers(transaction.requestHeaders),
        "queryString": .array((URLComponents(string: url)?.queryItems ?? []).map {
          ["name": .string($0.name), "value": .string($0.value ?? "")]
        }),
        "headersSize": -1,
        "bodySize": .integer(transaction.requestBody?.count ?? 0),
      ]
      if let body = transaction.requestBody, !body.isEmpty {
        var postData = content(body, headers: transaction.requestHeaders)
        if postData["encoding"] != nil {
          postData = [
            "mimeType": postData["mimeType"] ?? "",
            "text": "",
            "comment": .string("Binary body (\(body.count) bytes) left out"),
          ]
        }
        postData["size"] = nil
        request["postData"] = .object(postData)
      }
      return .object(request)
    }

    private func response(_ transaction: TransactionSnapshot) -> JSONValue {
      let modified = transaction.modifiedResponse
      guard let status = modified?.statusCode ?? transaction.statusCode else {
        return [
          "status": 0,
          "statusText": "",
          "httpVersion": "",
          "cookies": [],
          "headers": [],
          "content": ["size": 0, "mimeType": ""],
          "redirectURL": "",
          "headersSize": -1,
          "bodySize": -1,
          "comment": .string("No response (\(transaction.connectionState.rawValue))"),
        ]
      }
      let headerList = modified?.headers ?? transaction.responseHeaders ?? []
      let body = modified.map(\.body) ?? transaction.responseBody
      var response: [String: JSONValue] = [
        "status": .integer(status),
        "statusText": .string((modified != nil ? modified?.statusMessage : transaction.statusMessage) ?? ""),
        "httpVersion": "HTTP/1.1",
        "cookies": [],
        "headers": headers(headerList),
        "content": .object(body.map { content($0, headers: headerList) } ?? ["size": 0, "mimeType": .string(mime(headerList))]),
        "redirectURL": .string(HTTPBodyText.header("location", in: headerList) ?? ""),
        "headersSize": -1,
        "bodySize": .integer(body?.count ?? 0),
      ]
      if modified != nil {
        response["comment"] = "Response from a Lens rule (Map Local or Rewrite), as the client received it"
      }
      return .object(response)
    }

    private func headers(_ headers: [(String, String)]) -> JSONValue {
      .array(headers.map { name, value in
        ["name": .string(name), "value": .string(redactor.headerValue(name: name, value: value))]
      })
    }

    private func content(_ body: Data, headers: [(String, String)]) -> [String: JSONValue] {
      let decoded = HTTPBodyDecoder.inspect(
        bodyData: body,
        contentType: .unknown,
        contentTypeHeader: HTTPBodyText.header("content-type", in: headers),
        contentEncodingHeader: HTTPBodyText.header("content-encoding", in: headers),
      )
      let data = decoded?.renderableData ?? body
      var content: [String: JSONValue] = ["size": .integer(data.count), "mimeType": .string(mime(headers))]
      let limit = bodyLimit ?? data.count
      if
        decoded.map({ HTTPBodyText.isTextual($0.contentType) }) == true,
        let text = HTTPCharset.decodedString(
          data.prefix(limit),
          contentTypeHeader: HTTPBodyText.header("content-type", in: headers),
        ) {
        content["text"] = .string(text)
        if data.count > limit {
          content["comment"] = .string("Cut by Lens to the first \(limit) of \(data.count) bytes")
        }
      } else if data.count <= limit {
        content["text"] = .string(data.base64EncodedString())
        content["encoding"] = "base64"
      } else {
        content["comment"] = .string("Binary body (\(data.count) bytes) left out: over Lens's \(limit)-byte limit")
      }
      return content
    }

    private func mime(_ headers: [(String, String)]) -> String {
      HTTPBodyText.header("content-type", in: headers) ?? ""
    }

    private func milliseconds(_ seconds: TimeInterval) -> Double {
      (max(seconds, 0) * 1_000_000).rounded() / 1000
    }
  }
}

extension MCPToolbox {
  func exportHAR(_ arguments: ToolArguments, in snapshot: TrafficSnapshot, sessionID: UUID?) throws(ToolFailure)
    -> ToolResult {
    let limit = try arguments.int("max_body_bytes", in: 1 ... 524_288, default: 16384)
    let data = HARExport.encoded(
      snapshot.transactions,
      creatorVersion: snapshot.status.appVersion,
      bodyLimit: limit,
      redaction: snapshot.redaction,
    )
    let summary: JSONValue = [
      "source": sessionID.map { .string("session \($0.uuidString)") } ?? "live capture",
      "entries": .integer(snapshot.transactions.count),
      "max_body_bytes": .integer(limit),
      "redacted": .bool(snapshot.redaction.isEnabled),
      "file_extension": .string(HARExport.fileExtension),
    ]
    return ToolResult(texts: [summary.encoded(), String(decoding: data, as: UTF8.self)])
  }
}
