import Foundation
import Testing
@testable import TrafficFeature

@MainActor
struct NPlusOneNoticeTests {
  @Test
  func `it says which call was made per item, how often and how quickly`() {
    #expect(
      NPlusOneNotice.sentence(call: "GET /users/{id}", count: 12, span: 0.84)
        == "GET /users/{id} was called 12 times in 840 ms, once per item. One request could return them all."
    )
    #expect(
      NPlusOneNotice.sentence(call: "GET /users/{id}", count: 1500, span: 3.2)
        == "GET /users/{id} was called 1500 times in 3.2 s, once per item. One request could return them all."
    )
    #expect(
      NPlusOneNotice.sentence(call: "GET /users/{id}", count: 1, span: nil)
        == "GET /users/{id} was called once per item, in a quick run. One request could return them all."
    )
  }
}
