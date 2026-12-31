import AppKit
import Observation
import Synchronization

public final nonisolated class CodeColorPalette: Sendable {
  public static let shared: CodeColorPalette = .init(defaults: .standard)

  static func defaultsKey(for mode: CodeColorTheme.Appearance) -> String {
    "codeColors.\(mode.rawValue)"
  }

  private struct State {
    var light: CodeColorTheme
    var dark: CodeColorTheme
    var colors: [SyntaxRole: NSColor] = [:]
  }

  private let state: Mutex<State>

  init(defaults: UserDefaults) {
    func stored(_ mode: CodeColorTheme.Appearance) -> CodeColorTheme? {
      defaults.data(forKey: Self.defaultsKey(for: mode))
        .flatMap { try? JSONDecoder().decode(CodeColorTheme.self, from: $0) }
    }
    state = Mutex(State(light: stored(.light) ?? .lens, dark: stored(.dark) ?? .lens))
  }

  public func theme(for mode: CodeColorTheme.Appearance) -> CodeColorTheme {
    state.withLock { mode == .dark ? $0.dark : $0.light }
  }

  public func color(for role: SyntaxRole) -> NSColor {
    if let color = state.withLock({ $0.colors[role] }) {
      return color
    }
    let color = NSColor(name: nil) { [weak self] appearance in
      let isDark = appearance.bestMatch(from: [.darkAqua, .vibrantDark]) != nil
      return self?.resolved(role, dark: isDark) ?? LensCodeColors.color(for: role, dark: isDark)
    }
    return state.withLock { state in
      if let made = state.colors[role] {
        return made
      }
      state.colors[role] = color
      return color
    }
  }

  func resolved(_ role: SyntaxRole, dark isDark: Bool) -> NSColor {
    let theme = theme(for: isDark ? .dark : .light)
    return theme.color(for: role)?.nsColor ?? LensCodeColors.color(for: role, dark: isDark)
  }

  func set(_ theme: CodeColorTheme, for mode: CodeColorTheme.Appearance) {
    state.withLock { state in
      switch mode {
      case .light: state.light = theme
      case .dark: state.dark = theme
      }
      state.colors.removeAll()
    }
  }
}

@Observable
public final class CodeColorSettings {
  public static let shared: CodeColorSettings = .init(
    palette: .shared,
    defaults: .standard,
    directories: XcodeColorThemes.directoriesOnThisMac,
    redraw: CodeColorSettings.redrawTextInAllWindows,
  )

  public private(set) var revision = 0

  public private(set) var xcodeThemes: [CodeColorTheme] = []
  @ObservationIgnored private var hasReadXcodeThemes = false

  @ObservationIgnored private let palette: CodeColorPalette
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let directories: @Sendable () -> [URL]
  @ObservationIgnored private let redraw: @MainActor () -> Void

  init(
    palette: CodeColorPalette,
    defaults: UserDefaults,
    directories: @escaping @Sendable () -> [URL],
    redraw: @escaping @MainActor () -> Void,
  ) {
    self.palette = palette
    self.defaults = defaults
    self.directories = directories
    self.redraw = redraw
  }

  public func theme(for mode: CodeColorTheme.Appearance) -> CodeColorTheme {
    _ = revision
    return palette.theme(for: mode)
  }

  public func themes(for mode: CodeColorTheme.Appearance) -> [CodeColorTheme] {
    let xcode = xcodeThemes.filter { $0.fits(mode) }
    let picked = theme(for: mode)
    guard !picked.isLens, !xcode.contains(where: { $0.id == picked.id }) else {
      return [.lens] + xcode
    }
    return [.lens] + (xcode + [picked]).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  public func loadXcodeThemesOnce() {
    guard !hasReadXcodeThemes else { return }
    themesRead(XcodeColorThemes.themes(in: directories()))
  }

  public func loadXcodeThemes() async {
    let directories = directories
    await themesRead(Task.detached { XcodeColorThemes.themes(in: directories()) }.value)
  }

  private func themesRead(_ themes: [CodeColorTheme]) {
    xcodeThemes = themes
    hasReadXcodeThemes = true
    var changed = false
    for mode in CodeColorTheme.Appearance.allCases {
      let picked = palette.theme(for: mode)
      guard
        !picked.isLens,
        let current = xcodeThemes.first(where: { $0.id == picked.id && $0.fits(mode) }),
        current != picked
      else { continue }
      store(current, for: mode)
      changed = true
    }
    if changed {
      revision += 1
      redraw()
    }
  }

  public subscript(themeID mode: CodeColorTheme.Appearance) -> String {
    get { theme(for: mode).id }
    set {
      guard let theme = themes(for: mode).first(where: { $0.id == newValue }) else { return }
      choose(theme, for: mode)
    }
  }

  public func choose(_ theme: CodeColorTheme, for mode: CodeColorTheme.Appearance) {
    let other: CodeColorTheme.Appearance = mode == .light ? .dark : .light
    let replaced = palette.theme(for: mode)
    let otherTheme = palette.theme(for: other)
    let follower: CodeColorTheme? =
      if theme.isLens {
        .lens
      } else {
        theme.partnerName.flatMap { name in xcodeThemes.first { $0.name == name && $0.fits(other) } }
      }
    store(theme, for: mode)
    if let follower, otherTheme.isLens || otherTheme.name == replaced.partnerName {
      store(follower, for: other)
    }
    revision += 1
    redraw()
  }

  private func store(_ theme: CodeColorTheme, for mode: CodeColorTheme.Appearance) {
    palette.set(theme, for: mode)
    let key = CodeColorPalette.defaultsKey(for: mode)
    if theme.isLens {
      defaults.removeObject(forKey: key)
    } else {
      defaults.set(try? JSONEncoder().encode(theme), forKey: key)
    }
  }

  static func redrawTextInAllWindows() {
    func redraw(_ view: NSView) {
      if view is NSTextView {
        view.needsDisplay = true
      }
      view.subviews.forEach(redraw)
    }
    for window in NSApplication.shared.windows {
      window.contentView.map(redraw)
    }
  }
}

extension XcodeColorThemes {
  @Sendable
  public nonisolated static func directoriesOnThisMac() -> [URL] {
    let apps = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: "com.apple.dt.Xcode")
    return apps.map(builtInDirectory(ofXcodeAt:)) + [userDirectory]
  }
}
