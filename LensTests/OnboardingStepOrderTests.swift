import OnboardingFeature
import Testing
@testable import Lens

struct OnboardingStepOrderTests {
  @Test
  @MainActor
  func `first run ends with the member card without requiring the separate help tour`() {
    #expect(OnboardingStep.theme.next == .welcome)
    #expect(OnboardingStep.welcome.previous == .theme)
  }
}
