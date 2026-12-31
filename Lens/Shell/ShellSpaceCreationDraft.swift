import Foundation
import Observation
import ThemeUI

@Observable @MainActor
final class ShellSpaceCreationDraft: Identifiable {
  enum Phase { case editing, submitting, completing }
  let id: UUID = .init()
  let sourceSpaceID: UUID
  var name = ""
  var theme: ThemeManager.ThemeSnapshot = SeedThemeAdapter.emptyTheme
  var appearance: ThemeManager.AppearancePreference
  private(set) var phase: Phase = .editing
  var failureMessage: String?

  init(sourceSpaceID: UUID, appearance: ThemeManager.AppearancePreference) {
    self.sourceSpaceID = sourceSpaceID
    self.appearance = appearance
  }

  var trimmedName: String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  func validationMessage(existingNames: [String]) -> String? {
    if trimmedName.isEmpty {
      return String(localized: "Enter a Space name.")
    }
    if existingNames.contains(where: { $0.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame }) {
      return String(localized: "A Space with this name already exists.")
    }
    return nil
  }

  @discardableResult
  func beginSubmission(existingNames: [String]) -> Bool {
    guard phase == .editing, validationMessage(existingNames: existingNames) == nil else { return false }
    failureMessage = nil
    phase = .submitting
    return true
  }

  func submissionFailed(_ message: String) {
    guard phase == .submitting else { return }
    failureMessage = message
    phase = .editing
  }

  @discardableResult
  func finishSubmission() -> Bool {
    guard phase == .submitting else { return false }
    phase = .completing
    return true
  }
}

nonisolated enum ShellSpaceCreationMotion {
  static let headerResponse = 0.8
  static let headerDamping = 1.0
  static let headerDelay = 0.3
  static let rowResponse = 0.8
  static let rowDamping = 0.5
  static let rowDistance = 80.0
  static let rowFadeDuration = 0.2
  static let completionDelay = 1.6
  static let completionFade = 0.4
}
