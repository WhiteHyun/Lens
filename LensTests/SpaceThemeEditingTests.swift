import ComposableArchitecture
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import RuleEditorFeature
import RulesFeature
import SpacesFeature
import Testing
import ThemeUI
@testable import Lens

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SpaceThemeEditingTests {
  @Test
  func `the open Space's editor opens at once`() async throws {
    let appState = try makeAppState()

    await appState.editTheme(ofSpace: Space.defaultID)

    #expect(appState.isEditingTheme)
    #expect(appState.themeEditSpaceID == nil)
    #expect(appState.activeSpaceId == Space.defaultID)
  }

  @Test
  func `Lens goes to another Space first, and its editor waits for the window`() async throws {
    let appState = try makeAppState()
    let staging = appState.createSpace(name: "Staging")

    await appState.editTheme(ofSpace: staging.id)

    #expect(appState.activeSpaceId == staging.id)
    #expect(appState.themeEditSpaceID == staging.id)
    #expect(!appState.isEditingTheme)
  }

  @Test
  func `while a session is recorded the question ends it, whatever the answer`() async throws {
    let appState = try makeAppState()
    let staging = appState.createSpace(name: "Staging")
    appState.startRecording(CaptureMetadata(name: "Checkout"))
    try #require(appState.captureRecorder.isRecording)

    await appState.editTheme(ofSpace: staging.id)
    #expect(appState.pendingSpaceSwitch == staging.id)
    #expect(appState.themeEditSpaceID == nil)
    #expect(!appState.isEditingTheme)

    appState.cancelPendingSpaceSwitch()
    #expect(appState.activeSpaceId == Space.defaultID)
    #expect(appState.themeEditSpaceID == nil)

    await appState.editTheme(ofSpace: staging.id)
    appState.confirmPendingSpaceSwitch()
    for _ in 0 ..< 500 where appState.activeSpaceId != staging.id {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(appState.activeSpaceId == staging.id)
    #expect(appState.themeEditSpaceID == nil)
    #expect(!appState.isEditingTheme)
  }

  @Test
  func `a rule with edits asks, and no editor follows the answer`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    await fixture.appState.editTheme(ofSpace: fixture.staging)
    #expect(fixture.rules.exitQuestion != nil)
    #expect(fixture.appState.themeEditSpaceID == nil)

    await fixture.send(.exitQuestion(.presented(.discard))).finish()
    #expect(fixture.appState.activeSpaceId == fixture.staging)
    #expect(fixture.appState.themeEditSpaceID == nil)
    #expect(!fixture.appState.isEditingTheme)
  }

  @Test
  func `a Space that can't be opened is refused, and nothing is left waiting`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.unavailable.setValue([fixture.staging])

    await fixture.appState.editTheme(ofSpace: fixture.staging)

    #expect(fixture.appState.workspaceMutationNotice == .spaceUnavailable)
    #expect(fixture.appState.activeSpaceId == Space.defaultID)
    #expect(fixture.appState.themeEditSpaceID == nil)
    #expect(!fixture.appState.isEditingTheme)
  }

  @Test
  func `asked for while another one waits, the later editor is the one that opens`() async throws {
    let appState = try makeAppState()
    let staging = appState.createSpace(name: "Staging")
    appState.openingTeam = Task {
      try? await Task.sleep(for: .seconds(60))
    }
    let earlier = Task { await appState.editTheme(ofSpace: UUID()) }
    while appState.themeEditSpaceID == nil {
      await Task.yield()
    }

    await appState.editTheme(ofSpace: staging.id)
    await earlier.value

    #expect(appState.activeSpaceId == staging.id)
    #expect(appState.themeEditSpaceID == staging.id)
  }

  @Test
  func `a Space's color is its theme's, and the stored one while it has none`() throws {
    let appState = try makeAppState()
    let staging = appState.createSpace(name: "Staging", colorHex: "#9A2D3F")
    expectNoDifference(appState.colorHex(of: staging), "#9A2D3F")

    appState.storeTheme(theme(dots: [.init(baseHex: "#EF8C62", x: 0, y: 0, shade: 0.8)]), for: staging.id)

    let color = ThemeManager.shaded("#EF8C62", shade: 0.8)
    let stored = try #require(appState.spaces.first { $0.id == staging.id })
    expectNoDifference(appState.colorHex(of: stored), color)
    expectNoDifference(appState.shellSpacePageSnapshots()[staging.id]?.accentHex, color)
    expectNoDifference(stored.colorHex, "#9A2D3F")
  }

  @Test
  func `a theme without a color leaves the Space with the stored one`() throws {
    let appState = try makeAppState()
    let staging = appState.createSpace(name: "Staging", colorHex: "#9A2D3F")

    appState.storeTheme(theme(dots: []), for: staging.id)
    expectNoDifference(appState.colorHex(of: staging), "#9A2D3F")

    appState.storeTheme(SeedThemeAdapter.emptyTheme, for: staging.id)
    expectNoDifference(appState.colorHex(of: staging), "#9A2D3F")
  }

  @Test
  func `a visit stores a theme without a color, and the Space keeps its own`() throws {
    let appState = try makeAppState()
    let staging = appState.createSpace(name: "Staging", colorHex: "#9A2D3F")
    let themes = ThemeManager()

    themes.selectSpace(staging.id, snapshot: appState.theme(for: staging.id)) { appState.storeTheme($0, for: $1) }
    themes.selectSpace(Space.defaultID, snapshot: nil) { appState.storeTheme($0, for: $1) }

    #expect(appState.theme(for: staging.id) != nil)
    expectNoDifference(appState.colorHex(of: staging), "#9A2D3F")
  }

  @Test
  func `the last color removed in the theme editor doesn't come back`() throws {
    let editor = try Editor(theme: theme(dots: [.init(baseHex: "#9A2D3F", x: 0, y: 0, shade: 0.5)]))

    editor.state.removeColor()
    try expectNoDifference(editor.savedColor(), Space.defaultColorHex)

    editor.state.undo()
    #expect(try editor.savedColor() != Space.defaultColorHex)
    editor.state.redo()
    try expectNoDifference(editor.savedColor(), Space.defaultColorHex)
  }

  @Test(arguments: [true, false])
  func `undoing a theme's first color leaves the Space its own`(hasTheme: Bool) throws {
    let editor = try Editor(theme: hasTheme ? SeedThemeAdapter.emptyTheme : nil)

    editor.state.setPreset(3)
    #expect(try editor.savedColor() != "#9A2D3F")
    editor.state.undo()
    try expectNoDifference(editor.savedColor(), "#9A2D3F")
  }

  @Test
  func `quick undos and redos end on the color that slow ones do`() throws {
    let editor = try Editor(theme: SeedThemeAdapter.emptyTheme)
    editor.state.setPreset(3)
    editor.state.removeColor()
    try expectNoDifference(editor.savedColor(), Space.defaultColorHex)

    editor.state.undo()
    editor.state.undo()
    try expectNoDifference(editor.savedColor(), "#9A2D3F")
    editor.state.redo()
    editor.state.redo()
    try expectNoDifference(editor.savedColor(), Space.defaultColorHex)
  }

  @Test
  func `a color that goes back to the same empty theme is still removed`() throws {
    let editor = try Editor(theme: SeedThemeAdapter.emptyTheme)
    editor.state.setPreset(3)
    editor.state.removeColor()
    let empty = editor.themes.snapshot()

    let again = try Editor(theme: empty)
    again.state.setPreset(3)
    _ = try again.savedColor()
    again.state.removeColor()
    expectNoDifference(again.themes.snapshot(), empty)
    try expectNoDifference(again.savedColor(), Space.defaultColorHex)
  }

  @Test
  func `a color picked after the last one was removed doesn't bring that one back`() throws {
    let editor = try Editor(theme: SeedThemeAdapter.emptyTheme)
    editor.state.setPreset(3)
    editor.state.removeColor()
    try expectNoDifference(editor.savedColor(), Space.defaultColorHex)

    editor.state.setPreset(5)
    try expectNoDifference(editor.color(), Space.defaultColorHex)
    #expect(try editor.savedColor() != "#9A2D3F")
  }

  @Test
  func `a removed color can be undone after the editor was closed`() throws {
    let editor = try Editor(theme: SeedThemeAdapter.emptyTheme)
    editor.state.setPreset(3)
    editor.state.removeColor()
    _ = try editor.savedColor()

    editor.session.close()
    editor.open()
    editor.state.undo()
    editor.state.undo()
    try expectNoDifference(editor.savedColor(), "#9A2D3F")
  }

  @MainActor
  private struct Editor {
    let appState: AppState
    let themes: ThemeManager = .init()
    let session: SeedThemeEditorSession = .init(hapticFeedback: {
    })
    let id: UUID

    var state: SeedThemeState {
      session.state
    }

    init(theme: ThemeManager.ThemeSnapshot?) throws {
      appState = try makeAppState()
      id = appState.createSpace(name: "Staging", colorHex: "#9A2D3F").id
      if let theme {
        appState.storeTheme(theme, for: id)
      }
      appState.switchSpace(to: id)
      #expect(appState.activeSpaceId == id)
      themes.selectSpace(id, snapshot: appState.theme(for: id), persist: appState.storeTheme)
      open()
    }

    func open() {
      session.open(themeOf: appState, in: themes, systemIsDark: false)
    }

    func color() throws -> String {
      try appState.colorHex(of: #require(appState.spaces.first { $0.id == id }))
    }

    func savedColor() throws -> String {
      themes.persistSpaceTheme(using: appState.storeTheme)
      return try color()
    }
  }

  private static func makeAppState() throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return AppState(persistence: persistence)
  }

  private func makeAppState() throws -> AppState {
    try Self.makeAppState()
  }

  private func theme(dots: [ThemeManager.ThemeSnapshot.Dot]) -> ThemeManager.ThemeSnapshot {
    ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: dots,
      intensity: 0.7,
      noise: 0,
      activeDotIndex: dots.isEmpty ? nil : 0,
    )
  }
}
