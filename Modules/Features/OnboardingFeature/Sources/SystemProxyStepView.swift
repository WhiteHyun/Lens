import ButtonsUI
import ComposableArchitecture
import DesignTokens
import MotionUI
import OnboardingIntroUI
import ProxyEngine
import SetupClient
import SwiftUI
import ThemeUI

public struct SystemProxyStepContent: View {
  let store: StoreOf<SystemProxyStep>
  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

  public init(store: StoreOf<SystemProxyStep>) {
    self.store = store
  }

  private var reduceMotion: Bool {
    SetupMotion.prefersReducedMotion(systemPreference: systemReduceMotion)
  }

  public var body: some View {
    card
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .task { await store.send(.task).finish() }
  }

  private var card: some View {
    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(wireColor)
        .frame(width: 196, height: 2)
        .offset(x: 62, y: 40)

      if systemProxyOn, !reduceMotion {
        FlowDots(color: deep)
          .frame(width: 196, height: 12)
          .offset(x: 62, y: 35)
          .transition(.opacity)
      }

      macNode.offset(x: 42, y: 26)
      lensNode.offset(x: 145, y: 26)
      webNode.offset(x: 252, y: 24)

      nodeLabel("You").offset(x: 37, y: 58)
      Text("PROXY")
        .font(.system(size: 7.5, weight: .bold))
        .foregroundStyle(proxyLabelInk)
        .frame(width: 60)
        .offset(x: 130, y: 60)
      nodeLabel("Web").offset(x: 245, y: 58)

      routePill.offset(x: 60, y: 84)

      VStack(alignment: .leading, spacing: 11) {
        checkRow("Proxy listening on \(address)", done: listening)
        checkRow("Lens certificate trusted", done: certInstalled)
        checkRow("System proxy enabled", done: systemProxyOn)
      }
      .offset(x: 24, y: 124)

      toggleRow.offset(x: 24, y: 206)

      Text("A small helper manages the setting \u{2014} your proxy is restored the moment Lens quits.")
        .font(.system(size: 8.5))
        .lineSpacing(2)
        .foregroundStyle(footnoteInk)
        .frame(width: 272, alignment: .leading)
        .offset(x: 24, y: 264)

      Text("Prefer manual? Point a browser or iPhone Wi-Fi proxy at \(address) instead.")
        .font(.system(size: 8))
        .lineSpacing(1.5)
        .foregroundStyle(manualInk)
        .frame(width: 272, alignment: .leading)
        .offset(x: 24, y: 296)
    }
    .frame(width: 320, height: 330, alignment: .topLeading)
    .background(cardFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 18, style: .continuous)
        .strokeBorder(cardStroke, lineWidth: 1)
    }
    .shadow(color: .black.opacity(0.13), radius: 26, y: 12)
    .animation(.spring(response: 0.45, dampingFraction: 0.8), value: systemProxyOn)
    .animation(.spring(response: 0.45, dampingFraction: 0.8), value: listening)
  }

  private var macNode: some View {
    RoundedRectangle(cornerRadius: 4, style: .continuous)
      .fill(cardFill)
      .overlay {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .strokeBorder(nodeStroke, lineWidth: 1.6)
      }
      .frame(width: 30, height: 20)
      .overlay(alignment: .bottom) {
        Capsule()
          .fill(nodeStroke)
          .frame(width: 10, height: 3)
          .offset(y: 5)
      }
  }

  private var lensNode: some View {
    RoundedRectangle(cornerRadius: 8, style: .continuous)
      .fill(badgeFill)
      .overlay {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(wellStroke, lineWidth: 1)
      }
      .overlay {
        LensMarkGlyph(height: 16)
      }
      .frame(width: 30, height: 30)
      .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
  }

  private var webNode: some View {
    ZStack {
      Circle().strokeBorder(nodeStroke, lineWidth: 1.6)
      Ellipse()
        .strokeBorder(nodeStroke, lineWidth: 1)
        .frame(width: 12, height: 26)
      Rectangle()
        .fill(nodeStroke)
        .frame(width: 26, height: 1.2)
    }
    .frame(width: 26, height: 26)
  }

  private func nodeLabel(_ text: LocalizedStringResource) -> some View {
    Text(text)
      .font(.system(size: 8, weight: .medium))
      .foregroundStyle(metaGrey)
      .frame(width: 40)
  }

  private var routePill: some View {
    Capsule()
      .fill(wellFill)
      .frame(width: 200, height: 22)
      .overlay {
        Text("\(serviceLabel)  →  \(address)")
          .font(.system(size: 9.5, weight: .medium))
          .foregroundStyle(pillInk)
          .lineLimit(1)
      }
  }

  private func checkRow(_ text: LocalizedStringResource, done: Bool) -> some View {
    HStack(spacing: 9) {
      ZStack {
        if done {
          Circle().fill(green)
          Image(systemName: "checkmark")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(.white)
        } else {
          Circle().strokeBorder(pendingRing, lineWidth: 1.4)
        }
      }
      .frame(width: 15, height: 15)

      Text(text)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(done ? rowDoneInk : rowPendingInk)
    }
  }

  private var toggleRow: some View {
    RoundedRectangle(cornerRadius: 10, style: .continuous)
      .fill(toggleBoxFill)
      .frame(width: 272, height: 46)
      .overlay(alignment: .leading) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Enable System Proxy")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(toggleTitleInk)
          Text("Routes all traffic on this Mac.")
            .font(.system(size: 8.5))
            .foregroundStyle(toggleSubInk)
        }
        .padding(.leading, 14)
      }
      .overlay(alignment: .trailing) {
        switchControl.padding(.trailing, 12)
      }
  }

  private var switchControl: some View {
    Button {
      store.send(.toggleTapped)
    } label: {
      Capsule()
        .fill(systemProxyOn ? LensSwitchToggleStyle.onColor : trackOff)
        .frame(width: 36, height: 22)
        .overlay {
          Circle()
            .fill(.white)
            .frame(width: 18, height: 18)
            .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            .offset(x: systemProxyOn ? 7 : -7)
        }
    }
    .buttonStyle(.pressable)
    .allowsWindowActivationEvents(false)
    .accessibilityIdentifier("setup-system-proxy-toggle")
    .accessibilityLabel("Enable System Proxy")
    .accessibilityValue(systemProxyOn ? "On" : "Off")
    .disabled(store.isBusy)
    .opacity(store.isBusy ? 0.6 : 1)
  }

  private var address: String {
    store.endpoint?.displayAddress ?? "—"
  }

  private var serviceLabel: String {
    switch store.route.network {
    case .wifi: "Wi-Fi"
    case .ethernet: String(localized: "Ethernet")
    case .cellular: String(localized: "Cellular")
    case .other: String(localized: "Network")
    }
  }

  private var systemProxyOn: Bool {
    store.route.isSystemProxyEnabled
  }

  private var listening: Bool {
    store.route.isListening
  }

  private var certInstalled: Bool {
    store.isCertificateTrusted
  }

  private var isDark: Bool {
    colorScheme == .dark
  }

  private var deep: Color {
    theme?.accentDeep ?? ThemeManager.deepShade(of: ThemeManager.defaultAccentHex)
  }

  private var green: Color {
    Color(appHex: "#38A862") ?? .green
  }

  private var cardFill: Color {
    isDark ? (Color(appHex: "#1E1E21") ?? .black) : .white
  }

  private var cardStroke: Color {
    isDark ? .white.opacity(0.08) : (Color(appHex: "#1B1B22") ?? .black).opacity(0.05)
  }

  private var wireColor: Color {
    isDark ? (Color(appHex: "#3A3A40") ?? .gray) : (Color(appHex: "#E2E2E8") ?? .gray)
  }

  private var nodeStroke: Color {
    isDark ? .white.opacity(0.45) : (Color(appHex: "#9A9AA4") ?? .gray)
  }

  private var badgeFill: Color {
    isDark ? (Color(appHex: "#2A2A2E") ?? .gray) : .white
  }

  private var wellStroke: Color {
    isDark ? .white.opacity(0.1) : (Color(appHex: "#1B1B22") ?? .black).opacity(0.08)
  }

  private var wellFill: Color {
    isDark ? (Color(appHex: "#2A2A2E") ?? .gray) : (Color(appHex: "#F2F2F6") ?? .gray)
  }

  private var metaGrey: Color {
    isDark ? .white.opacity(0.45) : (Color(appHex: "#8A8A92") ?? .gray)
  }

  private var proxyLabelInk: Color {
    isDark ? (Color(appHex: "#9D8FF2") ?? .purple) : (Color(appHex: "#4B3FB0") ?? .purple)
  }

  private var pillInk: Color {
    isDark ? .white.opacity(0.6) : (Color(appHex: "#5A5A64") ?? .gray)
  }

  private var rowDoneInk: Color {
    isDark ? .white.opacity(0.85) : (Color(appHex: "#383838") ?? .black)
  }

  private var rowPendingInk: Color {
    isDark ? .white.opacity(0.5) : (Color(appHex: "#7A7A80") ?? .gray)
  }

  private var pendingRing: Color {
    isDark ? .white.opacity(0.2) : (Color(appHex: "#1B1B22") ?? .black).opacity(0.16)
  }

  private var toggleBoxFill: Color {
    isDark ? (Color(appHex: "#26262B") ?? .gray) : (Color(appHex: "#F6F6F9") ?? .gray)
  }

  private var toggleTitleInk: Color {
    isDark ? (Color(appHex: "#EDEDF0") ?? .white) : (Color(appHex: "#2A2A2E") ?? .black)
  }

  private var toggleSubInk: Color {
    isDark ? .white.opacity(0.45) : (Color(appHex: "#92929A") ?? .gray)
  }

  private var trackOff: Color {
    isDark ? (Color(appHex: "#45454C") ?? .gray) : (Color(appHex: "#D5D5DC") ?? .gray)
  }

  private var footnoteInk: Color {
    isDark ? .white.opacity(0.4) : (Color(appHex: "#9A9AA0") ?? .gray)
  }

  private var manualInk: Color {
    isDark ? .white.opacity(0.3) : (Color(appHex: "#ABABB2") ?? .gray)
  }
}

private struct FlowDots: View {
  let color: Color

  @Environment(\.ambientMotion) private var ambientMotion

  var body: some View {
    TimelineView(.animation(paused: !ambientMotion.isRunning)) { context in
      Canvas { graphics, size in
        let time = ambientMotion.time(at: context.date)
        for index in 0 ..< 3 {
          let phase = (time * 0.22 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
          let x = phase * size.width
          let fade = min(1, min(phase, 1 - phase) * 6)
          let dot = CGRect(x: x - 2.25, y: size.height / 2 - 2.25, width: 4.5, height: 4.5)
          graphics.opacity = fade
          graphics.fill(Path(ellipseIn: dot), with: .color(color))
        }
      }
    }
  }
}
