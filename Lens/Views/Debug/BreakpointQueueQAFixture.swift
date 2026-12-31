#if DEBUG
import Foundation
import LensCoreKit
import NIOCore
import NIOPosix
import ProxyEngine
import zlib

@MainActor
enum BreakpointQueueQAFixture {
  private struct Held {
    var phase: BreakpointPhase = .request
    var method = "GET"
    let url: String
    var headers: [(String, String)] = []
    var body: Data?
  }

  private static let all: [Held] = [
    Held(
      url: "https://api.example.com/search?q=1%2B1&flag&tag=a&tag=b",
      headers: [("Host", "api.example.com"), ("Accept", "*/*"), ("Authorization", "Basic /////w==")],
    ),
    Held(
      method: "POST",
      url: "https://api.example.com/v1/orders?dry-run",
      headers: [("Host", "api.example.com"), ("Content-Type", "application/json")],
      body: Data(#"{"productId":"demo-001","quantity":2,"note":"leave at the door"}"#.utf8),
    ),
    Held(
      phase: .response,
      url: "https://shop.example.com/cart/items",
      headers: [("Content-Type", "application/json"), ("Cache-Control", "no-store")],
      body: Data(#"{"items":[{"id":"demo-001","quantity":2}],"total":25}"#.utf8),
    ),
    Held(
      method: "DELETE",
      url: "https://shop.example.com/cart/items/demo-001",
      headers: [("Host", "shop.example.com"), ("Authorization", "Bearer demo")],
    ),
    compressed,
    Held(
      phase: .response,
      url: "https://shop.example.com/receipt",
      headers: [("Content-Type", "text/html; charset=euc-kr"), ("Cache-Control", "no-store")],
      body: "<h1>주문이 완료되었습니다</h1>".data(using: HTTPCharset.encoding(forContentTypeHeader: "text/html; charset=euc-kr")),
    ),
    Held(
      phase: .response,
      url: "https://shop.example.com/images/demo-001.png",
      headers: [("Content-Type", "image/png"), ("Cache-Control", "max-age=86400")],
      body: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 0, count: 24000),
    ),
    Held(
      method: "POST",
      url: "https://api.example.com/v1/events",
      headers: [
        ("Host", "api.example.com"),
        ("Content-Type", "application/json"),
        ("Content-Encoding", "gzip"),
        ("Digest", "SHA-256=ZGVtbyBkaWdlc3Q="),
      ],
      body: gzip(Data(#"{"event":"checkout","step":3,"items":["demo-001","demo-002"]}"#.utf8)),
    ),
  ]

  private static var compressed: Held {
    let megabytes = ProcessInfo.processInfo.environment["LENS_BREAKPOINT_QUEUE_QA_MB"].flatMap(Int.init)
    let items = (1 ... (megabytes.map { $0 * 16000 } ?? 2)).map { number in
      #"{"id":"demo-\#(number)","name":"Paper lamp","quantity":\#(number % 7 + 1),"price":12.5}"#
    }
    let body = gzip(Data(#"{"order":1042,"status":"shipped","items":[\#(items.joined(separator: ","))]}"#.utf8))
    return Held(
      phase: .response,
      url: "https://shop.example.com/orders/1042",
      headers: [
        ("Content-Type", "application/json"),
        ("Content-Encoding", "gzip"),
        ("Content-Length", "\(body.count)"),
        ("Cache-Control", "no-store"),
      ],
      body: body,
    )
  }

  private static func gzip(_ data: Data) -> Data {
    guard let deflated = try? (data as NSData).compressed(using: .zlib) as Data else { return data }
    var file = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF]) + deflated
    let checksum = data.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
    for number in [UInt32(checksum), UInt32(data.count)] {
      withUnsafeBytes(of: number.littleEndian) { file.append(contentsOf: $0) }
    }
    return file
  }

  static func holdIfRequested(in appState: AppState) {
    let environment = ProcessInfo.processInfo.environment
    guard
      Bundle.main.bundleIdentifier == "com.whitehyun.Lens.IntroQA",
      let count = environment["LENS_BREAKPOINT_QUEUE_QA"].flatMap(Int.init), count > 0
    else { return }
    BreakpointDockIcon.shared.start(appState)
    let delay = environment["LENS_BREAKPOINT_QUEUE_QA_DELAY"].flatMap(Double.init) ?? 0
    let first = max(environment["LENS_BREAKPOINT_QUEUE_QA_FIRST"].flatMap(Int.init) ?? 1, 1) - 1
    let engine = appState.coordinator.breakpointEngine
    Task {
      try? await Task.sleep(for: .seconds(delay))
      for index in 0 ..< count {
        hold(all[(first + index) % all.count], number: first + index + 1, in: engine)
      }
    }
  }

  private static func hold(_ held: Held, number: Int, in engine: BreakpointEngine) {
    let answer = engine.publishInterception(
      interceptionId: UUID(),
      transactionId: UUID(),
      phase: held.phase,
      rule: BreakpointRule(name: "Pause example.com"),
      method: held.method,
      url: held.url,
      headers: held.headers,
      body: held.body,
      statusCode: held.phase == .response ? 200 : nil,
      statusMessage: held.phase == .response ? "OK" : nil,
      eventLoop: MultiThreadedEventLoopGroup.singleton.next(),
    )
    let line = "\(held.method) \(held.url) \(held.headers)"
    let body = held.body
    answer.whenComplete { result in
      // swiftlint:disable:next no_direct_standard_out_logs
      print("state: breakpoint \(number)", outcome(result, held: line, body: body))
    }
  }

  private nonisolated static func outcome(
    _ result: Result<BreakpointResolution, any Error>,
    held: String,
    body: Data?,
  ) -> String {
    switch result {
    case let .success(sent):
      let line = "\(sent.method) \(sent.url) \(sent.headers)"
      guard line != held || sent.body != body else { return "sent as held" }
      let text = sent.body.flatMap { String(data: $0, encoding: .utf8) } ?? "<\(sent.body?.count ?? 0) bytes>"
      return "sent \(line) \(text.prefix(500))"

    case let .failure(error):
      return "\(error)"
    }
  }
}
#endif
