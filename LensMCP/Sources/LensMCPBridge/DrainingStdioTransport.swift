import Foundation
import LensMCPProtocol
import Logging
import MCP
import System

actor DrainingStdioTransport: Transport {
  nonisolated var logger: Logger {
    stdio.logger
  }

  private let stdio: StdioTransport
  private let stream: AsyncThrowingStream<Data, Error>
  private let continuation: AsyncThrowingStream<Data, Error>.Continuation
  private var pending: [ID: Int] = [:]
  private var inputEnded = false
  private var reader: Task<Void, Never>?

  init(input: FileDescriptor = .standardInput, output: FileDescriptor = .standardOutput) {
    stdio = StdioTransport(input: input, output: output, maximumMessageLength: WireFraming.maxFrameSize)
    (stream, continuation) = AsyncThrowingStream.makeStream(of: Data.self)
  }

  func connect() async throws {
    try await stdio.connect()
    reader = Task {
      do {
        for try await data in await stdio.receive() {
          track(data)
          continuation.yield(data)
        }
        inputEnded = true
        if !pending.isEmpty {
          try await Task.sleep(for: .seconds(150))
        }
        continuation.finish()
      } catch {
        continuation.finish(throwing: error)
      }
    }
  }

  func disconnect() async {
    continuation.finish()
    reader?.cancel()
    await stdio.disconnect()
  }

  func receive() -> AsyncThrowingStream<Data, Error> {
    stream
  }

  func send(_ data: Data, options: TransportSendOptions) async throws {
    try await stdio.send(data, options: options)
    guard
      let reply = try? JSONDecoder().decode(Envelope.self, from: data),
      reply.method == nil, let id = reply.id, let count = pending[id]
    else { return }
    pending[id] = count == 1 ? nil : count - 1
    finishIfDrained()
  }

  private func track(_ data: Data) {
    guard let request = try? JSONDecoder().decode(Envelope.self, from: data), let method = request.method else { return }
    if method == "notifications/cancelled", let cancelled = request.params?.requestId {
      pending[cancelled] = nil
    } else if let id = request.id, method != "subscriptions/listen" {
      pending[id, default: 0] += 1
    }
  }

  private func finishIfDrained() {
    if inputEnded, pending.isEmpty {
      continuation.finish()
      reader?.cancel()
    }
  }

  private struct Envelope: Decodable {
    let id: ID?
    let method: String?
    let params: Cancellation?
    struct Cancellation: Decodable {
      let requestId: ID?
    }
  }
}
