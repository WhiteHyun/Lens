import CustomDump
import Foundation
import ProxyEngine
import Testing
@testable import LensCoreKit

@MainActor
struct RequestSenderFailureTests {
  @Test(arguments: [
    (.timedOut, "The server didn’t answer in time."),
    (.cannotFindHost, "The server’s name couldn’t be found."),
    (.cannotConnectToHost, "The server refused the connection."),
    (.badURL, "Enter a valid HTTP or HTTPS URL."),
  ] as [(URLError.Code, String)])
  func `an error that has only a number is said in words`(code: URLError.Code, answer: String) async throws {
    let answered = try await send(failingWith: URLError(code))
    expectNoDifference(answered, answer)
  }

  @Test
  func `an error with words of its own keeps them`() async throws {
    let answered = try await send(failingWith: ProxyRequestClientError.noResponse)
    expectNoDifference(answered, "The connection closed before the whole response came.")
  }

  private func send(failingWith error: any Error) async throws -> String? {
    let sender = RequestSender(trafficStore: TrafficStore())
    sender.connectionProvider = { throw error }
    return try await sender.sendRequest(
      method: "GET",
      url: #require(URL(string: "https://api.example.com/orders")),
      headers: [],
      body: nil,
      appliesRules: true,
    )
  }
}
