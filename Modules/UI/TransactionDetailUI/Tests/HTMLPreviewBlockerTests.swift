import Network
import Testing
import WebKit
@testable import TransactionDetailUI

// swiftlint:disable:next no_unchecked_sendable
private final nonisolated class RequestRecorder: @unchecked Sendable {
  private let lock: NSLock = .init()
  private var recordedPaths: [String] = []

  var paths: [String] {
    lock.withLock { recordedPaths }
  }

  func record(_ path: String) {
    lock.withLock { recordedPaths.append(path) }
  }
}

@MainActor
struct HTMLPreviewBlockerTests {
  @Test
  func `preview coordinator blocks all http subresource loads`() async throws {
    let recorder = RequestRecorder()
    let listener = try Self.startServer(recorder: recorder)
    defer { listener.cancel() }

    let port = try await Self.waitForPort(of: listener)
    let base = try #require(URL(string: "http://127.0.0.1:\(port)/"))

    let controlHTML = #"<html><body><img src="/control.png"></body></html>"#
    let control = WKWebView()
    control.loadHTMLString(controlHTML, baseURL: base)
    let controlFetched = try await Self.poll(timeout: 10) {
      recorder.paths.contains("/control.png")
    }
    #expect(controlFetched, "control web view should fetch its subresource")

    let blockedHTML = #"""
      <html><body>
        <img src="/blocked.png">
        <link rel="stylesheet" href="/blocked.css">
        <img src="http://127.0.0.1:\#(port)/blocked-absolute.png">
      </body></html>
      """#
    let coordinator = HTMLPreviewView.Coordinator()
    let webView = WKWebView()
    coordinator.load(html: blockedHTML, baseURL: base, into: webView)

    let loadStarted = try await Self.poll(timeout: 10) { webView.url != nil }
    #expect(loadStarted, "coordinator should load the HTML once the blocker is attached")
    try await Task.sleep(for: .seconds(2))

    let blockedPaths = recorder.paths.filter { $0.contains("blocked") }
    #expect(blockedPaths.isEmpty, "preview must not fetch subresources, got \(blockedPaths)")
  }

  private static func startServer(recorder: RequestRecorder) throws -> NWListener {
    let listener = try NWListener(using: .tcp, on: .any)
    listener.newConnectionHandler = { connection in
      connection.start(queue: .global())
      connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, _ in
        if
          let data,
          let request = String(data: data, encoding: .utf8),
          let requestLine = request.split(separator: "\r\n").first {
          let parts = requestLine.split(separator: " ")
          if parts.count >= 2 {
            recorder.record(String(parts[1]))
          }
        }
        let response = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(
          content: Data(response.utf8),
          completion: .contentProcessed { _ in connection.cancel() },
        )
      }
    }
    listener.start(queue: .global())
    return listener
  }

  private static func waitForPort(of listener: NWListener) async throws -> UInt16 {
    for _ in 0 ..< 200 {
      if let port = listener.port?.rawValue, port != 0 {
        return port
      }
      try await Task.sleep(for: .milliseconds(25))
    }
    Issue.record("listener never became ready")
    throw CancellationError()
  }

  private static func poll(
    timeout: TimeInterval,
    _ condition: () -> Bool,
  ) async throws -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
    while ContinuousClock.now < deadline {
      if condition() {
        return true
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    return condition()
  }
}
