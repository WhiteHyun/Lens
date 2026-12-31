import Foundation
import Testing
@testable import LensFoundation

struct RequestSafetyTests {
  @Test(arguments: ["GET", "head", " OPTIONS ", "TRACE"])
  func `a method that only reads isn't asked about`(method: String) {
    #expect(!RequestSafety.canChangeData(method: method))
  }

  @Test(arguments: ["POST", "put", "PATCH", "DELETE", "PURGE", ""])
  func `any other method is, one Lens doesn't know too`(method: String) {
    #expect(RequestSafety.canChangeData(method: method))
  }

  @Test
  func `the question leaves out what an address can hide`() throws {
    let url = try #require(URL(string: "https://user:pw@api.example.com:8443/orders/7?api_key=secret#top"))
    #expect(RequestSafety.summary(method: "DELETE", url: url) == "DELETE https://api.example.com:8443/orders/7")
  }
}
