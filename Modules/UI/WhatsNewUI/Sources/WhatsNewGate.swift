import Foundation

public struct WhatsNewGate: Equatable, Sendable {
  public enum Blocker: Equatable, Sendable {
    case onboarding
    case windowNotShown
    case appInactive
    case dialog
    case sheet
    case overlay
    case privacyNotice
  }

  public var isOnboardingPresented: Bool
  public var isMainWindowShown: Bool
  public var isAppActive: Bool
  public var isDialogPresented: Bool
  public var hasSheet: Bool
  public var isOverlayPresented: Bool
  public var isPrivacyNoticePending: Bool

  public init(
    isOnboardingPresented: Bool,
    isMainWindowShown: Bool,
    isAppActive: Bool,
    isDialogPresented: Bool,
    hasSheet: Bool,
    isOverlayPresented: Bool,
    isPrivacyNoticePending: Bool,
  ) {
    self.isOnboardingPresented = isOnboardingPresented
    self.isMainWindowShown = isMainWindowShown
    self.isAppActive = isAppActive
    self.isDialogPresented = isDialogPresented
    self.hasSheet = hasSheet
    self.isOverlayPresented = isOverlayPresented
    self.isPrivacyNoticePending = isPrivacyNoticePending
  }

  public var blocker: Blocker? {
    if isOnboardingPresented {
      .onboarding
    } else if !isMainWindowShown {
      .windowNotShown
    } else if !isAppActive {
      .appInactive
    } else if isPrivacyNoticePending {
      .privacyNotice
    } else if isDialogPresented {
      .dialog
    } else if hasSheet {
      .sheet
    } else if isOverlayPresented {
      .overlay
    } else {
      nil
    }
  }

  public var canPresent: Bool {
    blocker == nil
  }
}
