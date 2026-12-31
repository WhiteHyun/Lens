import AppKit
import DesignTokens
import LensFoundation
import Observation
import ThemeUI

@Observable @MainActor
final class SeedThemeEditorSession {
  let state: SeedThemeState
  private(set) var spaceID: UUID?
  private(set) var isOpen = false
  @ObservationIgnored private var generation: UUID = .init()
  @ObservationIgnored private var snapshotsBySpace: [UUID: ExactSnapshots] = [:]

  private struct ExactSnapshots {
    var current: ThemeManager.ThemeSnapshot
    var originals: [(SeedThemeSnapshot, ThemeManager.ThemeSnapshot)]
    var removedColorHex: String?
  }

  init(hapticFeedback: @escaping @MainActor () -> Void = {
    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
  }) {
    state = SeedThemeState(hapticFeedback: hapticFeedback)
  }

  func open(
    spaceID: UUID,
    snapshot: ThemeManager.ThemeSnapshot,
    appearance: ThemeManager.AppearancePreference,
    systemIsDark: Bool,
    onChange: @escaping @MainActor (UUID, ThemeManager.ThemeSnapshot?, ThemeManager.AppearancePreference) -> Void,
  ) {
    close()
    self.spaceID = spaceID
    isOpen = true
    let generation = generation
    let initial = SeedThemeAdapter.editorSnapshot(from: snapshot, appearance: appearance)
    if snapshotsBySpace[spaceID]?.current != snapshot {
      snapshotsBySpace[spaceID] = ExactSnapshots(current: snapshot, originals: [])
    }
    if
      snapshotsBySpace[spaceID]?.originals.contains(where: {
        SeedThemeAdapter.sameTheme($0.0, initial)
      }) == false {
      snapshotsBySpace[spaceID]?.originals.append((initial, snapshot))
    }
    var lastSnapshot = snapshot
    state.systemIsDark = systemIsDark
    state.bind(to: spaceID.uuidString, snapshot: initial) { [weak self] identity, value in
      guard
        let self, isOpen, self.generation == generation,
        self.spaceID == spaceID, identity == spaceID.uuidString
      else { return }
      let next = snapshotsBySpace[spaceID]?.originals.first(where: {
        SeedThemeAdapter.sameTheme($0.0, value)
      })?.1 ?? SeedThemeAdapter.lensSnapshot(from: value)
      snapshotsBySpace[spaceID]?.current = next
      let changed = next != lastSnapshot
      lastSnapshot = next
      onChange(spaceID, changed ? next : nil, SeedThemeAdapter.appearance(from: value))
    }
    if !state.canUndo {
      snapshotsBySpace[spaceID]?.removedColorHex = nil
    }
    state.openEditor()
  }

  func close() {
    generation = UUID()
    isOpen = false
    spaceID = nil
    state.closeEditor()
  }
}

extension SeedThemeEditorSession {
  func open(themeOf appState: AppState, in theme: ThemeManager, systemIsDark: Bool) {
    open(
      spaceID: appState.activeSpaceId,
      snapshot: theme.snapshot(),
      appearance: theme.appearance,
      systemIsDark: systemIsDark,
    ) { [weak self, weak appState, weak theme] spaceID, snapshot, appearance in
      guard
        let self, let appState, let theme,
        spaceID == appState.activeSpaceId, appState.canEditTheme(for: spaceID)
      else { return }
      theme.applyEditorChange(theme: snapshot, appearance: appearance)
      guard var space = appState.spaces.first(where: { $0.id == spaceID }) else { return }
      let colorHex = colorHex(of: space)
      guard colorHex != space.colorHex else { return }
      space.colorHex = colorHex
      appState.updateSpace(space)
    }
  }

  private func colorHex(of space: Space) -> String {
    let removed = snapshotsBySpace[space.id]?.removedColorHex
    if state.isColorRemoved {
      guard removed == nil else { return space.colorHex }
      snapshotsBySpace[space.id]?.removedColorHex = space.colorHex
      return Space.defaultColorHex
    }
    guard let removed, state.values.count == 0 else { return space.colorHex }
    snapshotsBySpace[space.id]?.removedColorHex = nil
    return space.colorHex == Space.defaultColorHex ? removed : space.colorHex
  }
}

extension SeedThemeEditorSession {
  func open(onboardingTheme theme: ThemeManager, firstSpaceID: UUID, systemIsDark: Bool) {
    open(
      spaceID: firstSpaceID,
      snapshot: theme.snapshot(),
      appearance: theme.appearance,
      systemIsDark: systemIsDark,
    ) { [weak theme] spaceID, snapshot, appearance in
      guard let theme, theme.displayedSpaceID ?? spaceID == spaceID else { return }
      theme.applyEditorChange(theme: snapshot, appearance: appearance)
    }
  }

  func open(creationDraft draft: ShellSpaceCreationDraft, systemIsDark: Bool) {
    open(
      spaceID: draft.id,
      snapshot: draft.theme,
      appearance: draft.appearance,
      systemIsDark: systemIsDark,
    ) { [weak draft] _, snapshot, appearance in
      guard let draft, draft.phase == .editing else { return }
      if let snapshot {
        draft.theme = snapshot
      }
      if appearance != draft.appearance {
        draft.appearance = appearance
      }
    }
  }
}
