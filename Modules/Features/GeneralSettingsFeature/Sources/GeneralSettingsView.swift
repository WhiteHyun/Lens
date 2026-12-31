import ButtonsUI
import ComposableArchitecture
import SettingsUI
import SwiftUI
import SyntaxHighlightUI
import ThemeUI
import UpdaterClient

public struct GeneralSettingsView: View {
  @Bindable var store: StoreOf<GeneralSettings>

  @Environment(ThemeManager.self) private var themeManager
  @State private var codeColors: CodeColorSettings = .shared
  @AppStorage(TrafficListAppearance.alternatesRowsKey) private var alternatesRows = true
  @AppStorage(MouseWheelSettings.smoothScrollingKey) private var smoothScrolling: Bool = MouseWheelSettings.defaultEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(store: StoreOf<GeneralSettings>) {
    self.store = store
  }

  public var body: some View {
    @Bindable var themeManager = themeManager
    VStack(alignment: .leading, spacing: 24) {
      SettingsSection("Appearance") {
        LabeledContent("Theme") {
          Picker("Theme", selection: $themeManager.appearance) {
            ForEach(ThemeManager.AppearancePreference.allCases, id: \.self) { preference in
              Text(preference.label).tag(preference)
            }
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .fixedSize()
        }
        .settingsAnchor(.appearance)
        LabeledContent {
          Toggle("Alternate row backgrounds", isOn: $alternatesRows)
            .labelsHidden()
        } label: {
          SettingsRowLabel {
            Text("Alternate row backgrounds")
          } detail: {
            Text("Shades every other request in the traffic list, so a row is easy to follow across its columns.")
          }
        }
        .settingsAnchor(.alternatingRows)
        LabeledContent {
          Toggle("Smooth mouse wheel scrolling", isOn: reduceMotion ? .constant(false) : $smoothScrolling)
            .labelsHidden()
        } label: {
          SettingsRowLabel {
            Text("Smooth mouse wheel scrolling")
          } detail: {
            if reduceMotion {
              Text("Off while Reduce Motion is on.")
            }
          }
        }
        .disabled(reduceMotion)
        .settingsAnchor(.smoothScrolling)
        codeColorRow(.light)
          .settingsAnchor(.codeColors)
        codeColorRow(.dark)
        CodeColorPreview()
      } footer: {
        Text(
          "Xcode's themes on this Mac are listed, your own too. Only their text colors are used: code keeps Lens's background and font."
        )
        .settingsFootnote()
      }
      SettingsSection("Updates") {
        LabeledContent("Check for updates automatically") {
          Toggle("Check for updates automatically", isOn: $store.updates.checksAutomatically)
            .labelsHidden()
        }
        LabeledContent("Download and install automatically") {
          Toggle("Download and install automatically", isOn: $store.updates.downloadsAutomatically)
            .labelsHidden()
            .disabled(!store.updates.checksAutomatically)
        }
      }
      .settingsAnchor(.updates)
    }
    .toggleStyle(.lensSwitch)
    .controlSize(.small)
    .onAppear { codeColors.loadXcodeThemesOnce() }
    .task { await codeColors.loadXcodeThemes() }
    .task { await store.send(.task).finish() }
  }

  private func codeColorRow(_ mode: CodeColorTheme.Appearance) -> some View {
    let title: LocalizedStringKey = mode == .dark ? "Code colors in Dark mode" : "Code colors in Light mode"
    let themes = codeColors.themes(for: mode).filter { !$0.isLens }
    return LabeledContent(title) {
      Picker(title, selection: $codeColors[themeID: mode]) {
        Text(verbatim: "Lens").tag(CodeColorTheme.lens.id)
        if !themes.isEmpty {
          Section {
            ForEach(themes) { theme in
              Text(verbatim: theme.name).tag(theme.id)
            }
          } header: {
            Text(verbatim: "Xcode")
          }
        }
      }
      .labelsHidden()
      .fixedSize()
    }
  }
}
