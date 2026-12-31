import AlertUI
import ComposableArchitecture
import DesignTokens
import OnboardingIntroUI
import SetupClient
import SwiftUI
import ThemeUI

public struct CertificateStepContent: View {
  @Bindable var store: StoreOf<CertificateStep>
  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

  private var reduceMotion: Bool {
    SetupMotion.prefersReducedMotion(systemPreference: systemReduceMotion)
  }

  @State private var scrambledBytes: [Character] = .init("4A7F2C9EB10D6C33F28E51C3")

  private static let hexAlphabet: [Character] = Array("0123456789ABCDEF")

  public init(store: StoreOf<CertificateStep>) {
    self.store = store
  }

  private var installed: Bool {
    store.isTrusted
  }

  private var certificateAvailable: Bool {
    store.fingerprint != nil
  }

  private var isInstalling: Bool {
    store.isInstalling
  }

  public var body: some View {
    card
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .task { await store.send(.task).finish() }
      .lensAlert(
        isPresented: $store.showsProblem,
        title: "Certificate Problem",
        verbatimMessage: { store.loadError ?? store.installError ?? "" },
      )
  }

  private var footnote: (text: String, isProblem: Bool) {
    if store.loadError != nil {
      (
        String(
          localized: "The stored certificate failed to load — follow the recovery steps in the alert, then reopen this setup."
        ),
        true,
      )
    } else if store.installError != nil {
      (String(localized: "Trust wasn't granted — retry here or finish trusting in Settings → HTTPS."), true)
    } else {
      (String(localized: "You can remove trust anytime in Settings → HTTPS."), false)
    }
  }

  private var card: some View {
    ZStack(alignment: .topLeading) {
      docIcon
        .offset(x: 24, y: 24)

      Text("Lens Root CA")
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(titleInk)
        .offset(x: 76, y: 30)

      Text("Generated on this Mac · ECDSA P-256")
        .font(.system(size: 9))
        .foregroundStyle(metaGrey)
        .offset(x: 76, y: 50)

      fingerprintPill
        .offset(x: 24, y: 84)

      VStack(alignment: .leading, spacing: 12) {
        checkRow("Generated on this device", done: certificateAvailable)
        checkRow("Added to login Keychain", done: installed)
        checkRow("Trusted for SSL inspection", done: installed)
      }
      .offset(x: 24, y: 126)

      actionArea
        .offset(x: 24, y: 216)

      Text(footnote.text)
        .font(.system(size: 8.5))
        .foregroundStyle(footnote.isProblem ? Color(appHex: "#C94F3D") ?? .red : footnoteInk)
        .multilineTextAlignment(.center)
        .frame(width: 252)
        .offset(x: 24, y: 266)
    }
    .frame(width: 300, height: 312, alignment: .topLeading)
    .background(cardFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 18, style: .continuous)
        .strokeBorder(cardStroke, lineWidth: 1)
    }
    .shadow(color: .black.opacity(0.13), radius: 26, y: 12)
    .animation(.spring(response: 0.45, dampingFraction: 0.8), value: installed)
    .animation(.easeOut(duration: 0.2), value: isInstalling)
  }

  private var docIcon: some View {
    RoundedRectangle(cornerRadius: 6, style: .continuous)
      .fill(wellFill)
      .overlay {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .strokeBorder(wellStroke, lineWidth: 1)
      }
      .frame(width: 38, height: 48)
      .overlay(alignment: .topLeading) {
        VStack(alignment: .leading, spacing: 5.5) {
          docRule(width: 26)
          docRule(width: 26)
          docRule(width: 26)
          docRule(width: 14)
        }
        .padding(.leading, 6)
        .padding(.top, 8)
      }
      .overlay(alignment: .bottomTrailing) {
        sealBadge.offset(x: 8, y: 6)
      }
  }

  private func docRule(width: CGFloat) -> some View {
    Capsule()
      .fill(docRuleColor)
      .frame(width: width, height: 2.5)
  }

  private var sealBadge: some View {
    RoundedRectangle(cornerRadius: 6, style: .continuous)
      .fill(badgeFill)
      .overlay {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .strokeBorder(wellStroke, lineWidth: 1)
      }
      .overlay {
        LensMarkGlyph(height: 12)
      }
      .frame(width: 22, height: 22)
      .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
  }

  private var fingerprintPill: some View {
    RoundedRectangle(cornerRadius: 6, style: .continuous)
      .fill(wellFill)
      .frame(width: 252, height: 24)
      .overlay(alignment: .leading) {
        let bytesText = Text(verbatim: displayedBytes)
          .font(.system(size: 8, weight: .medium, design: .monospaced))
        Text("SHA-256   \(bytesText)")
          .font(.system(size: 8, weight: .medium))
          .foregroundStyle(pillInk)
          .lineLimit(1)
          .padding(.leading, 9)
      }
      .task { await scrambleBytes() }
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

  @ViewBuilder
  private var actionArea: some View {
    if installed {
      HStack(spacing: 6) {
        Image(systemName: "checkmark.circle.fill")
        Text("Installed & trusted")
      }
      .font(.system(size: 12.5, weight: .semibold))
      .foregroundStyle(Color.lensTextSuccess)
      .frame(width: 252, height: 38)
      .background(Color.lensFillSuccessWeak, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    } else {
      Button { store.send(.installButtonTapped) } label: {
        HStack(spacing: 6) {
          if isInstalling {
            ProgressView().controlSize(.small)
              .environment(\.colorScheme, isDark ? .light : .dark)
          } else {
            Image(systemName: "arrow.down")
              .font(.system(size: 11.5, weight: .semibold))
          }
          Text(isInstalling ? "Installing…" : "Install & Trust")
        }
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundStyle(LensInk.panel(colorScheme))
        .frame(width: 252, height: 38)
        .background(
          LensInk.primaryFill(hovered: false, scheme: colorScheme),
          in: RoundedRectangle(cornerRadius: 9, style: .continuous),
        )
      }
      .buttonStyle(.pressable)
      .allowsWindowActivationEvents(false)
      .disabled(isInstalling || !certificateAvailable)
    }
  }

  private var displayedBytes: String {
    reduceMotion ? fingerprintBytes : Self.pairs(of: scrambledBytes)
  }

  private func scrambleBytes() async {
    guard !reduceMotion else { return }
    while !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(Int.random(in: 60 ... 140)))
      var next = scrambledBytes
      for _ in 0 ..< Int.random(in: 2 ... 5) {
        let index = Int.random(in: 0 ..< next.count)
        next[index] = Self.hexAlphabet.randomElement() ?? "0"
      }
      scrambledBytes = next
    }
  }

  private var fingerprintBytes: String {
    guard let hex = store.fingerprint, hex.count >= 24 else { return "4A 7F 2C 9E B1 0D 6C 33 F2 8E 51 C3" }
    return Self.pairs(of: Array(hex.prefix(24)))
  }

  private static func pairs(of chars: [Character]) -> String {
    stride(from: 0, to: chars.count, by: 2)
      .map { String(chars[$0 ..< $0 + 2]) }
      .joined(separator: " ")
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

  private var wellFill: Color {
    isDark ? (Color(appHex: "#2A2A2E") ?? .gray) : (Color(appHex: "#F4F4F7") ?? .gray)
  }

  private var wellStroke: Color {
    isDark ? .white.opacity(0.1) : (Color(appHex: "#1B1B22") ?? .black).opacity(0.08)
  }

  private var badgeFill: Color {
    isDark ? (Color(appHex: "#2A2A2E") ?? .gray) : .white
  }

  private var docRuleColor: Color {
    isDark ? (Color(appHex: "#55555B") ?? .gray) : (Color(appHex: "#C9C9D2") ?? .gray)
  }

  private var titleInk: Color {
    isDark ? (Color(appHex: "#F2F2F4") ?? .white) : (Color(appHex: "#1B1B22") ?? .black)
  }

  private var metaGrey: Color {
    isDark ? .white.opacity(0.45) : (Color(appHex: "#8A8A92") ?? .gray)
  }

  private var pillInk: Color {
    isDark ? .white.opacity(0.55) : (Color(appHex: "#6B6B74") ?? .gray)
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

  private var footnoteInk: Color {
    isDark ? .white.opacity(0.4) : (Color(appHex: "#9A9AA0") ?? .gray)
  }
}
