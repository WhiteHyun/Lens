import Foundation
import OnboardingFeature

nonisolated enum OnboardingProgressMigration {
  static let currentVersion = 1

  static func proxySetupCompleted(
    legacyOnboardingCompleted: Bool,
    storedProxySetupCompleted: Bool,
    migrationVersion: Int,
  ) -> Bool {
    migrationVersion < currentVersion
      ? legacyOnboardingCompleted
      : storedProxySetupCompleted
  }
}

nonisolated enum WelcomeIntroPresentationPolicy {
  static func shouldPresent(
    hasSeenWelcomeIntro: Bool,
    hasCompletedOnboarding: Bool,
    hasCompletedProxySetup: Bool,
  ) -> Bool {
    !hasSeenWelcomeIntro
      && !hasCompletedOnboarding
      && !hasCompletedProxySetup
  }
}

@Observable
@MainActor
final class OnboardingRoute {
  private(set) var requiredStep: OnboardingStep
  private(set) var isIntroActive: Bool

  init(requiredStep: OnboardingStep = .intro) {
    self.requiredStep = requiredStep
    isIntroActive = requiredStep == .intro
  }

  func begin(at step: OnboardingStep) {
    requiredStep = step
    isIntroActive = step == .intro
  }

  @discardableResult
  func completeIntro() -> Bool {
    guard isIntroActive else { return false }
    begin(at: .certificate)
    return true
  }
}

extension Notification.Name {
  static let replayWelcomeIntro = Notification.Name("com.whitehyun.Lens.replayWelcomeIntro")
}

nonisolated enum MainWindowRevealPolicy {
  static func shouldAnimate(
    isMarkedRevealed: Bool,
    isWindowVisible: Bool,
    isOnboardingPresented: Bool,
  ) -> Bool {
    !isMarkedRevealed || !isWindowVisible || isOnboardingPresented
  }
}
