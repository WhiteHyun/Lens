import Foundation
import LensCoreKit
import LensFoundation
import RequestSenderClient
import Testing
@testable import Lens

@MainActor
struct RequestSenderClientTests {
  @Test
  func `the live client sends through the app's sender`() async {
    let sender = RecordingSender()
    sender.response = "Start Lens’s proxy before sending requests."
    let client = RequestSenderClient(sender: sender)
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Create order",
      method: "POST",
      urlString: "https://example.com/orders",
    )
    let transactionID = UUID()

    let error = await client.send(request, false, transactionID)

    #expect(error == "Start Lens’s proxy before sending requests.")
    #expect(sender.sends.count == 1)
    #expect(sender.sends.first?.request.urlString == "https://example.com/orders")
    #expect(sender.sends.first?.appliesRules == false)
    #expect(sender.sends.first?.transactionID == transactionID)
  }
}

@MainActor
private final class RecordingSender: RequestSending {
  var sends: [(request: RepeatableRequest, appliesRules: Bool, transactionID: UUID)] = []
  var response: String?

  func sendRequest(_ request: RepeatableRequest, appliesRules: Bool, transactionID: UUID) async -> String? {
    sends.append((request, appliesRules, transactionID))
    return response
  }
}
