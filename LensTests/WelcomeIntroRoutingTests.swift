import Foundation
import OnboardingFeature
import Testing
@testable import Lens

@MainActor
struct WelcomeIntroRoutingTests {
  @Test
  func `intro uses its maximum size while preserving small-screen margins`() {
    #expect(OnboardingWindowPresenter.introContentSize(availableSize: NSSize(width: 2560, height: 1440))
      == NSSize(width: 1280, height: 800))
    #expect(OnboardingWindowPresenter.introContentSize(availableSize: NSSize(width: 1280, height: 800))
      == NSSize(width: 1208, height: 728))
    #expect(OnboardingWindowPresenter.contentSize == NSSize(width: 1280, height: 800))
  }

  @Test
  func `a fresh launch opens with the intro`() {
    #expect(WelcomeIntroPresentationPolicy.shouldPresent(
      hasSeenWelcomeIntro: false,
      hasCompletedOnboarding: false,
      hasCompletedProxySetup: false,
    ))
  }

  @Test(arguments: [
    (true, false, false),
    (false, true, false),
    (false, false, true),
  ])
  func `seen intro and existing setup each suppress first-run replay`(flags: (Bool, Bool, Bool)) {
    #expect(!WelcomeIntroPresentationPolicy.shouldPresent(
      hasSeenWelcomeIntro: flags.0,
      hasCompletedOnboarding: flags.1,
      hasCompletedProxySetup: flags.2,
    ))
  }

  @Test
  func `the intro goes on to the setup once, without asking for an account`() {
    let route = OnboardingRoute(requiredStep: .intro)
    #expect(route.isIntroActive)

    #expect(route.completeIntro())
    #expect(route.requiredStep == .certificate)
    #expect(!route.isIntroActive)
    #expect(!route.completeIntro())
    #expect(route.requiredStep == .certificate)
    #expect(OnboardingStep.intro.next == .certificate)
  }

  @Test
  func `a new presentation starts where it is told to`() {
    let route = OnboardingRoute(requiredStep: .intro)
    route.completeIntro()

    route.begin(at: .intro)
    #expect(route.isIntroActive)
    route.begin(at: .theme)
    #expect(!route.isIntroActive)
    #expect(route.requiredStep == .theme)
  }

  @Test
  func `independent replay route cannot advance required onboarding`() {
    let onboarding = OnboardingRoute(requiredStep: .theme)
    let replay = OnboardingRoute(requiredStep: .intro)

    replay.completeIntro()

    #expect(onboarding.requiredStep == .theme)
    #expect(!onboarding.isIntroActive)
  }
}
