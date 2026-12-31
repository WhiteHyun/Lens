import AlertUI
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import ProxyEngine
import QRCodeUI
import SwiftUI

public struct FirstCaptureView: View {
  @Bindable var store: StoreOf<FirstCapture>

  public init(store: StoreOf<FirstCapture>) {
    self.store = store
  }

  public var body: some View {
    VStack(spacing: AppLayout.Padding.md) {
      switch store.display {
      case .preparing:
        ProgressView()
          .controlSize(.large)
        title(String(localized: "Preparing verification…"))
        detail(String(localized: "Lens is creating a new HTTP and HTTPS probe pair."))

      case let .running(run):
        runningContent(run)

      case .succeeded:
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 48))
          .foregroundStyle(.green)
        title(String(localized: "HTTPS capture verified"))
        detail(String(localized: "Lens matched this attempt's token and completed its decrypted HTTPS request and response."))
        if store.readiness.target == .androidEmulator || store.readiness.target == .androidPhysicalDevice {
          note(
            String(
              localized: "Browser verification passed. Apps with certificate pinning may still require a debug network security configuration."
            )
          )
        }

      case let .failed(run, failure):
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.system(size: 42))
          .foregroundStyle(.orange)
        title(failure.title)
        detail(failure.detail)
        progressRows(run)
        Button(store.state.recoveryAction(for: failure)?.title ?? failure.actionTitle) {
          store.send(.recoveryButtonTapped(failure))
        }
        .buttonStyle(.lensPrimary)
        .allowsWindowActivationEvents(false)
        .disabled(store.isRecovering)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(AppLayout.Padding.lg)
    .task { await store.send(.task).finish() }
    .lensAlert(
      isPresented: $store.recoveryError.isPresented,
      title: "Verification Problem",
      verbatimMessage: { store.recoveryError ?? "" },
      onPrimary: { store.recoveryError = nil },
    )
  }

  @ViewBuilder
  private func runningContent(_ run: FirstCaptureVerification.Run) -> some View {
    ProgressView()
      .controlSize(.large)
    title(store.opensPageOnDevice
      ? String(localized: "Open the verification page")
      : String(localized: "Verifying HTTPS capture…"))
    detail(runningDetail)

    if store.opensPageOnDevice {
      let url = run.probe.verificationPageURL(endpoint: run.context.endpoint)
      QRCodeView(url.absoluteString, size: 116)
        .padding(AppLayout.Padding.xs)
        .background(.white, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
      Text(url.absoluteString)
        .font(.system(.caption, design: .monospaced))
        .foregroundStyle(.secondary)
        .lineLimit(2)
        .textSelection(.enabled)
      CopyButton("Copy Verification URL") { url.absoluteString }
        .buttonStyle(.lensQuiet)
    }

    progressRows(run)
  }

  private func progressRows(_ run: FirstCaptureVerification.Run) -> some View {
    VStack(spacing: AppLayout.Padding.xs) {
      progressRow(title: "HTTP route", progress: run.http)
      progressRow(title: "HTTPS interception", progress: run.https)
    }
    .frame(maxWidth: 360)
  }

  private func progressRow(
    title: LocalizedStringResource,
    progress: FirstCaptureVerification.LegProgress,
  ) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: progressIcon(progress))
        .foregroundStyle(progressColor(progress))
        .frame(width: 18)
      Text(title)
        .font(.callout.weight(.medium))
      Spacer()
      Text(progressLabel(progress))
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .padding(.vertical, AppLayout.Padding.xs)
    .background(.quaternary, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm))
  }

  private func title(_ value: String) -> some View {
    Text(value)
      .font(.title3.weight(.semibold))
      .multilineTextAlignment(.center)
  }

  private func detail(_ value: String) -> some View {
    Text(value)
      .font(.callout)
      .foregroundStyle(.secondary)
      .multilineTextAlignment(.center)
      .frame(maxWidth: 420)
  }

  private func note(_ value: String) -> some View {
    Label(value, systemImage: "info.circle")
      .font(.caption)
      .foregroundStyle(.secondary)
      .padding(AppLayout.Padding.sm)
      .background(.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
      .frame(maxWidth: 420)
  }

  private var runningDetail: String {
    switch store.readiness.target {
    case .mac: String(localized: "Lens is sending one HTTP diagnostic request followed by an HTTPS interception request.")

    case .iOSSimulator: String(
        localized: "The verification page is opening in the booted Simulator. Keep Safari open until Lens finishes."
      )

    case .iOSPhysicalDevice: String(localized: "Scan this code with the configured iPhone, or paste the URL into Safari.")

    case .androidEmulator: String(localized: "Paste this URL into the configured emulator browser and keep the page open.")

    case .androidPhysicalDevice: String(localized: "Scan this code with the configured device, or paste the URL into Chrome.")
    }
  }

  private func progressIcon(_ progress: FirstCaptureVerification.LegProgress) -> String {
    switch progress {
    case .pending: "circle"
    case .requestSeen: "ellipsis.circle"
    case .completed: "checkmark.circle.fill"
    case .failed: "xmark.circle.fill"
    }
  }

  private func progressColor(_ progress: FirstCaptureVerification.LegProgress) -> Color {
    switch progress {
    case .pending: .secondary
    case .requestSeen: .blue
    case .completed: .green
    case .failed: .red
    }
  }

  private func progressLabel(_ progress: FirstCaptureVerification.LegProgress) -> String {
    switch progress {
    case .pending: String(localized: "Waiting")
    case .requestSeen: String(localized: "Request seen")
    case let .completed(statusCode): "HTTP \(statusCode)"
    case .failed: String(localized: "Failed")
    }
  }
}
