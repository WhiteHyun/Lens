import AlertUI
import AppKit
import ComposableArchitecture
import DeviceSetupFeature
import LensFoundation
import OnboardingIntroUI
import ProxyEngine
import SwiftUI

public struct TicketStepsView<Theme: View>: View {
  @Bindable var store: StoreOf<OnboardingFeature>
  let onNext: () -> Void
  let onComplete: () -> Void
  let theme: () -> Theme

  @Environment(\.scenePhase) private var scenePhase

  public init(
    store: StoreOf<OnboardingFeature>,
    onNext: @escaping () -> Void,
    onComplete: @escaping () -> Void,
    @ViewBuilder theme: @escaping () -> Theme,
  ) {
    self.store = store
    self.onNext = onNext
    self.onComplete = onComplete
    self.theme = theme
  }

  private var step: OnboardingStep {
    store.step
  }

  public var body: some View {
    OnboardingScaffold(
      copyPages: copyPages,
      activePageIndex: activePageIndex,
      rightID: AnyHashable([AnyHashable(step), AnyHashable(store.guidePhase)]),
      right: { rightContent },
      direction: store.direction,
      primaryTitle: step == .welcome ? String(localized: "Get Started") : String(localized: "Next"),
      primaryEnabled: store.isPrimaryEnabled,
      primaryHelp: store.blockingRequirement?.detail,
      recoveryTitle: store.recoveryTitle,
      recoveryInProgress: store.isRecovering,
      showsBack: step != .certificate && step != .welcome,
      showsSkip: step.isSkippable,
      skipTitle: step == .systemProxy ? String(localized: "Only capture my devices") : String(localized: "Skip for now"),
      onBack: { store.send(.backButtonTapped) },
      onPrimary: {
        if step == .welcome {
          onComplete()
        } else {
          onNext()
        }
      },
      onSkip: { store.send(.skipButtonTapped) },
      onRecovery: { store.send(.recoveryButtonTapped) },
    )
    .onChange(of: scenePhase) {
      guard scenePhase == .active else { return }
      store.send(.sceneBecameActive)
    }
    .lensAlert(
      isPresented: $store.systemProxy.startError.isPresented,
      title: "Proxy Problem",
      verbatimMessage: { store.systemProxy.startError ?? "" },
    )
    .lensAlert(
      isPresented: $store.readinessError.isPresented,
      title: "Setup Problem",
      verbatimMessage: { store.readinessError ?? "" },
      onPrimary: { store.readinessError = nil },
    )
    .task { await store.send(.ticketStepsTask).finish() }
  }

  private var endpoint: ProxyEndpoint {
    store.endpoint
  }

  private var copyPages: [OnboardingCopyPage] {
    [
      OnboardingCopyPage(
        id: "certificate",
        title: String(localized: "Install the Lens\ncertificate."),
        subtitle: String(
          localized: "Install a certificate generated on this Mac to inspect HTTPS traffic. Its private key stays on your device."
        ),
      ),
      OnboardingCopyPage(
        id: "systemProxy",
        title: String(localized: "Route your traffic\nthrough Lens."),
        subtitle: String(
          localized: """
            Route this Mac's HTTP and HTTPS traffic through \(endpoint.displayAddress). \
            Lens restores your proxy settings when it quits. Only inspecting a phone or another device? \
            Skip this; you can turn it on later in Settings › Capture.
            """
        ),
      ),
      OnboardingCopyPage(
        id: "devices",
        title: String(localized: "Connect your\ndevices."),
        subtitle: String(
          localized: "Capture from a phone, simulator, or emulator. Pick a device and we'll guide you through its proxy and certificate setup."
        ),
      ),
      OnboardingCopyPage(
        id: "theme",
        title: String(localized: "Add some flair\nwith a theme."),
        subtitle: String(localized: "Make this workspace your own. Pick a color to personalize Lens."),
      ),
      OnboardingCopyPage(
        id: "welcome",
        title: String(localized: "Welcome to\nLens, \(firstName)."),
        subtitle: String(
          localized: "Here's your Lens Card. Show it off to the world or keep it to yourself.\n\nAnd with that, you're now ready to meet your traffic."
        ),
      ),
    ]
  }

  private var activePageIndex: Int {
    switch step {
    case .certificate: 0
    case .systemProxy: 1
    case .devicesSelect, .devicesGuide: 2
    case .theme: 3
    case .welcome: 4
    default: 0
    }
  }

  @ViewBuilder
  private var rightContent: some View {
    switch step {
    case .certificate:
      CertificateStepContent(store: store.scope(state: \.certificate, action: \.certificate))

    case .systemProxy:
      SystemProxyStepContent(store: store.scope(state: \.systemProxy, action: \.systemProxy))

    case .devicesSelect:
      DevicesSelectStepContent(selection: $store.selectedDevice.sending(\.deviceChosen))

    case .devicesGuide:
      if let firstCapture = store.scope(state: \.firstCapture, action: \.firstCapture) {
        FirstCaptureView(store: firstCapture)
      } else if let readiness = store.readiness {
        DevicesGuideStepContent(
          device: store.selectedDevice,
          phase: store.guidePhase,
          readiness: readiness,
          fallbackEndpoint: store.endpoint,
        )
      }

    case .theme:
      theme()

    case .welcome:
      WelcomeStepContent()

    default:
      EmptyView()
    }
  }

  private var firstName: String {
    let full = NSFullUserName()
    return full.split(separator: " ").first.map(String.init) ?? (full.isEmpty ? "there" : full)
  }
}
