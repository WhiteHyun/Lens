import AlertUI
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import DeviceSetupFeature
import LensFoundation
import ProxyApplyFeature
import ProxyControlClient
import ProxyEngine
import SettingsUI
import SetupClient
import Sharing
import SwiftUI
import UniformTypeIdentifiers

public struct HTTPSSettingsView: View {
  @Bindable var store: StoreOf<HTTPSSettingsFeature>

  @SharedReader(.proxyStatus) private var proxyStatus

  public init(store: StoreOf<HTTPSSettingsFeature>) {
    self.store = store
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      SettingsSection("HTTPS Inspection") {
        LabeledContent {
          Toggle("Inspect HTTPS traffic", isOn: $store.mitmEnabled)
            .labelsHidden()
            .toggleStyle(.lensSwitch)
        } label: {
          SettingsRowLabel {
            Text("Inspect HTTPS traffic")
          } detail: {
            Text("Decrypt HTTPS requests and responses using a local certificate authority (MITM).")
          }
        }
      } footer: {
        HStack(alignment: .firstTextBaseline) {
          Text("Apply and restart the proxy after changing HTTPS inspection.")
            .settingsFootnote()
          Spacer(minLength: 12)
          ProxyApplyButton(store: store.scope(state: \.apply, action: \.apply))
        }
      }
      .settingsAnchor(.httpsInspection)

      MacCertificateSection(store: store, isProxyRunning: isProxyRunning)
      SimulatorCertificateSection(store: store, isProxyRunning: isProxyRunning)

      SettingsDisclosure("Advanced", isExpanded: $store.showsAdvanced) {
        VStack(alignment: .leading, spacing: 24) {
          SettingsSection("Certificate Export") {
            LabeledContent("CA certificate") {
              HStack(spacing: 8) {
                if store.showsExportSuccess {
                  Text("Exported successfully").font(.caption).foregroundStyle(.green)
                }
                Button("Export…") { store.send(.exportButtonTapped) }
                  .disabled(!isProxyRunning)
              }
            }
          } footer: {
            Text("Export a PEM file for devices or applications with their own trust store.")
              .settingsFootnote()
            FailureNote(failure: store.failure, setting: .exportCertificate)
          }
          .settingsAnchor(.exportCertificate)
          CertificateRotationSection(store: store)
        }
        .padding(.top, 12)
      }
    }
    .controlSize(.small)
    .fileExporter(
      isPresented: $store.exportedPEM.isPresented,
      document: store.exportedPEM.map(PEMDocument.init),
      contentType: .lensPEM,
      defaultFilename: "LensCA.pem",
    ) { result in
      exportFinished(result)
    }
    .task { await store.send(.task).finish() }
    .onSettingRevealed(perform: settingRevealed)
    .onChange(of: isProxyRunning) { store.send(.proxyStatusChanged) }
  }

  private var isProxyRunning: Bool {
    proxyStatus == .running
  }

  private func settingRevealed(_ setting: SettingsDestination) {
    switch setting {
    case .exportCertificate, .rotateCertificate: store.send(.advancedRevealed)
    default: break
    }
  }

  private func exportFinished(_ result: Result<URL, any Error>) {
    switch result {
    case .success: store.send(.exportFinished(error: nil))
    case let .failure(error): store.send(.exportFinished(error: error.localizedDescription))
    }
  }
}

private struct FailureNote: View {
  let failure: HTTPSSettingsFeature.Failure?
  let setting: SettingsDestination

  var body: some View {
    if let failure, failure.setting == setting {
      Label(failure.message, systemImage: "exclamationmark.triangle")
        .foregroundStyle(.red)
        .font(.caption)
        .settingsTextInset()
    }
  }
}

private struct MacCertificateSection: View {
  let store: StoreOf<HTTPSSettingsFeature>
  let isProxyRunning: Bool

  var body: some View {
    let status = store.certificate.status
    let isBusy = store.certificate.isBusy
    let isUnknown = status == .unknown && store.certificate.isChecking
    SettingsSection("This Mac") {
      LabeledContent {
        HStack(spacing: 6) {
          if isBusy || isUnknown {
            ProgressView().controlSize(.small)
          }
          switch status {
          case .unknown:
            Text(isBusy || isUnknown ? "Checking…" : "Not checked").foregroundStyle(.secondary)
          case .notInstalled:
            Label("Not trusted", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
          case .installed:
            Label("Trusted", systemImage: "checkmark.circle").foregroundStyle(.green)
          case .mismatch:
            Label("Certificate changed", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
          case .error:
            Label("Needs attention", systemImage: "xmark.circle").foregroundStyle(.red)
          }
        }
      } label: {
        SettingsRowLabel {
          Text("Certificate trust")
        } detail: {
          if case let .error(message) = status {
            Text(message).foregroundStyle(.red)
          }
          if status == .mismatch {
            Text("The installed certificate does not match the current CA. Reinstall certificate trust.")
          }
        }
      }
    } footer: {
      HStack(alignment: .firstTextBaseline) {
        if !isProxyRunning {
          Text("Start the proxy to manage certificates.").settingsFootnote()
        } else if !store.mitmEnabled {
          Text("Enable HTTPS inspection to manage certificates.").settingsFootnote()
        }
        Spacer(minLength: 12)
        if status == .installed {
          Button("Remove Trust", role: .destructive) { store.send(.removeTrustButtonTapped) }
            .disabled(isBusy)
        } else {
          Button(status == .mismatch ? "Reinstall Certificate Trust" : "Trust Certificate") {
            store.send(.trustCertificateButtonTapped)
          }
          .allowsWindowActivationEvents(false)
          .disabled(!isProxyRunning || !store.mitmEnabled || isBusy)
        }
        WorkButton("Check Status", isEnabled: isProxyRunning && store.mitmEnabled && !isBusy) {
          await store.send(.checkStatusButtonTapped).finish()
          return true
        }
      }
      if status != store.failure.map({ .error($0.message) }) {
        FailureNote(failure: store.failure, setting: .macCertificate)
      }
    }
    .settingsAnchor(.macCertificate)
  }
}

private struct SimulatorCertificateSection: View {
  let store: StoreOf<HTTPSSettingsFeature>
  let isProxyRunning: Bool

  var body: some View {
    SettingsSection("iOS Simulator") {
      if store.simulator.isXcodeAvailable {
        simulatorRows
      } else {
        LabeledContent("Certificate", value: String(localized: "Xcode tools unavailable"))
      }
    } footer: {
      if store.simulator.isXcodeAvailable {
        simulatorActions
        FailureNote(failure: store.failure, setting: .simulatorCertificate)
      } else {
        Text("Install Xcode or Command Line Tools to manage simulator certificates.")
          .settingsFootnote()
      }
    }
    .settingsAnchor(.simulatorCertificate)
  }

  @ViewBuilder
  private var simulatorRows: some View {
    let simulator = store.simulator
    LabeledContent {
      HStack(spacing: 6) {
        if simulator.isBusy {
          ProgressView().controlSize(.small)
        }
        switch simulator.status {
        case .unknown:
          Text("Not checked").foregroundStyle(.secondary)
        case .noBootedDevice:
          Text("No running simulator").foregroundStyle(.secondary)
        case .notInstalled:
          Label("Not installed", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
        case .installed:
          Label("Installed", systemImage: "checkmark.circle").foregroundStyle(.green)
        case .error:
          Label("Needs attention", systemImage: "xmark.circle").foregroundStyle(.red)
        }
      }
    } label: {
      SettingsRowLabel {
        Text("Certificate")
      } detail: {
        if case let .error(message) = simulator.status {
          Text(message).foregroundStyle(.red)
        }
      }
    }
    ForEach(simulator.devices) { device in
      Label("\(device.name) (\(device.runtime))", systemImage: "iphone")
        .foregroundStyle(.secondary)
    }
  }

  private var simulatorActions: some View {
    let simulator = store.simulator
    return HStack(alignment: .firstTextBaseline) {
      Group {
        if !isProxyRunning {
          Text("Start the proxy to install simulator certificates.")
        } else if simulator.devices.isEmpty, simulator.status != .unknown {
          Text("Boot an iOS Simulator in Xcode to install the certificate.")
        } else {
          Text("Reinstall after resetting the simulator (Erase All Content and Settings).")
        }
      }
      .settingsFootnote()
      Spacer(minLength: 12)
      Button(simulator.status == .installed ? "Reinstall Certificate" : "Install Certificate") {
        store.send(.installSimulatorCertificateButtonTapped)
      }
      .allowsWindowActivationEvents(false)
      .disabled(!isProxyRunning || simulator.devices.isEmpty || simulator.isBusy)
      WorkButton("Refresh", isEnabled: !simulator.isBusy) { await refresh() }
    }
  }

  private func refresh() async -> Bool {
    await store.send(.refreshSimulatorsButtonTapped).finish()
    if case .error = store.simulator.status {
      return false
    }
    return true
  }
}

public struct DeviceConnectionSettingsView: View {
  @Bindable var store: StoreOf<HTTPSSettingsFeature>
  @SharedReader(.proxyStatus) private var proxyStatus

  public init(store: StoreOf<HTTPSSettingsFeature>) {
    self.store = store
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      SettingsSection("Device proxy setup") {
        ForEach(DeviceSetup.Device.allCases, id: \.self) { device in
          LabeledContent {
            Button("Set Up Device…") { store.send(.setUpDeviceButtonTapped(device)) }
              .accessibilityLabel("Set Up \(device.title)")
          } label: {
            Text(verbatim: device.title)
          }
        }
      } footer: {
        if proxyStatus != .running {
          Text("You can start the proxy in the setup guide.")
            .settingsFootnote()
        }
      }
      .settingsAnchor(.deviceSetup)

      SettingsSection("Certificate") {
        guides
      }
      .settingsAnchor(.deviceGuides)
    }
    .controlSize(.small)
    .sheet(item: $store.scope(state: \.deviceSetup, action: \.deviceSetup)) { deviceSetup in
      DeviceSetupView(store: deviceSetup)
        .buttonsIgnoreActivatingClick()
    }
    .task { await store.send(.devicesTask).finish() }
    .onSettingRevealed(perform: settingRevealed)
  }

  private func settingRevealed(_ setting: SettingsDestination) {
    if setting == .deviceGuides {
      store.send(.guidesRevealed)
    }
  }

  private var guides: some View {
    SettingsDisclosure("Certificate installation guides", isExpanded: $store.showsGuides) {
      VStack(alignment: .leading, spacing: 16) {
        if proxyStatus == .running, let endpoint = store.endpoint {
          Text("Open this address on a device on the same network:")
            .font(.caption).foregroundStyle(.secondary)
          Text("http://\(endpoint.urlAuthority)/cert")
            .font(.system(.body, design: .monospaced))
            .textSelection(.enabled)
        } else {
          Text("Start the proxy before connecting a device or downloading its certificate.")
            .font(.caption).foregroundStyle(.secondary)
        }
        SettingsDisclosure("iOS / iPadOS", isExpanded: $store.showsIOSGuide) {
          InstructionSteps([
            "Open the certificate download URL in Safari.",
            "Tap \"Allow\" when prompted to download the profile.",
            "Go to Settings > General > VPN & Device Management.",
            "Tap the downloaded profile and tap \"Install\".",
            "Go to Settings > General > About > Certificate Trust Settings.",
            "Enable full trust for the Lens CA certificate.",
          ])
        }
        SettingsDisclosure("Android", isExpanded: $store.showsAndroidGuide) {
          InstructionSteps([
            "Open the address above in Chrome with /ca.crt in place of /cert. Don't open the downloaded file.",
            "Go to Settings > Security & privacy > More security & privacy > Encryption & credentials.",
            "Tap \"Install a certificate\" > \"CA certificate\" > \"Install anyway\".",
            "Select the downloaded file in Downloads.",
            "Apps other than Chrome also need a debug network security config. Set Up Device shows it.",
          ])
        }
      }
      .padding(.top, 12)
    }
  }
}

private struct InstructionSteps: View {
  let steps: [LocalizedStringResource]

  init(_ steps: [LocalizedStringResource]) {
    self.steps = steps
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
        HStack(alignment: .top, spacing: 8) {
          Text("\(index + 1).")
            .fontWeight(.semibold)
            .frame(width: 24, alignment: .trailing)
          Text(step)
        }
      }
    }
    .padding(.top, 8)
  }
}

private struct CertificateRotationSection: View {
  @Bindable var store: StoreOf<HTTPSSettingsFeature>
  @State private var feedback: WorkFeedback = .init()

  var body: some View {
    SettingsSection("Certificate Authority") {
      VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
        Text(
          """
          Generate a new local root CA and discard the old one. Use this if \
          you suspect the existing CA's private key has been exposed.
          """
        )
        .font(.appCaption)
        .foregroundStyle(.secondary)

        Text("What rotation does automatically:")
          .font(.appCaption.weight(.semibold))
          .padding(.top, 2)
        bullet("Stops the proxy and deletes the on-disk CA key + cert.")
        bullet("Removes every \"Lens Development CA\" entry from your login Keychain.")
        bullet("Generates a fresh CA on the next start and prompts you to re-trust it.")
        bullet("Re-installs the new CA on any booted iOS Simulator.")

        Text("Manual cleanup required after rotation:")
          .font(.appCaption.weight(.semibold))
          .padding(.top, 4)
        bullet(
          """
          iOS / iPadOS devices: open Settings → General → VPN & Device \
          Management, remove the old Lens profile, then re-install the new CA.
          """
        )
        bullet(
          """
          Firefox and other apps with their own trust store (NSS): import the \
          new CA manually — system trust does not propagate.
          """
        )
        bullet(
          """
          MDM-managed Macs: ask your administrator to redistribute the new CA \
          if the old one was pushed via configuration profile.
          """
        )
      }
    } footer: {
      HStack(spacing: AppLayout.Padding.sm) {
        Spacer()
        Button(role: .destructive) { store.send(.rotateButtonTapped) } label: {
          WorkLabel("Rotate CA Now", working: "Rotating…", phase: store.isRotating ? .working : feedback.phase)
        }
      }
    }
    .settingsAnchor(.rotateCertificate)
    .onChange(of: store.isRotating) { rotatingChanged() }
    .lensAlert(
      isPresented: $store.confirmsRotation,
      title: "Rotate Certificate Authority?",
      message: {
        """
        This invalidates the existing CA. Connected clients will see TLS \
        errors until you re-trust the new CA. iOS devices and other browsers \
        will need the new CA installed manually. Continue?
        """
      },
      primaryTitle: "Rotate Now",
      primaryRole: .destructive,
      cancelTitle: "Cancel",
      onPrimary: { store.send(.rotationConfirmed) },
    )
    .lensAlert(
      isPresented: $store.rotationError.isPresented,
      title: "Rotation Failed",
      verbatimMessage: { store.rotationError ?? String(localized: "An unknown error occurred during rotation.") },
      onPrimary: { store.send(.rotationErrorDismissed) },
    )
  }

  private func rotatingChanged() {
    if !store.isRotating, store.rotationError == nil {
      feedback.finished()
    }
  }

  private func bullet(_ text: LocalizedStringResource) -> some View {
    HStack(alignment: .top, spacing: AppLayout.Padding.xs) {
      Text("•")
        .font(.appCaption)
        .foregroundStyle(.secondary)
      Text(text)
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct PEMDocument: FileDocument {
  static let readableContentTypes: [UTType] = [.lensPEM]

  let text: String

  init(_ text: String) {
    self.text = text
  }

  init(configuration _: ReadConfiguration) throws {
    throw CocoaError(.fileReadUnsupportedScheme)
  }

  func fileWrapper(configuration _: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: Data(text.utf8))
  }
}

extension UTType {
  fileprivate static let lensPEM = UTType(filenameExtension: "pem") ?? .data
}
