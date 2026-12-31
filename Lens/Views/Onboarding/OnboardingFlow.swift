import ComposableArchitecture
import DesignTokens
import MotionUI
import OnboardingFeature
import OnboardingIntroUI
import SwiftUI

struct OnboardingFlow: View {
  var chrome: (Bool) -> Void = { _ in }
  var dim: (Bool) -> Void = { _ in }
  var unpin: () -> Void = {
  }

  let onComplete: () -> Void
  let onIntroCompleted: () -> Void
  let isIntroReplay: Bool
  let introContentSize: NSSize
  let route: OnboardingRoute

  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

  private var reduceMotion: Bool {
    SetupMotion.prefersReducedMotion(systemPreference: systemReduceMotion)
  }

  @State private var store: StoreOf<OnboardingFeature>
  @State private var chromeRevealed = false
  @State private var hasStarted = false

  init(
    appState: AppState?,
    route: OnboardingRoute,
    introContentSize: NSSize = OnboardingWindowPresenter.contentSize,
    chrome: @escaping (Bool) -> Void = { _ in },
    dim: @escaping (Bool) -> Void = { _ in },
    unpin: @escaping () -> Void = {
    },
    onIntroCompleted: @escaping () -> Void = {
    },
    isIntroReplay: Bool = false,
    onComplete: @escaping () -> Void,
  ) {
    self.chrome = chrome
    self.dim = dim
    self.unpin = unpin
    self.route = route
    self.introContentSize = introContentSize
    self.onComplete = {
      if !isIntroReplay {
        AppTelemetry.track(.onboardingFinished)
      }
      onComplete()
    }
    self.onIntroCompleted = onIntroCompleted
    self.isIntroReplay = isIntroReplay
    _store = State(initialValue: Store(initialState: OnboardingFeature.State(step: route.requiredStep)) {
      OnboardingFeature()
    } withDependencies: {
      appState?.provideSetupDependencies(&$0)
    })
  }

  #if DEBUG
  static var debugInitialStep: OnboardingStep? {
    switch ProcessInfo.processInfo.environment["LENS_ONBOARDING_STEP"] {
    case "intro": .intro
    case "certificate": .certificate
    case "systemProxy": .systemProxy
    case "devicesSelect": .devicesSelect
    case "devicesGuide": .devicesGuide
    case "theme": .theme
    case "welcome": .welcome
    default: nil
    }
  }

  private static var debugGuidePhase: Int? {
    let environment = ProcessInfo.processInfo.environment
    guard let raw = environment["LENS_GUIDE_PHASE"], let phase = Int(raw) else { return nil }
    let lastPhase = environment["LENS_FIGMA_CAPTURE"] == "1" ? 3 : 2
    return min(max(phase, 0), lastPhase)
  }
  #endif

  private var stepIdentity: AnyHashable {
    store.step.isFullBleed ? AnyHashable(store.step) : AnyHashable("ticket")
  }

  var body: some View {
    ZStack {
      stepView
        .id(stepIdentity)
        .transition(.opacity)
    }
    .frame(
      width: introContentSize.width,
      height: introContentSize.height,
    )
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: stepIdentity)
    .overlay(alignment: .topLeading) {
      TrafficLightDots()
        .padding(.top, 18)
        .padding(.leading, 20)
        .opacity(chromeRevealed ? 1 : 0)
        .allowsHitTesting(false)
    }
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: chromeRevealed)
    .ignoresSafeArea()
    .ambientMotionFollowsWindow()
    .onChange(of: route.requiredStep) { _, requiredStep in
      store.send(.requiredStepChanged(requiredStep))
    }
    .onAppear {
      if !isIntroReplay, !hasStarted {
        hasStarted = true
        AppTelemetry.track(.onboardingStarted)
      }
      if store.step != .intro {
        chrome(true)
        chromeRevealed = true
        dim(false)
        unpin()
      }
      #if DEBUG
      if !isIntroReplay, let initial = Self.debugInitialStep {
        route.begin(at: initial)
        store.send(.requiredStepChanged(initial))
        if let phase = Self.debugGuidePhase {
          store.send(.binding(.set(\.guidePhase, phase)))
        }
        if initial != .intro {
          chrome(true)
          chromeRevealed = true
          dim(false)
          unpin()
        }
      }
      if
        let demoDevice = ProcessInfo.processInfo.environment["LENS_DEVICE_DEMO"]
          .flatMap(OnboardingDeviceKind.init(rawValue:)) {
        store.send(.deviceChosen(demoDevice))
      }
      let env = ProcessInfo.processInfo.environment
      if !isIntroReplay, env["LENS_AUTO_ADVANCE"] != nil {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { advance() }
      } else if !isIntroReplay, env["LENS_AUTO_BACK"] != nil {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { goBack() }
      }
      #endif
    }
  }

  @ViewBuilder
  private var stepView: some View {
    switch store.step {
    case .intro:
      IntroStepView(
        chrome: { revealed in
          chrome(revealed)
          chromeRevealed = revealed
        },
        dim: dim,
        onContinue: finishIntro,
      )

    case .certificate, .systemProxy, .devicesSelect, .devicesGuide, .theme, .welcome:
      TicketStepsView(store: store, onNext: advance, onComplete: onComplete) {
        OnboardingThemeStep()
      }
    }
  }

  private func advance() {
    if store.step == .intro {
      finishIntro()
      return
    }
    let step = store.step
    store.send(.nextButtonTapped)
    if step < store.step {
      AppTelemetry.track(.advanced(step))
    }
  }

  private func finishIntro() {
    guard !isIntroReplay else {
      onIntroCompleted()
      return
    }
    guard route.completeIntro() else { return }
    AppTelemetry.track(.advanced(.intro))
    store.send(.requiredStepChanged(route.requiredStep))
    dim(false)
    unpin()
    onIntroCompleted()
  }

  private func goBack() {
    store.send(.backButtonTapped)
  }

  private func skip() {
    store.send(.skipButtonTapped)
  }
}

struct TrafficLightDots: View {
  var body: some View {
    HStack(spacing: 8) {
      ForEach(0 ..< 3, id: \.self) { _ in
        Circle()
          .fill(Color(appHex: "#DCDCE3") ?? .gray)
          .frame(width: 12, height: 12)
      }
    }
  }
}
