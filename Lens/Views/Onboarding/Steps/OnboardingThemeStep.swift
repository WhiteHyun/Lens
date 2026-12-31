import LensFoundation
import OnboardingFeature
import SwiftUI
import ThemeUI

struct OnboardingThemeStep: View {
  @Environment(ThemeManager.self) private var theme
  @Environment(AppState.self) private var appState: AppState?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.onboardingTicketScale) private var ticketScale
  @State private var editor: SeedThemeEditorSession = .init()

  nonisolated static let editorScale: CGFloat = 0.83

  var body: some View {
    let scale = Self.editorScale * ticketScale
    SeedThemeInlineEditor(state: editor.state, isDark: editor.state.isDark, scale: scale)
      .background {
        RoundedRectangle(cornerRadius: 22 * scale, style: .continuous)
          .fill(Color(nsColor: .windowBackgroundColor))
          .shadow(color: .black.opacity(editor.state.isDark ? 0.34 : 0.2), radius: 7 * scale, y: 2 * scale)
      }
      .scaleEffect(1 / ticketScale)
      .onAppear(perform: openEditor)
      .onDisappear { editor.close() }
      .onChange(of: colorScheme) { _, scheme in
        editor.state.systemIsDark = scheme == .dark
      }
  }

  private func openEditor() {
    editor.open(
      onboardingTheme: theme,
      firstSpaceID: theme.displayedSpaceID ?? appState?.activeSpaceId ?? Space.defaultID,
      systemIsDark: colorScheme == .dark,
    )
  }
}

#Preview {
  OnboardingThemeStep()
    .environment(ThemeManager())
    .padding(40)
}
