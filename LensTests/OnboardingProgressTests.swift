import Foundation
import OnboardingFeature
import Testing
@testable import Lens

@MainActor
struct OnboardingProgressTests {
  @Test
  func `legacy completion migrates only local proxy setup`() {
    #expect(OnboardingProgressMigration.proxySetupCompleted(
      legacyOnboardingCompleted: true,
      storedProxySetupCompleted: false,
      migrationVersion: 0,
    ))
    #expect(!OnboardingProgressMigration.proxySetupCompleted(
      legacyOnboardingCompleted: true,
      storedProxySetupCompleted: false,
      migrationVersion: OnboardingProgressMigration.currentVersion,
    ))
  }

  @Test
  func `main window reveal animates once while it remains visible`() {
    #expect(MainWindowRevealPolicy.shouldAnimate(
      isMarkedRevealed: false,
      isWindowVisible: false,
      isOnboardingPresented: true,
    ))
    #expect(!MainWindowRevealPolicy.shouldAnimate(
      isMarkedRevealed: true,
      isWindowVisible: true,
      isOnboardingPresented: false,
    ))
    #expect(MainWindowRevealPolicy.shouldAnimate(
      isMarkedRevealed: true,
      isWindowVisible: true,
      isOnboardingPresented: true,
    ))
  }
}
