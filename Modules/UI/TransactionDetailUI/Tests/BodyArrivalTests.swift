import Foundation
import Testing
@testable import ProxyEngine
@testable import TransactionDetailUI

@MainActor
struct BodyArrivalTests {
  @Test
  func `a response is waited for until it is whole`() throws {
    let transaction = try row()
    #expect(response(transaction) == .awaited)
    transaction.connectionState = .responseHeaderReceived
    transaction.statusCode = 200
    #expect(response(transaction) == .awaited)
    transaction.responseBody = Data("part".utf8)
    #expect(response(transaction) == .here)
    transaction.responseBody = nil
    transaction.connectionState = .completed
    transaction.completionTime = Date()
    #expect(response(transaction) == .none)
  }

  @Test
  func `a response that is paused is waited for, and one that failed or was cancelled says so`() throws {
    let transaction = try row()
    transaction.connectionState = .breakpointed
    #expect(response(transaction) == .awaited)
    transaction.connectionState = .failed
    #expect(response(transaction) == .failed(.unknown))
    transaction.failureReason = .connectionRefused
    #expect(response(transaction) == .failed(.connectionRefused))
    transaction.isCancelled = true
    #expect(response(transaction) == .cancelled)
    transaction.responseBody = Data("part".utf8)
    #expect(response(transaction) == .here)
  }

  @Test
  func `bytes that are still in the core are on their way, until it has let go of them`() throws {
    let transaction = try row()
    transaction.connectionState = .completed
    transaction.completionTime = Date()
    transaction.bodiesLoaded = false
    transaction.hasResponseBody = true
    transaction.hasRequestBody = true
    #expect(response(transaction) == .onItsWay)
    #expect(BodyArrival.request(of: transaction, isGone: false) == .onItsWay)
    #expect(BodyArrival.modified(nil, of: transaction, isGone: false) == .onItsWay)
    #expect(BodyArrival.response(of: transaction, isGone: true) == .gone)
    #expect(BodyArrival.request(of: transaction, isGone: true) == .gone)
    #expect(BodyArrival.modified(nil, of: transaction, isGone: true) == .gone)
    transaction.hasResponseBody = false
    transaction.hasRequestBody = false
    #expect(response(transaction) == .none)
    #expect(BodyArrival.request(of: transaction, isGone: false) == .none)
  }

  @Test
  func `the bytes on show stay while newer ones are fetched`() throws {
    let transaction = try row()
    transaction.responseBody = Data("part".utf8)
    transaction.requestBody = Data("asked".utf8)
    transaction.hasResponseBody = true
    transaction.hasRequestBody = true
    transaction.bodiesLoaded = false
    #expect(response(transaction) == .here)
    #expect(BodyArrival.request(of: transaction, isGone: true) == .here)
    #expect(BodyArrival.modified(Data("changed".utf8), of: transaction, isGone: true) == .here)
  }

  @Test
  func `an empty body is none`() throws {
    let transaction = try row()
    transaction.requestBody = Data()
    transaction.connectionState = .completed
    transaction.completionTime = Date()
    transaction.responseBody = Data()
    #expect(response(transaction) == .none)
    #expect(BodyArrival.request(of: transaction, isGone: false) == .none)
    #expect(BodyArrival.modified(Data(), of: transaction, isGone: false) == .none)
  }

  private func response(_ transaction: HttpTransaction) -> BodyArrival {
    .response(of: transaction, isGone: false)
  }

  private func row() throws -> HttpTransaction {
    try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com/users/1")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .requestSent,
    )
  }
}
