import AlertUI
import ButtonsUI
import ComposableArchitecture
import LensFoundation
import ProxyApplyFeature
import ProxyControlClient
import ProxyEngine
import ServiceManagement
import SettingsUI
import SetupClient
import Sharing
import SwiftUI

public struct CaptureSettingsView: View {
  @Bindable var store: StoreOf<CaptureSettingsFeature>
  @SharedReader(.proxyStatus) private var proxyStatus

  public init(store: StoreOf<CaptureSettingsFeature>) {
    self.store = store
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      SettingsSection("Proxy Server") {
        LabeledContent("Port") {
          TextField("Port", text: $store.portText)
            .labelsHidden()
            .frame(width: 100)
        }
        .settingsAnchor(.port)
      } footer: {
        HStack(alignment: .firstTextBaseline) {
          portNote
          Spacer(minLength: 12)
          ProxyApplyButton(store: store.scope(state: \.apply, action: \.apply))
            .disabled(!store.isPortValid)
        }
      }

      SettingsSection("This Mac") {
        LabeledContent {
          Toggle(
            "Route this Mac's traffic through Lens",
            isOn: $store.routesMacTraffic.sending(\.routesMacTrafficToggled),
          )
          .labelsHidden()
          .toggleStyle(.lensSwitch)
        } label: {
          SettingsRowLabel {
            Text("Route this Mac's traffic through Lens")
          } detail: {
            Text(
              """
              Sets this Mac's system proxy while Lens runs. Leave it off to capture only the phones and \
              other devices you point at Lens. The iOS Simulator needs it on.
              """
            )
          }
        }
      }
      .settingsAnchor(.macTraffic)

      SettingsSection("Capture Limits") {
        LabeledContent("Max Body Capture Size") {
          HStack {
            Text(formattedMaxSize)
              .foregroundStyle(.secondary)
            TextField("Bytes", text: $store.maxBodySizeText)
              .labelsHidden()
              .frame(width: 120)
              .multilineTextAlignment(.trailing)
          }
        }
      }
      .settingsAnchor(.bodyCaptureSize)

      inspectedHostsSection
        .settingsAnchor(.inspectedHosts)

      SettingsDisclosure("Advanced", isExpanded: $store.showsAdvanced) {
        VStack(alignment: .leading, spacing: 24) {
          SettingsSection("Network") {
            LabeledContent("Bind address") {
              TextField("Bind address", text: $store.configuration.bindAddress)
                .labelsHidden()
                .frame(width: 180)
            }
            LabeledContent {
              Button("Forget All") { store.send(.forgetDevicesButtonTapped) }
                .disabled(store.allowedDeviceCount == 0)
            } label: {
              SettingsRowLabel {
                Text("Allowed devices")
              } detail: {
                if store.allowedDeviceCount == 0 {
                  Text("None yet. Lens asks when a phone or another computer first uses its proxy.")
                } else {
                  Text("""
                    Devices allowed to use Lens’s proxy: \(store.allowedDeviceCount). Lens asks again after the proxy \
                    stops about a device macOS doesn’t let it recognize.
                    """)
                }
              }
            }
          }
          .settingsAnchor(.bindAddress)
          SettingsSection("System Proxy Helper") {
            if store.helper.isAvailable {
              helperActiveRow
            } else {
              helperInactiveRows
            }
          }
          .settingsAnchor(.helper)
        }
        .padding(.top, 12)
      }
    }
    .textFieldStyle(.roundedBorder)
    .controlSize(.small)
    .task { await store.send(.task).finish() }
    .onSettingRevealed(perform: settingRevealed)
    .lensAlert(
      isPresented: $store.routingError.isPresented,
      title: "System Proxy Problem",
      verbatimMessage: { store.routingError ?? "" },
      onPrimary: { store.send(.routingErrorDismissed) },
    )
    .lensAlert(
      isPresented: $store.helperError.isPresented,
      title: "Helper Tool Error",
      verbatimMessage: { store.helperError ?? String(localized: "An unknown error occurred.") },
      onPrimary: { store.send(.helperErrorDismissed) },
    )
  }

  private var portNote: some View {
    Group {
      switch store.state.portNote(isProxyRunning: proxyStatus == .running) {
      case .applies:
        Text("Apply and restart the proxy after changing its port, body limit or bind address.")
          .settingsFootnote()

      case .invalid:
        Text("Enter a port from 1 to 65535.")
          .foregroundStyle(.orange)
          .settingsFootnote()

      case let .stillListens(port, saved):
        Text("Lens still listens on \(String(port)). Apply to use \(String(saved)).")
          .settingsFootnote()
      }
    }
    .accessibilityIdentifier("settings.capture.portNote")
  }

  private func settingRevealed(_ setting: SettingsDestination) {
    if setting == .bindAddress || setting == .helper {
      store.send(.advancedRevealed)
    }
  }

  private func refreshHelper() async -> Bool {
    await store.send(.refreshHelperButtonTapped).finish()
    return true
  }

  private func uninstallHelper() async -> Bool {
    await store.send(.uninstallHelperButtonTapped).finish()
    return false
  }

  private var helperActiveRow: some View {
    HStack {
      Label("Helper tool is active", systemImage: "checkmark.circle")
        .foregroundStyle(.green)
      Spacer()
      if store.helper.registration == .installed {
        WorkButton("Uninstall", role: .destructive) { await uninstallHelper() }
      }
    }
  }

  @ViewBuilder
  private var helperInactiveRows: some View {
    switch store.helper.registration {
    case .notInstalled:
      #if DEBUG
      debugHelperInstallGuide
      #else
      releaseHelperInstallRow
      #endif

    case .requiresApproval:
      LabeledContent {
        HStack {
          Button("Open Login Items") {
            SMAppService.openSystemSettingsLoginItems()
          }
          WorkButton("Refresh Status") { await refreshHelper() }
        }
      } label: {
        SettingsRowLabel {
          Label("Approval required in System Settings", systemImage: "exclamationmark.triangle")
            .foregroundStyle(.orange)
        } detail: {
          Text("Go to System Settings > General > Login Items and allow Lens.")
        }
      }

    case .installed:
      HStack {
        Label("Helper tool is registered but not responding", systemImage: "exclamationmark.triangle")
          .foregroundStyle(.orange)
        Spacer()
        WorkButton("Refresh") { await refreshHelper() }
      }
    }
  }

  private var releaseHelperInstallRow: some View {
    LabeledContent {
      Button("Install Helper Tool") { store.send(.installHelperButtonTapped) }
        .allowsWindowActivationEvents(false)
    } label: {
      SettingsRowLabel {
        Label("Helper tool is not installed", systemImage: "xmark.circle")
          .foregroundStyle(.secondary)
      } detail: {
        Text("After installation, approve Lens in System Settings > General > Login Items.")
      }
    }
  }

  @ViewBuilder
  private var debugHelperInstallGuide: some View {
    LabeledContent {
      Label("DEBUG", systemImage: "hammer.fill")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(.orange, in: Capsule())
    } label: {
      SettingsRowLabel {
        Label("Helper tool is not loaded", systemImage: "xmark.circle")
          .foregroundStyle(.secondary)
      } detail: {
        Text(
          """
          SMAppService.register() requires Developer ID signing and does \
          not work in Xcode debug builds. Load the helper daemon manually \
          by running the following command in Terminal:
          """
        )
      }
    }

    HStack {
      Text("./load_helper.sh")
        .font(.system(.caption, design: .monospaced))
        .textSelection(.enabled)
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))

      CopyButton("Copy") { loadHelperCommand }
        .buttonStyle(.lensQuiet)
      WorkButton("Refresh Status") { await refreshHelper() }
    }
  }

  private var formattedMaxSize: String {
    ByteCountFormatter.string(
      fromByteCount: Int64(store.configuration.maxBodyCaptureSize),
      countStyle: .file,
    )
  }

  private var loadHelperCommand: String {
    #if DEBUG
    LoadHelperCommand.text()
    #else
    "./\(LoadHelperCommand.scriptName)"
    #endif
  }
}
