import DesignTokens
import SwiftUI

public struct AndroidSettingsMockup: View {
  public enum Flow {
    case wifiProxy
    case certificateDownload
    case certificateInstall
  }

  struct Screen {
    var scroll: CGFloat = 0
    let content: AnyView

    init(scroll: CGFloat = 0, _ content: some View) {
      self.scroll = scroll
      self.content = AnyView(content)
    }
  }

  static let phoneSize: CGSize = .init(width: 220, height: 380)
  static let pageDotSize: CGFloat = 6

  public static let size: CGSize = .init(
    width: phoneSize.width,
    height: phoneSize.height + AppLayout.Padding.sm + pageDotSize,
  )

  let flow: Flow
  var networkName = "MyNetwork"
  var host = ""
  var port = ""
  var certificateAddress = ""
  var plays = true

  public init(
    flow: Flow,
    networkName: String = "MyNetwork",
    host: String = "",
    port: String = "",
    certificateAddress: String = "",
    plays: Bool = true,
  ) {
    self.flow = flow
    self.networkName = networkName
    self.host = host
    self.port = port
    self.certificateAddress = certificateAddress
    self.plays = plays
  }

  @State var currentScreen = 0
  @State var contentOffset: CGFloat = 0
  @State var tapHintVisible = false
  @State private var animationTask: Task<Void, Never>?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public var body: some View {
    let screens = screens
    let shownScreen = plays ? currentScreen % screens.count : screens.count - 1
    VStack(spacing: 0) {
      phoneFrame {
        ZStack {
          screens[shownScreen].content
            .id(shownScreen)
            .transition(
              reduceMotion
                ? .opacity
                : .asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .leading))
            )
        }
        .animation(.easeInOut(duration: 0.35), value: currentScreen)
      }

      HStack(spacing: 4) {
        ForEach(screens.indices, id: \.self) { index in
          Circle()
            .fill(index == shownScreen ? Color.accentColor : Color.secondary.opacity(0.3))
            .frame(width: Self.pageDotSize, height: Self.pageDotSize)
        }
      }
      .padding(.top, AppLayout.Padding.sm)
      .accessibilityHidden(true)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilitySummary)
    .onAppear {
      guard plays else {
        contentOffset = screens[shownScreen].scroll
        tapHintVisible = true
        return
      }
      animationTask = Task { await runAnimationLoop() }
    }
    .onDisappear {
      animationTask?.cancel()
      animationTask = nil
    }
  }

  var screens: [Screen] {
    switch flow {
    case .wifiProxy: wifiProxyScreens
    case .certificateDownload: certificateDownloadScreens
    case .certificateInstall: certificateInstallScreens
    }
  }

  private var accessibilitySummary: String {
    switch flow {
    case .wifiProxy: String(localized: "Animation of Android Settings: setting a manual proxy on the Wi-Fi network")
    case .certificateDownload: String(localized: "Animation of Chrome downloading the Lens certificate")
    case .certificateInstall: String(localized: "Animation of Android Settings: installing a CA certificate")
    }
  }

  @MainActor
  private func runAnimationLoop() async {
    while !Task.isCancelled {
      let screens = screens
      contentOffset = 0
      tapHintVisible = false
      try? await Task.sleep(for: .seconds(0.5))
      guard !Task.isCancelled else { return }

      let scroll = screens[currentScreen % screens.count].scroll
      if scroll > 0 {
        withAnimation(.easeInOut(duration: 0.8)) {
          contentOffset = scroll
        }
        try? await Task.sleep(for: .seconds(1.0))
        guard !Task.isCancelled else { return }
      }

      withAnimation(.easeIn(duration: 0.3)) {
        tapHintVisible = true
      }
      try? await Task.sleep(for: .seconds(2.2))
      guard !Task.isCancelled else { return }

      withAnimation(.easeIn(duration: 0.15)) {
        tapHintVisible = false
      }
      try? await Task.sleep(for: .seconds(0.2))
      guard !Task.isCancelled else { return }

      withAnimation(.easeInOut(duration: 0.35)) {
        currentScreen = (currentScreen + 1) % screens.count
        contentOffset = 0
      }
    }
  }
}

enum AndroidColors {
  static let surface: Color = dynamic(light: (0.957, 0.957, 0.980), dark: (0.071, 0.075, 0.086))
  static let container: Color = dynamic(light: (1, 1, 1), dark: (0.118, 0.122, 0.141))
  static let primary: Color = dynamic(light: (0.043, 0.341, 0.816), dark: (0.659, 0.780, 0.980))
  static let onPrimary: Color = dynamic(light: (1, 1, 1), dark: (0.024, 0.180, 0.435))

  private static func dynamic(
    light: (CGFloat, CGFloat, CGFloat),
    dark: (CGFloat, CGFloat, CGFloat),
  ) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
      let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
      return NSColor(red: value.0, green: value.1, blue: value.2, alpha: 1)
    })
  }
}
