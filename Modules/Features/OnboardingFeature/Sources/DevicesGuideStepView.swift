import DesignTokens
import LensFoundation
import OnboardingIntroUI
import ProxyEngine
import QRCodeUI
import SwiftUI
import ThemeUI

public struct DevicesGuideStepContent: View {
  public init(
    device: OnboardingDeviceKind,
    phase: Int = 0,
    readiness: SetupReadiness,
    fallbackEndpoint: ProxyEndpoint,
  ) {
    self.device = device
    self.phase = phase
    self.readiness = readiness
    self.fallbackEndpoint = fallbackEndpoint
  }

  let device: OnboardingDeviceKind
  var phase: Int = 0
  let readiness: SetupReadiness
  let fallbackEndpoint: ProxyEndpoint

  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.colorScheme) private var colorScheme
  @State private var activeGuideStep: Int?
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

  var reduceMotion: Bool {
    SetupMotion.prefersReducedMotion(systemPreference: systemReduceMotion)
  }

  public var body: some View {
    ZStack(alignment: .topLeading) {
      headerGlyph
        .offset(y: 2)
      Text(device.displayName)
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(titleInk)
        .offset(x: 26, y: 0)
      Text(summary)
        .font(.system(size: 10.5))
        .foregroundStyle(summaryInk)
        .offset(x: 26, y: 22)
      Rectangle()
        .fill(hairlineInk)
        .frame(width: 414, height: 1)
        .offset(y: 50)

      switch device {
      case .iosPhysical:
        IOSProxyReplay(host: host, portText: portText, phase: phase, activeStep: $activeGuideStep)
          .id(reduceMotion)
          .offset(y: 74)
        stepsColumn
          .offset(x: 204, y: 80)
        if phase == 1 {
          qrHeroCard
            .offset(x: 204, y: 146)
        }

      case .iosSimulator:
        stepsColumn
          .offset(x: 102, y: 80)

      case .androidEmulator, .androidPhysical:
        androidGuide
      }
    }
    .frame(width: 414, height: 474, alignment: .topLeading)
  }

  private var qrHeroCard: some View {
    VStack(spacing: 9) {
      QRCodeView(certURL, size: 96)
        .padding(6)
        .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      VStack(spacing: 2) {
        Text("Scan with your iPhone camera")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(titleInk)
        Text("The install link opens in Safari \u{2014} no typing.")
          .font(.system(size: 9))
          .foregroundStyle(stepInk)
      }
      .multilineTextAlignment(.center)
    }
    .padding(.vertical, 14)
    .frame(width: 210)
    .guideCard(isDark: isDark, ink: ink)
  }

  private var visibleSteps: [(number: Int, text: String)] {
    let all = steps
    guard device == .iosPhysical else {
      return all.enumerated().map { ($0 + 1, $1) }
    }
    switch phase {
    case 1: return [(3, all[2])]
    case 2: return [(4, all[3])]
    default: return [(1, all[0]), (2, all[1])]
    }
  }

  private var stepsColumn: some View {
    ZStack(alignment: .topLeading) {
      ForEach(Array(visibleSteps.enumerated()), id: \.element.number) { slot, step in
        let isActive = visibleSteps.count == 1 || activeGuideStep == step.number - 1
        ZStack {
          Circle()
            .fill(badgeFill(active: isActive))
          Text("\(step.number)")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(badgeInk)
        }
        .frame(width: 17, height: 17)
        .scaleEffect(isActive ? 1.18 : 1)
        .offset(y: CGFloat(slot) * 64)

        Text(step.text)
          .font(.system(size: 11.5))
          .lineSpacing(1.7)
          .foregroundStyle(stepInk)
          .frame(width: 184, alignment: .topLeading)
          .fixedSize(horizontal: false, vertical: true)
          .offset(x: 26, y: CGFloat(slot) * 64 + 1)
      }
    }
    .frame(width: 210, alignment: .topLeading)
    .animation(.spring(response: 0.35, dampingFraction: 0.7), value: activeGuideStep)
  }

  private var steps: [String] {
    switch device {
    case .iosPhysical:
      [
        String(localized: "Wi-Fi \u{2192} Configure Proxy \u{2192} Manual."),
        String(localized: "Server \(host), Port \(portText)."),
        String(localized: "Open \(certURL) in Safari \u{2192} install profile."),
        String(localized: "Settings \u{2192} General \u{2192} About \u{2192} Certificate Trust \u{2192} enable Lens CA."),
      ]

    case .iosSimulator:
      [
        String(localized: "Lens auto-installs its CA on booted simulators when the proxy starts."),
        String(localized: "If a simulator was offline, start the proxy again to retry the install."),
        String(localized: "Restart the simulator if HTTPS still shows as untrusted."),
      ]

    case .androidEmulator, .androidPhysical:
      []
    }
  }

  private var summary: LocalizedStringResource {
    switch device {
    case .iosPhysical: "Same Wi-Fi as this Mac, then proxy + trust."
    case .iosSimulator: "Runs on this Mac \u{2014} Lens sets it up automatically."
    case .androidPhysical: "Same Wi-Fi as this Mac, then proxy, certificate and your app."
    case .androidEmulator: "Runs on this Mac \u{2014} proxy at 10.0.2.2, then certificate and your app."
    }
  }

  private var host: String {
    endpoint.host
  }

  var endpoint: ProxyEndpoint {
    readiness.endpoint ?? fallbackEndpoint
  }

  private var portText: String {
    "\(endpoint.port)"
  }

  private var certURL: String {
    "http://\(ProxyEndpoint(host: host, port: endpoint.port).urlAuthority)/cert"
  }

  private var headerGlyph: some View {
    ZStack(alignment: .topLeading) {
      switch device {
      case .iosPhysical:
        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
          .strokeBorder(deep, lineWidth: 1.8)
          .frame(width: 14, height: 22)
          .offset(x: 4)

      case .androidPhysical:
        RoundedRectangle(cornerRadius: 3, style: .continuous)
          .strokeBorder(deep, lineWidth: 1.8)
          .frame(width: 13, height: 22)
          .offset(x: 4.5)
        RoundedRectangle(cornerRadius: 1)
          .fill(deep)
          .frame(width: 5, height: 1.4)
          .offset(x: 8.5, y: 3)

      case .iosSimulator:
        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
          .strokeBorder(deep, lineWidth: 1.8)
          .frame(width: 22, height: 17)
          .offset(y: 2.5)
        RoundedRectangle(cornerRadius: 2, style: .continuous)
          .fill(deep.opacity(0.35))
          .frame(width: 22, height: 5.5)
          .offset(y: 2.5)

      case .androidEmulator:
        RoundedRectangle(cornerRadius: 3, style: .continuous)
          .strokeBorder(deep, lineWidth: 1.8)
          .frame(width: 22, height: 15)
          .offset(y: 1.5)
        RoundedRectangle(cornerRadius: 1)
          .fill(deep)
          .frame(width: 7, height: 1.8)
          .offset(x: 7.5, y: 18)
      }
    }
    .frame(width: 22, height: 22, alignment: .topLeading)
  }

  private var deep: Color {
    theme?.accentDeep ?? ThemeManager.deepShade(of: ThemeManager.defaultAccentHex)
  }

  var isDark: Bool {
    colorScheme == .dark
  }

  var ink: Color {
    Color(appHex: "#1B1B22") ?? .black
  }

  var titleInk: Color {
    isDark ? (Color(appHex: "#F2F2F4") ?? .white) : ink
  }

  var summaryInk: Color {
    isDark ? .white.opacity(0.45) : (Color(appHex: "#808088") ?? .gray)
  }

  private var hairlineInk: Color {
    isDark ? .white.opacity(0.1) : ink.opacity(0.08)
  }

  var stepInk: Color {
    isDark ? .white.opacity(0.6) : (Color(appHex: "#525258") ?? .gray)
  }

  func badgeFill(active: Bool) -> Color {
    if active {
      deep.opacity(isDark ? 0.55 : 0.3)
    } else {
      deep.opacity(isDark ? 0.32 : 0.16)
    }
  }

  var badgeInk: Color {
    isDark ? .white.opacity(0.9) : deep
  }
}

extension View {
  func guideCard(isDark: Bool, ink: Color) -> some View {
    background(
      isDark ? (Color(appHex: "#1E1E21") ?? .black) : .white,
      in: RoundedRectangle(cornerRadius: 12, style: .continuous),
    )
    .overlay {
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(isDark ? .white.opacity(0.08) : ink.opacity(0.06), lineWidth: 1)
    }
    .shadow(color: .black.opacity(0.05), radius: 3, y: 1)
  }
}

private struct MockPalette {
  let isDark: Bool

  var bodyInk: Color {
    Color(appHex: "#101013") ?? .black
  }

  var screenBG: Color {
    isDark ? (Color(appHex: "#1B1B1E") ?? .black) : (Color(appHex: "#F2F2F7") ?? .white)
  }

  var screenInk: Color {
    isDark ? (Color(appHex: "#F2F2F4") ?? .white) : (Color(appHex: "#1B1B22") ?? .black)
  }

  var valueInk: Color {
    isDark ? .white.opacity(0.55) : (Color(appHex: "#85858C") ?? .gray)
  }

  var chevronInk: Color {
    isDark ? .white.opacity(0.3) : (Color(appHex: "#C7C7CC") ?? .gray)
  }

  var sectionInk: Color {
    isDark ? .white.opacity(0.45) : (Color(appHex: "#6D6D72") ?? .gray)
  }

  var cardBG: Color {
    isDark ? (Color(appHex: "#2A2A2E") ?? .black) : .white
  }

  var rowPress: Color {
    isDark ? .white.opacity(0.08) : (Color(appHex: "#1B1B22") ?? .black).opacity(0.07)
  }

  var separatorInk: Color {
    isDark ? .white.opacity(0.12) : (Color(appHex: "#E4E4E8") ?? .gray)
  }

  var navBlue: Color {
    isDark ? (Color(appHex: "#4C9AFF") ?? .blue) : (Color(appHex: "#3478F6") ?? .blue)
  }

  var toggleTrack: Color {
    isDark ? (Color(appHex: "#48484E") ?? .gray) : (Color(appHex: "#D5D5DC") ?? .gray)
  }

  var toggleOn: Color {
    isDark ? (Color(appHex: "#30D158") ?? .green) : (Color(appHex: "#34C759") ?? .green)
  }

  var keyboardBG: Color {
    isDark ? (Color(appHex: "#2D2D31") ?? .black) : (Color(appHex: "#D1D3D9") ?? .gray)
  }

  var keyBG: Color {
    isDark ? (Color(appHex: "#47474C") ?? .gray) : .white
  }

  var keyMutedBG: Color {
    isDark ? (Color(appHex: "#35353A") ?? .gray) : (Color(appHex: "#B9BBC4") ?? .gray)
  }

  var glassFill: Color {
    isDark ? .white.opacity(0.12) : .white.opacity(0.5)
  }

  var glassRimTop: Color {
    isDark ? .white.opacity(0.45) : .white.opacity(0.95)
  }

  var glassRimBottom: Color {
    isDark ? .white.opacity(0.05) : .white.opacity(0.25)
  }

  var touchFill: Color {
    isDark ? .white.opacity(0.25) : (Color(appHex: "#1B1B22") ?? .black).opacity(0.16)
  }

  var touchRing: Color {
    isDark ? .white.opacity(0.5) : (Color(appHex: "#1B1B22") ?? .black).opacity(0.32)
  }

  var homeBarInk: Color {
    isDark ? .white.opacity(0.85) : (Color(appHex: "#101013") ?? .black).opacity(0.85)
  }
}

private struct GlassChip<ChipShape: InsettableShape>: ViewModifier {
  let palette: MockPalette
  let shape: ChipShape

  func body(content: Content) -> some View {
    if #available(macOS 26.0, *) {
      content
        .glassEffect(.regular, in: shape)
    } else {
      content
        .background {
          shape
            .fill(palette.glassFill)
            .overlay {
              shape.strokeBorder(
                LinearGradient(
                  colors: [palette.glassRimTop, palette.glassRimBottom],
                  startPoint: .top,
                  endPoint: .bottom,
                ),
                lineWidth: 0.6,
              )
            }
            .shadow(color: .black.opacity(0.12), radius: 1.2, y: 0.6)
        }
    }
  }
}

private struct IOSProxyReplay: View {
  let host: String
  let portText: String
  var phase: Int = 0
  @Binding var activeStep: Int?

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

  private var reduceMotion: Bool {
    SetupMotion.prefersReducedMotion(systemPreference: systemReduceMotion)
  }

  private enum Screen: Int, Comparable {
    case root
    case wifi
    case detail
    case proxy

    static func < (lhs: Screen, rhs: Screen) -> Bool {
      lhs.rawValue < rhs.rawValue
    }
  }

  private static let ssid = "Home Wi-Fi"

  private static let detailScrolledOffset: CGFloat = -145

  private enum Keyboard {
    case hidden
    case symbols
    case numeric
  }

  private enum Field {
    case server
    case port
  }

  private enum Act {
    case settings
    case safari
    case trust
  }

  private enum SafariAlert {
    case download
    case downloaded
  }

  private enum TrustScreen {
    case about
    case certTrust
  }

  @State private var act: Act = .settings
  @State private var safariAlert: SafariAlert?
  @State private var trustScreen: TrustScreen = .about
  @State private var trustAlert = false
  @State private var trustOn = false
  @State private var screen: Screen = .root
  @State private var detailScroll: CGFloat = 0
  @State private var manual = false
  @State private var typedHost = ""
  @State private var typedPort = ""
  @State private var keyboard: Keyboard = .hidden
  @State private var saveEnabled = false
  @State private var savedManual = false
  @State private var caretField: Field?
  @State private var caretOn = true
  @State private var touch: CGPoint?
  @State private var pressedKey: String?

  private var palette: MockPalette {
    MockPalette(isDark: colorScheme == .dark)
  }

  private var ownerName: String {
    let full = NSFullUserName()
    return full.isEmpty ? "Lens User" : full
  }

  private var ownerInitials: String {
    let initials = ownerName.split(separator: " ").prefix(2).compactMap(\.first)
    return initials.isEmpty ? "L" : String(initials).uppercased()
  }

  var body: some View {
    let p = palette
    ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: 26, style: .continuous)
        .fill(p.bodyInk)
        .frame(width: 184, height: 400)
        .shadow(color: .black.opacity(0.22), radius: 22, y: 10)

      ZStack(alignment: .topLeading) {
        switch act {
        case .settings:
          ZStack(alignment: .topLeading) {
            rootScreen(p)
              .offset(x: slideX(of: .root))
            wifiScreen(p)
              .offset(x: slideX(of: .wifi))
            detailScreen(p)
              .offset(x: slideX(of: .detail))
            proxyScreen(p)
              .offset(x: slideX(of: .proxy))
          }
          .transition(.opacity)

        case .safari:
          safariScreen(p)
            .transition(.opacity)

        case .trust:
          ZStack(alignment: .topLeading) {
            aboutScreen(p)
              .offset(x: trustScreen == .certTrust ? -52 : 0)
            certTrustScreen(p)
              .offset(x: trustScreen == .certTrust ? 0 : 178)
          }
          .transition(.opacity)
        }

        statusBar(p)

        if let touch {
          Circle()
            .fill(p.touchFill)
            .stroke(p.touchRing, lineWidth: 1)
            .frame(width: 17, height: 17)
            .position(touch)
            .transition(.scale(scale: 0.5).combined(with: .opacity))
        }

        RoundedRectangle(cornerRadius: 2)
          .fill(p.homeBarInk)
          .frame(width: 60, height: 4)
          .offset(x: 57, y: 378)
      }
      .frame(width: 174, height: 390, alignment: .topLeading)
      .background(p.screenBG)
      .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
      .offset(x: 5, y: 5)
    }
    .frame(width: 184, height: 400, alignment: .topLeading)
    .task { await runReplay() }
    .task {
      guard !reduceMotion else { return }
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(530))
        guard !Task.isCancelled else { return }
        caretOn.toggle()
      }
    }
  }

  private func statusBar(_ p: MockPalette) -> some View {
    ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .fill(p.bodyInk)
        .frame(width: 50, height: 14)
        .offset(x: 62, y: 7)
      Text("9:41")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(p.screenInk)
        .offset(x: 16, y: 9)
      Text("\u{1F4F6} \u{1F50B}")
        .font(.system(size: 7))
        .offset(x: 138, y: 9)
    }
  }

  private func slideX(of target: Screen) -> CGFloat {
    if target == screen {
      0
    } else if target < screen {
      -52
    } else {
      178
    }
  }

  private func rootScreen(_ p: MockPalette) -> some View {
    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(p.screenBG)

      VStack(alignment: .leading, spacing: 0) {
        Text("Settings")
          .font(.system(size: 13, weight: .bold))
          .foregroundStyle(p.screenInk)
          .padding(.leading, 2)
          .frame(height: 18, alignment: .leading)
        Spacer().frame(height: 6)

        card(p) {
          HStack(spacing: 6) {
            ZStack {
              Circle()
                .fill(
                  LinearGradient(
                    colors: [Color(appHex: "#9A9AA4") ?? .gray, Color(appHex: "#6E6E78") ?? .gray],
                    startPoint: .top,
                    endPoint: .bottom,
                  )
                )
              Text(ownerInitials)
                .font(.system(size: 6, weight: .semibold))
                .foregroundStyle(.white)
            }
            .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
              Text(ownerName)
                .font(.system(size: 7.5, weight: .semibold))
                .foregroundStyle(p.screenInk)
                .lineLimit(1)
              Text("Apple Account, iCloud+, and more")
                .font(.system(size: 5))
                .foregroundStyle(p.valueInk)
            }
            Spacer(minLength: 2)
            Text("\u{203A}")
              .font(.system(size: 8, weight: .semibold))
              .foregroundStyle(p.chevronInk)
          }
          .padding(.horizontal, 8)
          .frame(height: 28)
        }
        Spacer().frame(height: 8)

        card(p) {
          rootRow(
            p,
            color: Color(appHex: "#F09A37") ?? .orange,
            symbol: "airplane",
            label: String(localized: "Airplane Mode"),
            hasToggle: true,
            chevron: false,
          )
          separator(p)
          rootRow(
            p,
            color: p.navBlue,
            symbol: "wifi",
            label: "Wi-Fi",
            value: Self.ssid,
            pressKey: "rootWifi",
          )
          separator(p)
          rootRow(
            p,
            color: p.navBlue,
            symbol: nil,
            textGlyph: "\u{16D2}",
            label: String(localized: "Bluetooth"),
            value: String(localized: "ios.on", defaultValue: "On"),
          )
          separator(p)
          rootRow(
            p,
            color: Color(appHex: "#65C466") ?? .green,
            symbol: "antenna.radiowaves.left.and.right",
            label: String(localized: "Cellular"),
          )
          separator(p)
          rootRow(
            p,
            color: Color(appHex: "#65C466") ?? .green,
            symbol: "battery.100",
            label: String(localized: "Battery"),
          )
        }
      }
      .padding(.horizontal, 8)
      .offset(y: 22)

      HStack(spacing: 3) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 6))
        Text("Search")
          .font(.system(size: 6.5))
      }
      .foregroundStyle(p.valueInk)
      .frame(width: 158, height: 16)
      .background(p.rowPress, in: Capsule())
      .offset(x: 8, y: 352)
    }
    .frame(width: 174, height: 390, alignment: .topLeading)
  }

  private func rootRow(
    _ p: MockPalette,
    color: Color,
    symbol: String?,
    textGlyph: String? = nil,
    label: String,
    value: String? = nil,
    hasToggle: Bool = false,
    chevron: Bool = true,
    pressKey: String? = nil,
  ) -> some View {
    HStack(spacing: 5) {
      ZStack {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
          .fill(color)
        if let symbol {
          Image(systemName: symbol)
            .font(.system(size: 5.5, weight: .semibold))
            .foregroundStyle(.white)
        } else if let textGlyph {
          Text(textGlyph)
            .font(.system(size: 6.5, weight: .bold))
            .foregroundStyle(.white)
        }
      }
      .frame(width: 11, height: 11)
      Text(label)
        .font(.system(size: 7.5))
        .foregroundStyle(p.screenInk)
      Spacer(minLength: 2)
      if let value {
        Text(value)
          .font(.system(size: 7.5))
          .foregroundStyle(p.valueInk)
      }
      if hasToggle {
        miniToggle(p, on: false)
      }
      if chevron {
        Text("\u{203A}")
          .font(.system(size: 7.5, weight: .semibold))
          .foregroundStyle(p.chevronInk)
      }
    }
    .padding(.horizontal, 8)
    .frame(height: 18)
    .background(pressKey != nil && pressedKey == pressKey ? p.rowPress : .clear)
  }

  private func wifiScreen(_ p: MockPalette) -> some View {
    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(p.screenBG)

      Text("Edit")
        .font(.system(size: 6.5, weight: .medium))
        .foregroundStyle(p.screenInk)
        .frame(width: 26, height: 14)
        .modifier(GlassChip(palette: p, shape: Capsule()))
        .offset(x: 140, y: 28)
      Text("\u{2039}")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(p.screenInk)
        .offset(y: -0.5)
        .frame(width: 14, height: 14)
        .modifier(GlassChip(palette: p, shape: Circle()))
        .offset(x: 8, y: 28)

      VStack(alignment: .leading, spacing: 0) {
        card(p) {
          ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .fill(p.navBlue)
            Image(systemName: "wifi")
              .font(.system(size: 8, weight: .semibold))
              .foregroundStyle(.white)
          }
          .frame(width: 16, height: 16)
          .padding(.leading, 10)
          .padding(.top, 9)
          Text("Wi-Fi")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(p.screenInk)
            .padding(.leading, 10)
            .frame(height: 18, alignment: .bottomLeading)
          Text("Connect to Wi-Fi, view available networks, and manage settings.")
            .font(.system(size: 5))
            .foregroundStyle(p.valueInk)
            .padding(.horizontal, 10)
            .frame(height: 16, alignment: .topLeading)
          separator(p)
            .padding(.top, 6)
          HStack {
            Text("Wi-Fi")
              .font(.system(size: 8))
              .foregroundStyle(p.screenInk)
            Spacer()
            miniToggle(p, on: true)
          }
          .padding(.horizontal, 10)
          .frame(height: 20)
          separator(p)
          networkRow(p, name: Self.ssid, connected: true, pressKey: "infoRow")
        }
        Spacer().frame(height: 8)
        sectionHeader(p, String(localized: "Other Networks"))
        card(p) {
          networkRow(p, name: "OfficeNet")
          separator(p)
          Text("Other...")
            .font(.system(size: 8))
            .foregroundStyle(p.screenInk)
            .padding(.horizontal, 10)
            .frame(height: 20, alignment: .leading)
        }
      }
      .padding(.horizontal, 8)
      .offset(y: 52)
    }
    .frame(width: 174, height: 390, alignment: .topLeading)
  }

  private func networkRow(
    _ p: MockPalette,
    name: String,
    connected: Bool = false,
    pressKey: String? = nil,
  ) -> some View {
    HStack(spacing: 4) {
      if connected {
        Text("\u{2713}")
          .font(.system(size: 7, weight: .semibold))
          .foregroundStyle(p.navBlue)
      }
      Text(name)
        .font(.system(size: 7.5, weight: connected ? .medium : .regular))
        .foregroundStyle(p.screenInk)
      Spacer(minLength: 2)
      Image(systemName: "lock.fill")
        .font(.system(size: 5.5))
        .foregroundStyle(p.screenInk.opacity(0.8))
      Image(systemName: "wifi")
        .font(.system(size: 6))
        .foregroundStyle(p.screenInk.opacity(0.8))
      Image(systemName: "info.circle")
        .font(.system(size: 8))
        .foregroundStyle(p.navBlue)
    }
    .padding(.horizontal, 10)
    .frame(height: 20)
    .background(pressKey != nil && pressedKey == pressKey ? p.rowPress : .clear)
  }

  private func detailScreen(_ p: MockPalette) -> some View {
    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(p.screenBG)

      VStack(alignment: .leading, spacing: 0) {
        card(p) {
          Text("Forget This Network")
            .font(.system(size: 8))
            .foregroundStyle(p.navBlue)
            .padding(.horizontal, 10)
            .frame(height: 20, alignment: .leading)
        }
        Spacer().frame(height: 8)
        card(p) {
          toggleRow(p, label: String(localized: "Auto-Join"), on: true)
          separator(p)
          row(
            p,
            label: String(localized: "ios.password", defaultValue: "Password"),
            value: "\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}",
          )
        }
        Spacer().frame(height: 8)
        card(p) {
          toggleRow(p, label: String(localized: "Low Data Mode"), on: false)
        }
        footnote(p, String(localized: "Low Data Mode pauses automatic updates and background tasks."))
        Spacer().frame(height: 4)
        card(p) {
          row(p, label: String(localized: "Private Wi-Fi Address"), value: String(localized: "Fixed"), chevron: true)
          separator(p)
          row(p, label: String(localized: "Wi-Fi Address"), value: "0A:CE:37:78:12:56")
        }
        footnote(p, String(localized: "A fixed private address reduces cross-network tracking."))
        Spacer().frame(height: 4)
        card(p) {
          toggleRow(p, label: String(localized: "Limit IP Address Tracking"), on: true)
        }
        footnote(p, String(localized: "Hide your IP address from known trackers in Mail and Safari."))
        Spacer().frame(height: 4)
        card(p) {
          row(p, label: String(localized: "Wi-Fi Type"), value: "Wi-Fi 6 (802.11ax)")
        }
        Spacer().frame(height: 8)
        sectionHeader(p, String(localized: "IPv4 Address"))
        card(p) {
          row(p, label: String(localized: "Configure IP"), value: String(localized: "Automatic"), chevron: true)
          separator(p)
          row(p, label: String(localized: "IP Address"), value: "192.168.0.12")
          separator(p)
          row(p, label: String(localized: "Subnet Mask"), value: "255.255.255.0")
          separator(p)
          row(p, label: String(localized: "Router"), value: "192.168.0.1")
        }
        Spacer().frame(height: 8)
        sectionHeader(p, String(localized: "IPv6 Address"))
        card(p) {
          row(p, label: String(localized: "IP Address"), value: "fe80::1815:3d83", chevron: true)
          separator(p)
          row(p, label: String(localized: "Router"))
        }
        Spacer().frame(height: 8)
        sectionHeader(p, "DNS")
        card(p) {
          row(p, label: String(localized: "Configure DNS"), value: String(localized: "Automatic"), chevron: true)
        }
        Spacer().frame(height: 8)
        sectionHeader(p, String(localized: "HTTP Proxy"))
        card(p) {
          row(
            p,
            label: String(localized: "Configure Proxy"),
            value: savedManual ? String(localized: "Manual") : String(localized: "ios.off", defaultValue: "Off"),
            chevron: true,
            pressKey: "proxyRow",
          )
        }
      }
      .padding(.horizontal, 8)
      .offset(y: 54 + detailScroll)

      Rectangle()
        .fill(p.screenBG)
        .frame(width: 174, height: 48)
      navBar(p, title: Self.ssid) { EmptyView() }
    }
    .frame(width: 174, height: 390, alignment: .topLeading)
    .clipped()
  }

  private func footnote(_ p: MockPalette, _ text: String) -> some View {
    Text(text)
      .font(.system(size: 5))
      .foregroundStyle(p.sectionInk)
      .lineLimit(1)
      .padding(.horizontal, 10)
      .padding(.top, 3)
      .frame(height: 13, alignment: .topLeading)
  }

  private func miniToggle(_ p: MockPalette, on: Bool) -> some View {
    ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        .fill(on ? p.toggleOn : p.toggleTrack)
      Circle()
        .fill(.white)
        .frame(width: 10.5, height: 10.5)
        .offset(x: on ? 10.25 : 1.25, y: 1.25)
    }
    .frame(width: 22, height: 13, alignment: .topLeading)
  }

  private func proxyScreen(_ p: MockPalette) -> some View {
    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(p.screenBG)

      navBar(p, title: String(localized: "Configure Proxy")) { saveButton(p) }

      VStack(alignment: .leading, spacing: 0) {
        card(p) {
          row(p, label: String(localized: "ios.off", defaultValue: "Off"), check: !manual)
          separator(p)
          row(p, label: String(localized: "Manual"), check: manual, pressKey: "manual")
          separator(p)
          row(p, label: String(localized: "Automatic"), check: false)
        }
        Spacer().frame(height: 8)
        if manual {
          card(p) {
            valueRow(p, label: String(localized: "Server"), value: typedHost, caret: caretField == .server, pressKey: "server")
            separator(p)
            valueRow(p, label: String(localized: "Port"), value: typedPort, caret: caretField == .port, pressKey: "port")
            separator(p)
            toggleRow(p, label: String(localized: "Authentication"))
          }
          .transition(.opacity.combined(with: .offset(y: -5)))
        }
      }
      .padding(.horizontal, 8)
      .offset(y: 56)

      keyboardLayer(p)
    }
    .frame(width: 174, height: 390, alignment: .topLeading)
    .clipped()
  }

  private func saveButton(_ p: MockPalette) -> some View {
    Text("Save")
      .font(.system(size: 7, weight: .semibold))
      .foregroundStyle(saveEnabled ? p.screenInk : p.valueInk.opacity(0.6))
      .frame(width: 30, height: 14)
      .modifier(GlassChip(palette: p, shape: Capsule()))
      .scaleEffect(pressedKey == "save" ? 0.88 : 1)
  }

  private func navBar(
    _ p: MockPalette,
    title: String,
    @ViewBuilder trailing: () -> some View,
  ) -> some View {
    ZStack(alignment: .topLeading) {
      Text("\u{2039}")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(p.screenInk)
        .offset(y: -0.5)
        .frame(width: 14, height: 14)
        .modifier(GlassChip(palette: p, shape: Circle()))
        .offset(x: 8, y: 28)

      Text(title)
        .font(.system(size: 8, weight: .semibold))
        .foregroundStyle(p.screenInk)
        .frame(width: 174)
        .offset(y: 31)

      trailing()
        .offset(x: 136, y: 28)
    }
  }

  private func sectionHeader(_ p: MockPalette, _ text: String) -> some View {
    Text(text)
      .font(.system(size: 6.5, weight: .medium))
      .foregroundStyle(p.sectionInk)
      .padding(.leading, 10)
      .frame(height: 12, alignment: .leading)
  }

  private func card(_ p: MockPalette, @ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 0, content: content)
      .background(p.cardBG)
      .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
  }

  private func separator(_ p: MockPalette) -> some View {
    Rectangle()
      .fill(p.separatorInk)
      .frame(height: 0.6)
      .padding(.leading, 10)
  }

  private func row(
    _ p: MockPalette,
    label: String,
    value: String? = nil,
    chevron: Bool = false,
    check: Bool = false,
    pressKey: String? = nil,
  ) -> some View {
    HStack(spacing: 3) {
      Text(label)
        .font(.system(size: 8))
        .foregroundStyle(p.screenInk)
      Spacer(minLength: 2)
      if let value {
        Text(value)
          .font(.system(size: 8))
          .foregroundStyle(p.valueInk)
      }
      if check {
        Text("\u{2713}")
          .font(.system(size: 8, weight: .semibold))
          .foregroundStyle(p.navBlue)
          .transition(.opacity)
      }
      if chevron {
        Text("\u{203A}")
          .font(.system(size: 8, weight: .semibold))
          .foregroundStyle(p.chevronInk)
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 20)
    .background(pressKey != nil && pressedKey == pressKey ? p.rowPress : .clear)
  }

  private func valueRow(
    _ p: MockPalette,
    label: String,
    value: String,
    caret: Bool,
    pressKey: String,
  ) -> some View {
    HStack(spacing: 0) {
      Text(label)
        .font(.system(size: 8))
        .foregroundStyle(p.screenInk)
      Spacer(minLength: 4)
      Text(value)
        .font(.system(size: 8))
        .foregroundStyle(p.screenInk)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
      if caret {
        Rectangle()
          .fill(p.navBlue)
          .frame(width: 1.2, height: 9)
          .opacity(caretOn ? 1 : 0)
          .padding(.leading, 0.5)
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 20)
    .background(pressedKey == pressKey ? p.rowPress : .clear)
  }

  private func toggleRow(
    _ p: MockPalette,
    label: String,
    on: Bool = false,
    pressKey: String? = nil,
  ) -> some View {
    HStack {
      Text(label)
        .font(.system(size: 8))
        .foregroundStyle(p.screenInk)
      Spacer()
      ZStack(alignment: .topLeading) {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(on ? p.toggleOn : p.toggleTrack)
        Circle()
          .fill(.white)
          .frame(width: 11, height: 11)
          .offset(x: on ? 11.5 : 1.5, y: 1.5)
      }
      .frame(width: 24, height: 14, alignment: .topLeading)
    }
    .padding(.horizontal, 10)
    .frame(height: 20)
    .background(pressKey != nil && pressedKey == pressKey ? p.rowPress : .clear)
  }

  @ViewBuilder
  private func keyboardLayer(_ p: MockPalette) -> some View {
    switch keyboard {
    case .hidden:
      EmptyView()

    case .symbols:
      symbolsKeyboard(p)
        .offset(y: 278)
        .transition(.move(edge: .bottom).combined(with: .opacity))

    case .numeric:
      numericKeyboard(p)
        .offset(y: 278)
        .transition(.opacity)
    }
  }

  private func symbolsKeyboard(_ p: MockPalette) -> some View {
    let row1: [String] = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
    let row2: [String] = ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\u{201D}"]
    let row3: [String] = [".", ",", "?", "!", "\u{2019}"]
    return VStack(spacing: 3) {
      HStack(spacing: 2) {
        ForEach(row1, id: \.self) { key(p, $0, width: 15) }
      }
      HStack(spacing: 2) {
        ForEach(row2, id: \.self) { key(p, $0, width: 15) }
      }
      HStack(spacing: 2) {
        key(p, "#+=", width: 20, muted: true)
        ForEach(row3, id: \.self) { key(p, $0, width: 21) }
        key(p, "\u{232B}", width: 20, muted: true)
      }
      HStack(spacing: 2) {
        key(p, "ABC", width: 26, muted: true)
        key(p, "space", width: 102)
        key(p, "\u{23CE}", width: 36, muted: true)
      }
    }
    .padding(.top, 5)
    .frame(width: 174, height: 112, alignment: .top)
    .background(p.keyboardBG)
    .overlay(alignment: .bottomLeading) {
      Image(systemName: "globe")
        .font(.system(size: 7))
        .foregroundStyle(p.screenInk.opacity(0.55))
        .padding(.leading, 10)
        .padding(.bottom, 6)
    }
  }

  private func key(_ p: MockPalette, _ label: String, width: CGFloat, muted: Bool = false) -> some View {
    Text(label)
      .font(.system(size: 5.5, weight: .medium))
      .foregroundStyle(p.screenInk)
      .frame(width: width, height: 17)
      .background(muted ? p.keyMutedBG : p.keyBG, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
      .shadow(color: .black.opacity(0.18), radius: 0.5, y: 0.5)
  }

  private func numericKeyboard(_ p: MockPalette) -> some View {
    let hints: [String: String] = [
      "2": "ABC",
      "3": "DEF",
      "4": "GHI",
      "5": "JKL",
      "6": "MNO",
      "7": "PQRS",
      "8": "TUV",
      "9": "WXYZ",
    ]
    let rows: [[String?]] = [
      ["1", "2", "3"],
      ["4", "5", "6"],
      ["7", "8", "9"],
      [nil, "0", "\u{232B}"],
    ]
    return ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(p.keyboardBG)
      ForEach(0 ..< 4) { rowIndex in
        ForEach(0 ..< 3) { column in
          if let digit = rows[rowIndex][column] {
            ZStack {
              RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(digit == "\u{232B}" ? p.keyMutedBG : p.keyBG)
                .shadow(color: .black.opacity(0.18), radius: 0.5, y: 0.5)
              VStack(spacing: 0) {
                Text(digit)
                  .font(.system(size: 8.5, weight: .medium))
                  .foregroundStyle(p.screenInk)
                if let hint = hints[digit] {
                  Text(hint)
                    .font(.system(size: 3.2, weight: .bold))
                    .kerning(0.4)
                    .foregroundStyle(p.screenInk.opacity(0.75))
                }
              }
            }
            .frame(width: 52, height: 20)
            .offset(x: CGFloat(4 + column * 57), y: CGFloat(4 + rowIndex * 24))
          }
        }
      }
    }
    .frame(width: 174, height: 112, alignment: .topLeading)
  }

  private func safariScreen(_ p: MockPalette) -> some View {
    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(p.screenBG)

      VStack(spacing: 6) {
        HStack(spacing: 3) {
          Text("\(host):\(portText)/cert")
            .font(.system(size: 6, design: .monospaced))
            .foregroundStyle(p.screenInk)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
          Image(systemName: "arrow.clockwise")
            .font(.system(size: 5, weight: .semibold))
            .foregroundStyle(p.valueInk)
        }
        .frame(width: 148, height: 18)
        .background(p.cardBG, in: Capsule())
        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)

        HStack(spacing: 26) {
          Image(systemName: "chevron.left")
          Image(systemName: "chevron.right")
          Image(systemName: "square.and.arrow.up")
          Image(systemName: "book")
          Image(systemName: "square.on.square")
        }
        .font(.system(size: 7))
        .foregroundStyle(p.navBlue)
      }
      .frame(width: 174)
      .offset(y: 330)

      if safariAlert != nil {
        Rectangle()
          .fill(.black.opacity(0.22))
          .transition(.opacity)
      }
      if safariAlert == .download {
        iosAlert(
          p,
          title: nil,
          message: String(
            localized: "This website is trying to download a configuration profile. Do you want to allow this?"
          ),
          buttons: [(String(localized: "Ignore"), false, nil), (String(localized: "Allow"), true, "allow")],
        )
        .transition(.scale(scale: 1.12).combined(with: .opacity))
      }
      if safariAlert == .downloaded {
        iosAlert(
          p,
          title: String(localized: "Profile Downloaded"),
          message: String(localized: "Review the profile in the Settings app if you want to install it."),
          buttons: [(String(localized: "Close"), true, "close")],
        )
        .transition(.scale(scale: 1.12).combined(with: .opacity))
      }
    }
    .frame(width: 174, height: 390, alignment: .topLeading)
    .clipped()
  }

  private func aboutScreen(_ p: MockPalette) -> some View {
    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(p.screenBG)
      navBar(p, title: String(localized: "About")) { EmptyView() }

      VStack(alignment: .leading, spacing: 0) {
        card(p) {
          row(p, label: String(localized: "Name"), value: "iPhone")
          separator(p)
          row(p, label: String(localized: "iOS Version"), value: "26.0")
          separator(p)
          row(p, label: String(localized: "Model Name"), value: "iPhone 17 Pro")
        }
        Spacer().frame(height: 8)
        card(p) {
          row(p, label: String(localized: "Certificate Trust Settings"), chevron: true, pressKey: "certTrust")
        }
      }
      .padding(.horizontal, 8)
      .offset(y: 54)
    }
    .frame(width: 174, height: 390, alignment: .topLeading)
  }

  private func certTrustScreen(_ p: MockPalette) -> some View {
    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(p.screenBG)
      navBar(p, title: String(localized: "Certificate Trust")) { EmptyView() }

      VStack(alignment: .leading, spacing: 0) {
        sectionHeader(p, String(localized: "Enable full trust for root certificates"))
        card(p) {
          toggleRow(p, label: "Lens Root CA", on: trustOn, pressKey: "trustToggle")
        }
      }
      .padding(.horizontal, 8)
      .offset(y: 54)

      if trustAlert {
        Rectangle()
          .fill(.black.opacity(0.22))
          .transition(.opacity)
        iosAlert(
          p,
          title: String(localized: "Root Certificate"),
          message: String(
            localized: """
              Warning: enabling this certificate for websites will allow third \
              parties to view private data sent to websites.
              """
          ),
          buttons: [(String(localized: "Cancel"), false, nil), (String(localized: "Continue"), true, "continue")],
        )
        .transition(.scale(scale: 1.12).combined(with: .opacity))
      }
    }
    .frame(width: 174, height: 390, alignment: .topLeading)
    .clipped()
  }

  private func iosAlert(
    _ p: MockPalette,
    title: String?,
    message: String,
    buttons: [(label: String, bold: Bool, pressKey: String?)],
  ) -> some View {
    VStack(spacing: 0) {
      VStack(spacing: 3) {
        if let title {
          Text(title)
            .font(.system(size: 7, weight: .semibold))
            .foregroundStyle(p.screenInk)
        }
        Text(message)
          .font(.system(size: 6))
          .foregroundStyle(title == nil ? p.screenInk : p.valueInk)
          .multilineTextAlignment(.center)
          .lineSpacing(1)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 9)
      Rectangle()
        .fill(p.separatorInk)
        .frame(height: 0.6)
      HStack(spacing: 0) {
        ForEach(Array(buttons.enumerated()), id: \.offset) { index, button in
          if index > 0 {
            Rectangle()
              .fill(p.separatorInk)
              .frame(width: 0.6)
          }
          Text(button.label)
            .font(.system(size: 7, weight: button.bold ? .semibold : .regular))
            .foregroundStyle(p.navBlue)
            .frame(maxWidth: .infinity)
            .frame(height: 17)
            .background(
              button.pressKey != nil && pressedKey == button.pressKey ? p.rowPress : .clear
            )
        }
      }
      .frame(height: 17)
    }
    .frame(width: 132)
    .background(p.cardBG, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
    .position(x: 87, y: 180)
  }

  private func runReplay() async {
    if reduceMotion {
      switch phase {
      case 1:
        act = .safari
        safariAlert = .download

      case 2:
        act = .trust
        trustScreen = .certTrust
        trustOn = true

      default:
        screen = .proxy
        detailScroll = Self.detailScrolledOffset
        manual = true
        typedHost = host
        typedPort = portText
        keyboard = .numeric
        saveEnabled = true
      }
      activeStep = nil
      return
    }

    switch phase {
    case 1: await safariLoop()
    case 2: await trustLoop()
    default: await settingsLoop()
    }
  }

  private func settingsLoop() async {
    while !Task.isCancelled {
      withAnimation(.easeOut(duration: 0.35)) {
        screen = .root
        detailScroll = 0
        manual = false
        savedManual = false
        saveEnabled = false
        keyboard = .hidden
        caretField = nil
        activeStep = 0
      }
      typedHost = ""
      typedPort = ""
      await pause(1.4)

      await tap(at: CGPoint(x: 87, y: 110), key: "rootWifi")
      withAnimation(.easeInOut(duration: 0.34)) { screen = .wifi }
      await pause(1.1)

      await tap(at: CGPoint(x: 152, y: 148), key: "infoRow")
      withAnimation(.easeInOut(duration: 0.34)) { screen = .detail }
      await pause(1.0)

      withAnimation(.easeOut(duration: 0.15)) {
        touch = CGPoint(x: 87, y: 302)
      }
      await pause(0.25)
      withAnimation(.easeInOut(duration: 0.95)) {
        touch = CGPoint(x: 87, y: 302 + Self.detailScrolledOffset)
        detailScroll = Self.detailScrolledOffset
      }
      await pause(1.05)
      withAnimation(.easeIn(duration: 0.22)) { touch = nil }
      await pause(0.45)

      await tap(at: CGPoint(x: 87, y: 366), key: "proxyRow")
      withAnimation(.easeInOut(duration: 0.34)) { screen = .proxy }
      await pause(1.2)

      await tap(at: CGPoint(x: 87, y: 86), key: "manual")
      withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { manual = true }
      await pause(0.9)

      withAnimation(.easeOut(duration: 0.2)) { activeStep = 1 }
      await tap(at: CGPoint(x: 87, y: 134), key: "server")
      caretField = .server
      withAnimation(.easeOut(duration: 0.3)) { keyboard = .symbols }
      await pause(0.5)
      for character in host {
        typedHost.append(character)
        await pause(0.07)
      }
      await pause(0.6)

      await tap(at: CGPoint(x: 87, y: 154), key: "port")
      caretField = .port
      withAnimation(.easeOut(duration: 0.25)) { keyboard = .numeric }
      await pause(0.45)
      for character in portText {
        typedPort.append(character)
        await pause(0.1)
      }
      withAnimation(.easeOut(duration: 0.25)) { saveEnabled = true }
      await pause(0.9)

      await tap(at: CGPoint(x: 151, y: 35), key: "save")
      withAnimation(.easeInOut(duration: 0.34)) {
        screen = .detail
        savedManual = true
        keyboard = .hidden
        caretField = nil
        activeStep = nil
      }
      await pause(2.4)
    }
  }

  private func safariLoop() async {
    act = .safari
    while !Task.isCancelled {
      withAnimation(.easeOut(duration: 0.3)) { safariAlert = nil }
      await pause(1.0)
      withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { safariAlert = .download }
      await pause(1.6)
      await tap(at: CGPoint(x: 120, y: 204), key: "allow")
      withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { safariAlert = .downloaded }
      await pause(1.8)
      await tap(at: CGPoint(x: 87, y: 202), key: "close")
      withAnimation(.easeOut(duration: 0.25)) { safariAlert = nil }
      await pause(1.4)
    }
  }

  private func trustLoop() async {
    act = .trust
    while !Task.isCancelled {
      withAnimation(.easeOut(duration: 0.35)) {
        trustScreen = .about
        trustAlert = false
        trustOn = false
      }
      await pause(1.3)
      await tap(at: CGPoint(x: 87, y: 133), key: "certTrust")
      withAnimation(.easeInOut(duration: 0.34)) { trustScreen = .certTrust }
      await pause(1.1)
      await tap(at: CGPoint(x: 87, y: 76), key: "trustToggle")
      withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { trustAlert = true }
      await pause(1.6)
      await tap(at: CGPoint(x: 120, y: 204), key: "continue")
      withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
        trustAlert = false
        trustOn = true
      }
      await pause(2.6)
    }
  }

  private func tap(at point: CGPoint, key: String) async {
    withAnimation(.easeOut(duration: 0.16)) {
      touch = point
      pressedKey = key
    }
    await pause(0.3)
    withAnimation(.easeIn(duration: 0.22)) {
      touch = nil
      pressedKey = nil
    }
    await pause(0.15)
  }

  private func pause(_ seconds: Double) async {
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
  }
}
