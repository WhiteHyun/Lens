import AlertUI
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import ProxyEngine
import QRCodeUI
import SwiftUI

public struct DeviceSetupView: View {
  @Bindable var store: StoreOf<DeviceSetup>
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase

  public init(store: StoreOf<DeviceSetup>) {
    self.store = store
  }

  public var body: some View {
    VStack(spacing: 0) {
      devicePicker
        .padding(.top, AppLayout.Padding.md)

      stepIndicator
        .padding(.top, AppLayout.Padding.md)
        .padding(.bottom, AppLayout.Padding.md)

      Divider()

      Group {
        if let blocker = store.blockingRequirement {
          notice(title: Text(verbatim: blocker.title), detail: Text(verbatim: blocker.detail)) {
            if let action = blocker.recoveryAction {
              Button(action.title) {
                store.send(.recoveryButtonTapped(action))
              }
              .disabled(store.isRecovering)
            }
          }
        } else {
          stepContent
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      Divider()

      navigationButtons
        .padding(AppLayout.Padding.lg)
    }
    .frame(width: 640, height: 600)
    .task { await store.send(.task).finish() }
    .onChange(of: scenePhase) {
      guard scenePhase == .active else { return }
      store.send(.sceneBecameActive)
    }
    .lensAlert(
      isPresented: $store.readinessError.isPresented,
      title: "Setup Problem",
      verbatimMessage: { store.readinessError ?? "" },
      onPrimary: { store.readinessError = nil },
    )
  }

  @ViewBuilder
  private var stepContent: some View {
    switch (store.step, store.device.isAndroid) {
    case (.proxy, false): configureProxyStep
    case (.download, false): downloadCertStep
    case (.install, false): installProfileStep
    case (.trust, false): trustCertStep
    case (.proxy, true): androidProxyStep
    case (.download, true): androidDownloadStep
    case (.install, true): androidInstallStep
    case (.trust, true): androidAppTrustStep
    case (.verify, _): verifyCaptureStep
    }
  }

  private var devicePicker: some View {
    Picker("Device", selection: $store.device.sending(\.deviceSelected)) {
      ForEach(DeviceSetup.Device.allCases, id: \.self) { device in
        Text(device.title).tag(device)
      }
    }
    .pickerStyle(.segmented)
    .labelsHidden()
    .fixedSize()
  }

  private var stepIndicator: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      ForEach(DeviceSetup.Step.allCases, id: \.self) { step in
        stepButton(step)

        if step != .verify {
          Rectangle()
            .fill(store.state.isDone(step) ? Color.green : Color.secondary.opacity(0.2))
            .frame(width: 20, height: 1)
        }
      }
    }
  }

  private func stepButton(_ step: DeviceSetup.Step) -> some View {
    let isCurrent = step == store.step
    let isDone = store.state.isDone(step)
    let isOpen = step.rawValue < store.step.rawValue || store.canAdvance
    return Button {
      store.send(.stepTapped(step), animation: .default)
    } label: {
      HStack(spacing: AppLayout.Padding.xs) {
        stepMark(step, isCurrent: isCurrent, isDone: isDone)
          .accessibilityHidden(true)
        Text(step.title(for: store.device))
          .font(.caption)
          .foregroundStyle(isCurrent || isDone ? .primary : .secondary)
      }
      .padding(.horizontal, AppLayout.Padding.xs)
      .padding(.vertical, AppLayout.Padding.xs)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .hoverHighlight(isActive: isOpen && !isCurrent)
    .disabled(!isOpen)
    .accessibilityValue(isDone ? Text("Done") : Text(verbatim: ""))
    .accessibilityAddTraits(isCurrent ? .isSelected : [])
  }

  @ViewBuilder
  private func stepMark(_ step: DeviceSetup.Step, isCurrent: Bool, isDone: Bool) -> some View {
    if isCurrent {
      Circle()
        .fill(Color.accentColor)
        .frame(width: 18, height: 18)
        .overlay {
          Text("\(step.rawValue + 1)")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
        }
    } else if isDone {
      Image(systemName: "checkmark.circle.fill")
        .foregroundStyle(.green)
        .font(.system(size: 16))
        .frame(width: 18, height: 18)
    } else {
      Circle()
        .stroke(.secondary.opacity(0.4), lineWidth: 1)
        .frame(width: 18, height: 18)
        .overlay {
          Text("\(step.rawValue + 1)")
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
        }
    }
  }

  private var configureProxyStep: some View {
    VStack(spacing: 0) {
      stepHeader(icon: "wifi", title: "Configure Wi-Fi Proxy")

      if let endpoint = store.endpoint {
        HStack(spacing: AppLayout.Padding.xl) {
          iOSSettingsMockup(flow: .proxySetup)

          VStack(spacing: AppLayout.Padding.md) {
            wifiPrerequisiteBanner

            Text("Set as Wi-Fi proxy on your iPhone")
              .font(.callout)
              .foregroundStyle(.secondary)

            serverPortCard(ip: endpoint.host, port: endpoint.port)

            copyButton(label: "Copy IP:Port", value: endpoint.displayAddress)
          }
          .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, AppLayout.Padding.xl)
        .padding(.vertical, AppLayout.Padding.md)
      }
    }
  }

  private var downloadCertStep: some View {
    VStack(spacing: 0) {
      stepHeader(icon: "arrow.down.doc", title: "Download Certificate")

      let certURL = store.endpoint.map { "http://\($0.urlAuthority)/cert" } ?? ""

      HStack(spacing: AppLayout.Padding.xl) {
        iOSSettingsMockup(flow: .certificateDownload)

        VStack(spacing: AppLayout.Padding.md) {
          Text("Scan this QR code with your iPhone camera")
            .font(.callout)
            .foregroundStyle(.secondary)

          QRCodeView(certURL, size: 150)
            .padding(AppLayout.Padding.sm)
            .background(.white, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
            .shadow(color: .black.opacity(0.05), radius: 4, y: 2)

          Text(certURL)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)

          copyButton(label: "Copy URL", value: certURL)

          Text("Tap \"Allow\" when prompted.")
            .font(.caption)
            .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
      }
      .padding(.horizontal, AppLayout.Padding.xl)
      .padding(.vertical, AppLayout.Padding.md)
    }
  }

  private var installProfileStep: some View {
    VStack(spacing: 0) {
      stepHeader(icon: "square.and.arrow.down", title: "Install Profile")

      HStack(spacing: AppLayout.Padding.xl) {
        iOSSettingsMockup(flow: .profileInstall)

        VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
          Text("Follow these steps on your iPhone:")
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)

          VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
            instructionStep(1, "Go to Settings → General")
            instructionStep(2, "Scroll down to \"VPN & Device Management\"")
            instructionStep(3, "Tap the downloaded Lens CA profile")
            instructionStep(4, "Tap \"Install\" and enter your passcode")
          }

          Spacer()

          HStack(spacing: AppLayout.Padding.xs) {
            Image(systemName: "info.circle")
              .foregroundStyle(.blue)
            Text("If you don't see \"VPN & Device Management\", make sure you completed the previous download step.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          .padding(AppLayout.Padding.sm)
          .background(.blue.opacity(0.05), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
        }
        .frame(maxWidth: .infinity)
      }
      .padding(.horizontal, AppLayout.Padding.xl)
      .padding(.vertical, AppLayout.Padding.md)
    }
  }

  private var trustCertStep: some View {
    VStack(spacing: 0) {
      stepHeader(icon: "checkmark.shield", title: "Trust Certificate")

      HStack(spacing: AppLayout.Padding.xl) {
        iOSSettingsMockup(flow: .certificateTrust)

        VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
          Text("Enable full trust for the Lens CA certificate:")
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)

          VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
            instructionStep(1, "Go to Settings → General → About")
            instructionStep(2, "Scroll to the bottom")
            instructionStep(3, "Tap \"Certificate Trust Settings\"")
            instructionStep(4, "Enable the toggle for \"Lens CA\"")
            instructionStep(5, "Tap \"Continue\" on the warning dialog")
          }

          Spacer()

          HStack(spacing: AppLayout.Padding.xs) {
            Image(systemName: "exclamationmark.triangle")
              .foregroundStyle(.orange)
            Text("This step is required for HTTPS traffic capture. Without it, only HTTP traffic will be visible.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          .padding(AppLayout.Padding.sm)
          .background(.orange.opacity(0.05), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
        }
        .frame(maxWidth: .infinity)
      }
      .padding(.horizontal, AppLayout.Padding.xl)
      .padding(.vertical, AppLayout.Padding.md)
    }
  }

  @ViewBuilder
  private var verifyCaptureStep: some View {
    if let firstCapture = store.scope(state: \.firstCapture, action: \.firstCapture) {
      VStack(spacing: 0) {
        stepHeader(icon: "checkmark.seal", title: "Verify Capture")
        FirstCaptureView(store: firstCapture)
      }
    } else if store.outdatedStep == .proxy {
      notice(
        title: Text("This Mac’s address has changed"),
        detail: Text("Set the new proxy address on the device, then verify."),
      ) { outdatedStepButton }
    } else {
      notice(
        title: Text("The Lens certificate has changed"),
        detail: Text("Install the new certificate on the device, then verify."),
      ) { outdatedStepButton }
    }
  }

  @ViewBuilder
  private var outdatedStepButton: some View {
    if let step = store.outdatedStep {
      Button("Back to \(step.title(for: store.device))") {
        store.send(.stepTapped(step), animation: .default)
      }
    }
  }

  private func notice(title: Text, detail: Text, @ViewBuilder button: () -> some View) -> some View {
    VStack(spacing: AppLayout.Padding.md) {
      Image(systemName: "exclamationmark.triangle.fill")
        .font(.system(size: AppLayout.IconSize.xl))
        .foregroundStyle(.orange)
      title
        .font(.title3.weight(.semibold))
      detail
        .multilineTextAlignment(.center)
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      button()
        .buttonStyle(.lensPrimary)
        .padding(.top, AppLayout.Padding.sm)
    }
    .padding(.horizontal, AppLayout.Padding.xl)
  }

  private var navigationButtons: some View {
    HStack {
      if store.step != .proxy, store.outdatedStep == nil {
        Button("Back") {
          store.send(.backButtonTapped, animation: .default)
        }
        .buttonStyle(.lensQuiet)
      }

      Spacer()

      if store.step != .verify {
        Button("Close") { dismiss() }
          .buttonStyle(.lensQuiet)
          .keyboardShortcut(.cancelAction)
        if store.canAdvance {
          Button("Next") {
            store.send(.nextButtonTapped, animation: .default)
          }
          .buttonStyle(.lensPrimary)
        }
      } else if store.isVerified {
        Button("Done") {
          dismiss()
        }
        .buttonStyle(.lensPrimary)
      } else {
        Button("Close") { dismiss() }
          .buttonStyle(.lensQuiet)
      }
    }
  }

  func stepHeader(icon: String, title: LocalizedStringResource) -> some View {
    Label(title, systemImage: icon)
      .font(.title2.weight(.semibold))
      .padding(.top, AppLayout.Padding.lg)
  }

  func serverPortCard(serverLabel: LocalizedStringResource = "Server", ip: String, port: Int) -> some View {
    VStack(spacing: AppLayout.Padding.xs) {
      HStack {
        Text(serverLabel)
          .font(.caption)
          .foregroundStyle(.secondary)
        Spacer()
        Text(ip)
          .font(.system(.body, design: .monospaced))
          .textSelection(.enabled)
      }
      Divider()
      HStack {
        Text("Port")
          .font(.caption)
          .foregroundStyle(.secondary)
        Spacer()
        Text(verbatim: "\(port)")
          .font(.system(.body, design: .monospaced))
          .textSelection(.enabled)
      }
    }
    .padding(AppLayout.Padding.sm)
    .background(.quaternary, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
  }

  private var wifiPrerequisiteBanner: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Image(systemName: "info.circle")
        .foregroundStyle(.blue)
      Text("Your iPhone and this Mac must be on the same Wi-Fi network.")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .padding(AppLayout.Padding.sm)
    .background(.blue.opacity(0.05), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
  }

  func copyButton(label: LocalizedStringResource, value: String) -> some View {
    CopyButton { value } content: { isCopied in
      CopyLabel(title: label, isCopied: isCopied)
        .frame(maxWidth: .infinity)
    }
    .buttonStyle(.lensQuiet)
  }

  func instructionStep(_ number: Int, _ text: LocalizedStringResource) -> some View {
    HStack(alignment: .top, spacing: AppLayout.Padding.sm) {
      Text("\(number).")
        .fontWeight(.semibold)
        .frame(width: 24, alignment: .trailing)
      Text(text)
    }
  }
}
