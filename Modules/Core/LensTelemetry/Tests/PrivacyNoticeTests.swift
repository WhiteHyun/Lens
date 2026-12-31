import LensTelemetry
import Testing

struct PrivacyNoticeTests {
  private func due(told: Bool, revision: Int = 0, sharing: Bool = true) -> PrivacyNotice? {
    PrivacyNotice.due(hasSeenIntroduction: told, seenRevision: revision, sharesAnalytics: sharing)
  }

  @Test
  func `someone who was never told gets the introduction`() {
    #expect(due(told: false) == .introduction)
    #expect(due(told: false, sharing: false) == .introduction)
  }

  @Test
  func `someone told before 1_13 hears once what was added`() {
    #expect(due(told: true) == .addition)
    #expect(due(told: true, revision: PrivacyNotice.currentRevision) == nil)
  }

  @Test
  func `someone who heard what 1_13 added hears once what came after it`() {
    #expect(due(told: true, revision: 2) == .addition)
  }

  @Test
  func `someone who shares no statistics isn't told of an addition`() {
    #expect(due(told: true, sharing: false) == nil)
  }
}
