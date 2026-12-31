import AlertUI
import ButtonsUI
import Combine
import DesignTokens
import Sparkle
import SwiftUI
import UpdaterClient

struct CheckForUpdatesButton: View {
  let updater: SPUUpdater

  @State private var canCheckForUpdates = false

  var body: some View {
    let center = UpdateCenter.shared
    Button("Check for Updates…", action: center.checkForUpdates)
      .disabled(!canCheckForUpdates && !center.hasSession)
      // Sparkle: refuses new checks during an automatic download.
      .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheckForUpdates = $0 }
  }
}

struct UpdateDialog: View {
  let center: UpdateCenter
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      if center.confirmsRecording {
        heading("Stop Recording and Update?")
        Text("Lens is recording a session. Updating restarts Lens, so the recording stops and is saved to Sessions first.")
        actions {
          cancelButton
          primary("Stop and Update")
        }
      } else {
        content
      }
    }
    .font(.system(size: 13))
    .foregroundStyle(LensInk.color(scheme == .dark ? 0.8 : 1, scheme: scheme))
    .padding(.horizontal, AppLayout.Padding.xl)
    .padding(.top, 30)
    .padding(.bottom, 25)
    .lensDialogPanel(width: 426)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("update-dialog")
  }

  @ViewBuilder
  private var content: some View {
    switch center.phase {
    case .idle:
      EmptyView()

    case .permission:
      heading("Check for Updates Automatically?")
      Text("Lens can check for new versions in the background. You can change this in Settings.")
      actions {
        Button("Not Now") { center.answerPermission(false) }.lensDialogButton(role: .secondary, shortcut: .cancel)
        Button("Enable") { center.answerPermission(true) }.lensDialogButton(role: .primary, shortcut: primaryShortcut)
      }

    case .checking:
      heading("Checking for Updates…")
      progressBar(nil)
      actions { cancelButton }

    case let .offer(update, _):
      heading(update.isReadyToInstall ? "Ready to Update Lens" : "New Lens Version Available")
      if update.isReadyToInstall {
        Text("Lens \(update.version) is ready. Restart Lens to finish installing it.")
      } else {
        Text("Lens \(update.version) is available. You’re using \(currentVersion).")
      }
      Toggle("Automatic Updates", isOn: automaticUpdates)
        .toggleStyle(.lensSwitch)
        .controlSize(.small)
      actions {
        laterButton
        primary(update.isReadyToInstall ? "Restart and Update" : "Download Update")
      }

    case let .information(url, _):
      heading("New Lens Version Available")
      Text("Version \(center.version)")
      actions {
        laterButton
        if url?.scheme == "https" {
          primary("Learn More")
        }
      }

    case let .downloading(cancel):
      heading("Downloading Lens \(center.version)…")
      progressBar(center.progress)
      actions {
        if cancel != nil {
          cancelButton
        } else {
          hideButton
        }
      }

    case .extracting:
      heading("Preparing Lens \(center.version)…")
      progressBar(center.progress)
      actions { hideButton }

    case let .restarting(retry):
      heading("Restarting Lens…")
      progressBar(nil)
      actions {
        hideButton
        if retry != nil {
          primary("Retry Restart")
        }
      }

    case let .result(title, message, _):
      Text(verbatim: title).modifier(UpdateHeading())
      if !message.isEmpty {
        Text(verbatim: message).fixedSize(horizontal: false, vertical: true)
      }
      actions {
        Button("OK", action: center.cancel).lensDialogButton(role: .primary, shortcut: .return)
      }
    }
  }

  private var currentVersion: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
  }

  private var automaticUpdates: Binding<Bool> {
    Binding {
      center.preferences.updatesAutomatically
    } set: { enabled in
      var preferences = center.preferences
      preferences.updatesAutomatically = enabled
      center.setPreferences(preferences)
    }
  }

  private func heading(_ title: LocalizedStringResource) -> some View {
    Text(title).modifier(UpdateHeading())
  }

  private func progressBar(_ value: Double?) -> some View {
    HStack(spacing: AppLayout.Padding.md) {
      ProgressView(value: value)
        .progressViewStyle(.linear)
        .tint(LensInk.color(0.85, scheme: scheme))
        .accessibilityLabel("Update progress")
      if let value {
        Text(value, format: .percent.precision(.fractionLength(0)))
          .monospacedDigit()
      }
    }
  }

  private func actions(@ViewBuilder _ buttons: () -> some View) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Spacer(minLength: 0)
      buttons()
    }
    .padding(.top, AppLayout.Padding.md)
  }

  private var cancelButton: some View {
    Button("Cancel", action: center.cancel).lensDialogButton(role: .secondary, shortcut: .cancel)
  }

  private var laterButton: some View {
    Button("Later", action: center.cancel).lensDialogButton(role: .secondary, shortcut: .cancel)
  }

  private var hideButton: some View {
    Button("Hide", action: center.cancel).lensDialogButton(role: .secondary, shortcut: .cancel)
  }

  private func primary(_ title: LocalizedStringResource) -> some View {
    Button {
      Task { await center.accept() }
    } label: {
      Text(title)
    }
    .lensDialogButton(role: .primary, shortcut: primaryShortcut)
    .accessibilityIdentifier("update-primary")
  }

  private var primaryShortcut: AlertAction.Shortcut {
    center.opensByItself ? .none : .return
  }
}

private struct UpdateHeading: ViewModifier {
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    content
      .font(.system(size: 18, weight: .semibold))
      .foregroundStyle(LensInk.color(scheme: scheme))
      .fixedSize(horizontal: false, vertical: true)
  }
}
