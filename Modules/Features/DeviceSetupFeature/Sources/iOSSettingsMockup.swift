import DesignTokens
import SwiftUI

struct iOSSettingsMockup: View {
  enum Flow {
    case proxySetup
    case certificateInstall
    case certificateDownload
    case profileInstall
    case certificateTrust
    case safariVerify
  }

  let flow: Flow
  @State var currentScreen = 0
  @State var contentOffset: CGFloat = 0
  @State var pushDirection: Edge = .trailing
  @State var tapHintVisible = false
  @State var animationTask: Task<Void, Never>?

  var body: some View {
    let allScreens = screens
    VStack(spacing: 0) {
      phoneFrame {
        ZStack {
          allScreens[currentScreen]
            .id(currentScreen)
            .transition(.asymmetric(
              insertion: .move(edge: pushDirection),
              removal: .move(edge: pushDirection == .trailing ? .leading : .trailing),
            ))
        }
        .animation(.easeInOut(duration: 0.35), value: currentScreen)
      }

      stepDots
        .padding(.top, AppLayout.Padding.sm)
    }
    .onAppear {
      animationTask = Task { await runAnimationLoop() }
    }
    .onDisappear {
      animationTask?.cancel()
      animationTask = nil
    }
  }

  var stepDots: some View {
    HStack(spacing: 4) {
      ForEach(0 ..< totalScreens, id: \.self) { i in
        Circle()
          .fill(i == currentScreen ? Color.accentColor : Color.secondary.opacity(0.3))
          .frame(width: 6, height: 6)
      }
    }
  }

  var screens: [AnyView] {
    switch flow {
    case .proxySetup: proxyScreens
    case .certificateInstall: certScreens
    case .certificateDownload: certDownloadScreens
    case .profileInstall: profileInstallScreens
    case .certificateTrust: certTrustScreens
    case .safariVerify: safariScreens
    }
  }

  var totalScreens: Int {
    switch flow {
    case .proxySetup: 4
    case .certificateInstall: 8
    case .certificateDownload: 1
    case .profileInstall: 3
    case .certificateTrust: 4
    case .safariVerify: 2
    }
  }

  var scrollAmountForCurrentScreen: CGFloat {
    switch flow {
    case .proxySetup:
      switch currentScreen {
      case 2: 50
      default: 0
      }

    case .certificateInstall:
      switch currentScreen {
      case 2: 40
      case 6: 50
      default: 0
      }

    case .profileInstall:
      switch currentScreen {
      case 1: 40
      default: 0
      }

    case .certificateTrust:
      switch currentScreen {
      case 2: 50
      default: 0
      }

    case .certificateDownload:
      0

    case .safariVerify:
      0
    }
  }

  @MainActor
  func runAnimationLoop() async {
    while !Task.isCancelled {
      contentOffset = 0
      tapHintVisible = false
      try? await Task.sleep(for: .seconds(0.5))
      guard !Task.isCancelled else { return }

      let scrollAmount = scrollAmountForCurrentScreen
      if scrollAmount > 0 {
        withAnimation(.easeInOut(duration: 0.8)) {
          contentOffset = scrollAmount
        }
        try? await Task.sleep(for: .seconds(1.0))
        guard !Task.isCancelled else { return }
      }

      withAnimation(.easeIn(duration: 0.3)) {
        tapHintVisible = true
      }
      try? await Task.sleep(for: .seconds(2.0))
      guard !Task.isCancelled else { return }

      withAnimation(.easeIn(duration: 0.15)) {
        tapHintVisible = false
      }
      try? await Task.sleep(for: .seconds(0.2))
      guard !Task.isCancelled else { return }

      pushDirection = .trailing
      withAnimation(.easeInOut(duration: 0.35)) {
        currentScreen = (currentScreen + 1) % totalScreens
        contentOffset = 0
      }
    }
  }
}
