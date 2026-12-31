import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import Testing
import ThemeUI
@testable import Lens

@MainActor
struct SeedThemeHostTests {
  @Test
  func `an onboarding edit is saved to the first Space as a seed theme`() throws {
    let theme = ThemeManager()
    let first = UUID()
    var saved = [UUID: ThemeManager.ThemeSnapshot]()
    theme.selectSpace(first, snapshot: nil) { saved[$1] = $0 }
    let session = SeedThemeEditorSession(hapticFeedback: {
    })

    session.open(onboardingTheme: theme, firstSpaceID: first, systemIsDark: false)
    #expect(theme.seedTheme == nil)
    #expect(theme.dots.isEmpty)

    session.state.setPreset(3, page: 1)

    #expect(theme.seedTheme?.count == 3)
    #expect(theme.dots.count == 3)
    theme.persistSpaceTheme { saved[$1] = $0 }
    let payload = try #require(saved[first]?.seedTheme)
    #expect(SeedThemeAdapter.sameTheme(payload, session.state.snapshot))
    #expect(saved.keys.sorted { $0.uuidString < $1.uuidString } == [first])
  }

  @Test
  func `a pick made before the first Space is bound is kept for it`() {
    let theme = ThemeManager()
    let first = UUID()
    var saved = [UUID: ThemeManager.ThemeSnapshot]()
    let session = SeedThemeEditorSession(hapticFeedback: {
    })
    #expect(theme.displayedSpaceID == nil)

    session.open(onboardingTheme: theme, firstSpaceID: first, systemIsDark: false)
    session.state.setPreset(2, page: 0)
    session.close()
    theme.selectSpace(first, snapshot: nil) { saved[$1] = $0 }
    theme.persistSpaceTheme { saved[$1] = $0 }

    #expect(saved[first]?.seedTheme?.count == 1)
  }

  @Test
  func `onboarding undo restores the theme the step opened with`() {
    let theme = ThemeManager()
    let first = UUID()
    theme.selectSpace(first, snapshot: legacyTheme) { _, _ in }
    let session = SeedThemeEditorSession(hapticFeedback: {
    })

    session.open(onboardingTheme: theme, firstSpaceID: first, systemIsDark: false)
    session.state.setPreset(4, page: 0)
    #expect(theme.seedTheme != nil)
    session.state.undo()

    #expect(theme.snapshot() == legacyTheme)
    #expect(theme.seedTheme == nil)
  }

  @Test
  func `an onboarding edit never lands in a theme bound to another Space`() {
    let theme = ThemeManager()
    let first = UUID()
    let session = SeedThemeEditorSession(hapticFeedback: {
    })
    theme.selectSpace(first, snapshot: nil) { _, _ in }
    session.open(onboardingTheme: theme, firstSpaceID: first, systemIsDark: false)

    theme.selectSpace(UUID(), snapshot: legacyTheme) { _, _ in }
    session.state.setPreset(1, page: 0)

    #expect(theme.snapshot() == legacyTheme)
  }

  @Test
  func `removing every color in onboarding returns to the unthemed background`() {
    let theme = ThemeManager()
    let first = UUID()
    theme.selectSpace(first, snapshot: nil) { _, _ in }
    let session = SeedThemeEditorSession(hapticFeedback: {
    })
    #expect(!theme.renderState.usesThemedMesh)

    session.open(onboardingTheme: theme, firstSpaceID: first, systemIsDark: false)
    session.state.setPreset(2, page: 0)
    #expect(theme.renderState.usesThemedMesh)
    session.state.removeColor()

    #expect(theme.seedTheme?.count == 0)
    #expect(!theme.renderState.usesThemedMesh)
    #expect(!ThemeManager.renderState(from: theme.snapshot()).usesThemedMesh)
  }

  @Test
  func `a new Space starts as an empty seed theme`() throws {
    let draft = ShellSpaceCreationDraft(sourceSpaceID: Space.defaultID, appearance: .auto)

    let payload = try #require(draft.theme.seedTheme)
    #expect(payload.count == 0)
    #expect(draft.theme.dots.isEmpty)
    #expect(ThemeManager.renderState(from: draft.theme).seedTheme == payload)
  }

  @Test
  func `a new Space's empty theme round-trips through the live theme unchanged`() {
    let empty = SeedThemeAdapter.emptyTheme
    let theme = ThemeManager()
    let id = UUID()

    theme.selectSpace(id, snapshot: empty) { _, _ in }

    #expect(theme.snapshot() == empty)
    #expect(!theme.hasPendingSpaceThemeChanges(comparedTo: empty))
  }

  @Test
  func `a creation edit previews in the draft and is saved with the Space`() throws {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let appearanceBefore = ThemeManager().appearance
    let draft = ShellSpaceCreationDraft(sourceSpaceID: appState.activeSpaceId, appearance: .auto)
    let session = SeedThemeEditorSession(hapticFeedback: {
    })

    session.open(creationDraft: draft, systemIsDark: false)
    session.state.setPreset(2, page: 0)
    session.state.change { $0.appearance = .dark }

    #expect(draft.theme.seedTheme?.count == 1)
    #expect(draft.theme.dots.count == 1)
    #expect(draft.appearance == .dark)
    #expect(appState.spaces.map(\.id) == [Space.defaultID])
    #expect(appState.activeSpaceId == Space.defaultID)
    #expect(appState.theme(for: Space.defaultID) == nil)
    #expect(ThemeManager().appearance == appearanceBefore)

    draft.name = "Research"
    #expect(draft.beginSubmission(existingNames: appState.spaces.map(\.name)))
    let submitted = draft.theme
    session.state.setPreset(5, page: 0)
    #expect(draft.theme == submitted)

    let space = try #require(appState.createSpaceIfCommitted(
      id: draft.id,
      name: draft.trimmedName,
      themeSnapshot: draft.theme,
    ))
    #expect(persistence.loadSpaces().map(\.id) == [Space.defaultID, space.id])
    #expect(appState.theme(for: space.id) == submitted)
    let stored = try JSONDecoder().decode(
      ThemeManager.ThemeSnapshot.self,
      from: #require(persistence.loadSpaceThemes()[space.id]),
    )
    #expect(stored == submitted)
    #expect(stored.seedTheme?.count == 1)
    #expect(appState.activeSpaceId == Space.defaultID)
  }

  @Test
  func `creation undo returns the draft to its empty seed theme`() {
    let draft = ShellSpaceCreationDraft(sourceSpaceID: Space.defaultID, appearance: .auto)
    let empty = draft.theme
    let session = SeedThemeEditorSession(hapticFeedback: {
    })

    session.open(creationDraft: draft, systemIsDark: false)
    session.state.setPreset(3, page: 1)
    #expect(draft.theme.seedTheme?.count == 3)
    session.close()
    session.open(creationDraft: draft, systemIsDark: false)
    session.state.undo()

    #expect(draft.theme == empty)
  }

  @Test
  func `crossing an intensity detent in a hosted editor issues the haptic`() {
    var haptics = 0
    let draft = ShellSpaceCreationDraft(sourceSpaceID: Space.defaultID, appearance: .auto)
    let session = SeedThemeEditorSession(hapticFeedback: { haptics += 1 })

    session.open(creationDraft: draft, systemIsDark: false)
    session.state.setPreset(2, page: 0)
    session.state.updateIntensity(0.35)
    session.state.endGesture()

    #expect(haptics > 0)
    #expect(draft.theme.seedTheme?.intensity == 0.35)
  }

  private var legacyTheme: ThemeManager.ThemeSnapshot {
    .init(
      coordinateSpace: "centered",
      dots: [
        .init(baseHex: "#794920", x: 0.15, y: 0.08, shade: 1, mode: "explicit-lightness"),
        .init(baseHex: "#A2C830", x: -0.2, y: 0.3, shade: 0.7, mode: "standard"),
      ],
      intensity: 0.5,
      noise: 0.1,
      activeDotIndex: 0,
      harmony: "complementary",
      lightness: 30,
    )
  }
}
