import CustomDump
import Foundation
import ProxyEngine
import Testing
@testable import TransactionDetailUI

struct FailureSentenceTests {
  @Test
  func `the app says each reason as the core does`() {
    for reason in FailureReason.allCases where reason != .unknown {
      expectNoDifference(reason.sentence.key, reason.englishSentence)
    }
    expectNoDifference(FailureReason.unknown.sentence.key, "Failed before the whole response arrived.")
  }

  @Test
  func `another answer of the core stays as it is`() {
    let answer = "A name of its own."
    expectNoDifference(FailureReason.localized(answer), answer)
  }
}
