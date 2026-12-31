import CustomDump
import Foundation
import Testing
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct RequestStatusTests {
  @Test
  func `an answer is its code and its words`() {
    expectNoDifference(
      RequestStatus(row(.completed, code: 404, message: "Not Found")),
      RequestStatus(code: 404, phrase: "Not Found", tone: .code(404)),
    )
    expectNoDifference(
      RequestStatus(row(.completed, code: 200, message: "")),
      RequestStatus(code: 200, phrase: "OK", tone: .code(200)),
    )
    expectNoDifference(
      RequestStatus(row(.completed, code: 201)),
      RequestStatus(code: 201, phrase: "Created", tone: .code(201)),
    )
  }

  @Test
  func `an answer that broke off says so beside its code`() {
    let failed = row(.failed, code: 200, message: "OK")
    expectNoDifference(
      RequestStatus(failed),
      RequestStatus(code: 200, phrase: "OK · \(String(localized: "Failed"))", tone: .failed),
    )
    failed.isCancelled = true
    expectNoDifference(
      RequestStatus(failed),
      RequestStatus(code: 200, phrase: "OK · \(String(localized: "Cancelled"))", tone: .code(200)),
    )
  }

  @Test
  func `without an answer it says how the request stands, in the list's words`() {
    for state in [ConnectionState.connecting, .requestSent, .responseHeaderReceived, .breakpointed, .failed] {
      let row = row(state)
      expectNoDifference(
        RequestStatus(row),
        RequestStatus(phrase: TrafficTransactionRow.durationLabel(row), tone: state == .failed ? .failed : .waiting),
      )
    }
    let cancelled = row(.failed)
    cancelled.isCancelled = true
    expectNoDifference(
      RequestStatus(cancelled),
      RequestStatus(phrase: String(localized: "Cancelled"), tone: .waiting),
    )
    #expect(RequestStatus(row(.completed)) == nil)
  }

  @Test
  func `a request that a breakpoint holds is paused until it is let go`() {
    let row = row(.requestSent)
    expectNoDifference(
      RequestStatus(row, isPaused: true),
      RequestStatus(phrase: String(localized: "Paused"), tone: .waiting),
    )
    row.connectionState = .failed
    expectNoDifference(
      RequestStatus(row, isPaused: true),
      RequestStatus(phrase: String(localized: "Failed"), tone: .failed),
    )
  }

  private func row(_ state: ConnectionState, code: Int? = nil, message: String? = nil) -> HttpTransaction {
    let row = HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: URL(string: "https://api.example.test/users")!,
      host: "api.example.test",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: state,
    )
    row.statusCode = code
    row.statusMessage = message
    return row
  }
}
