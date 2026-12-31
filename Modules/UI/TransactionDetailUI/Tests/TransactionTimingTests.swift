import Foundation
import Testing
@testable import ProxyEngine
@testable import TransactionDetailUI

@MainActor
struct TransactionTimingTests {
  @Test
  func `an imported call has the three parts, one after another`() throws {
    let transaction = try makeTimedTransaction(requestSentOffset: 0.05, firstByteOffset: 0.45, completionOffset: 0.55)
    let timing = TransactionTiming(transaction: transaction)

    #expect(timing.phases.map(\.kind) == [.requestSent, .waitingTTFB, .contentDownload])
    #expect(timing.phases.map { milliseconds($0.start) } == [0, 50, 450])
    #expect(timing.phases.map { milliseconds($0.end) } == [50, 450, 550])
    #expect(timing.phases.map { milliseconds($0.duration) } == [50, 400, 100])
    #expect(timing.ttfb.map(milliseconds) == 400)
    #expect(timing.total.map(milliseconds) == 550)
    #expect(!timing.waitingIncludesConnecting)
  }

  @Test
  func `a captured call has two parts, and says what waiting includes`() throws {
    let transaction = try makeTimedTransaction(requestSentOffset: -0.001, firstByteOffset: 0.4, completionOffset: 0.5)
    let timing = TransactionTiming(transaction: transaction)

    #expect(timing.phases.map(\.kind) == [.waitingTTFB, .contentDownload])
    #expect(timing.waitingIncludesConnecting)
  }

  @Test
  func `what hasn't come yet has no part`() throws {
    let transaction = try makeTransaction()
    #expect(TransactionTiming(transaction: transaction).phases.isEmpty)

    transaction.requestSentTime = transaction.startTime.addingTimeInterval(0.05)
    let sent = TransactionTiming(transaction: transaction)
    #expect(sent.phases.map(\.kind) == [.requestSent])
    #expect(sent.ttfb == nil)
    #expect(sent.total == nil)
    #expect(!sent.waitingIncludesConnecting)
  }

  @Test
  func `timestamps out of order make no part`() throws {
    let transaction = try makeTimedTransaction(requestSentOffset: 0.5, firstByteOffset: 0.2, completionOffset: 0.6)
    let timing = TransactionTiming(transaction: transaction)
    #expect(timing.phases.map(\.kind) == [.requestSent, .contentDownload])
    #expect(timing.ttfb == nil)
  }

  @Test
  func `the pane says that nothing was recorded only when nothing was`() throws {
    let transaction = try makeTransaction()
    transaction.requestSentTime = transaction.startTime.addingTimeInterval(-0.001)
    transaction.completionTime = transaction.startTime.addingTimeInterval(0.2)
    transaction.connectionState = .completed
    #expect(TransactionTiming(transaction: transaction).phases.isEmpty)
    #expect(TimelinePane(transaction: transaction).hint == nil)

    transaction.completionTime = nil
    #expect(TimelinePane(transaction: transaction).hint == "No timings were recorded for this request.")
    transaction.connectionState = .requestSent
    #expect(TimelinePane(transaction: transaction).hint == "Waiting for the response…")
    transaction.connectionState = .failed
    #expect(TimelinePane(transaction: transaction).hint == "Failed before the whole response arrived.")
    transaction.failureReason = .hostNotFound
    #expect(TimelinePane(transaction: transaction).hint == "The server’s name couldn’t be found.")
  }

  @Test
  func `one that failed after its response began says why, beside the bars it has`() throws {
    let transaction = try makeTransaction()
    transaction.firstByteTime = transaction.startTime.addingTimeInterval(0.1)
    transaction.completionTime = transaction.startTime.addingTimeInterval(0.2)
    transaction.connectionState = .completed
    #expect(TimelinePane(transaction: transaction).failure == nil)

    transaction.connectionState = .failed
    transaction.failureReason = .clientClosed
    let pane = TimelinePane(transaction: transaction)
    #expect(pane.hint == nil)
    #expect(pane.failure == FailureReason.clientClosed.sentence)
  }

  private func milliseconds(_ interval: TimeInterval) -> Int {
    Int((interval * 1000).rounded())
  }

  private func makeTransaction() throws -> HttpTransaction {
    try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com/api")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
  }

  private func makeTimedTransaction(
    requestSentOffset: TimeInterval,
    firstByteOffset: TimeInterval,
    completionOffset: TimeInterval,
  ) throws -> HttpTransaction {
    let transaction = try makeTransaction()
    transaction.requestSentTime = transaction.startTime.addingTimeInterval(requestSentOffset)
    transaction.firstByteTime = transaction.startTime.addingTimeInterval(firstByteOffset)
    transaction.completionTime = transaction.startTime.addingTimeInterval(completionOffset)
    return transaction
  }
}
