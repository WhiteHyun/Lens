import ButtonsUI
import DesignTokens
import DeviceSetupFeature
import LensFoundation
import OnboardingIntroUI
import ProxyEngine
import QRCodeUI
import SwiftUI

extension DevicesGuideStepContent {
  private var isEmulator: Bool {
    device == .androidEmulator
  }

  private var androidEndpoint: ProxyEndpoint {
    if isEmulator, readiness.endpoint == nil {
      return ProxyEndpoint(host: SetupReadiness.androidEmulatorHost, port: fallbackEndpoint.port)
    }
    return endpoint
  }

  private var androidCertificateURL: String {
    AndroidSetupSnippets.certificateURL(for: androidEndpoint)
  }

  private var androidNetworkName: String {
    isEmulator ? "AndroidWifi" : "MyNetwork"
  }

  private var androidScene: Int {
    min(max(phase, 0), 3)
  }

  @ViewBuilder
  var androidGuide: some View {
    if androidScene == 3 {
      androidColumn(width: 414) { androidAppTrustScene }
        .offset(y: 72)
    } else {
      androidMockup
        .offset(y: 66)
      androidColumn(width: 414 - AndroidSettingsMockup.size.width - 14) {
        switch androidScene {
        case 1: androidDownloadScene
        case 2: androidInstallScene
        default: androidProxyScene
        }
      }
      .offset(x: AndroidSettingsMockup.size.width + 14, y: 72)
    }
  }

  private var androidMockup: some View {
    let flow: AndroidSettingsMockup.Flow =
      switch androidScene {
      case 1: .certificateDownload
      case 2: .certificateInstall
      default: .wifiProxy
      }
    return AndroidSettingsMockup(
      flow: flow,
      networkName: androidNetworkName,
      host: androidEndpoint.host,
      port: "\(androidEndpoint.port)",
      certificateAddress: androidCertificateURL,
      plays: !reduceMotion,
    )
    .id(reduceMotion)
  }

  private func androidColumn(width: CGFloat, @ViewBuilder content: () -> some View) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        content()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(width: width, height: 388, alignment: .topLeading)
  }

  @ViewBuilder
  private var androidProxyScene: some View {
    if isEmulator {
      androidStep(
        1,
        "In Android\u{2019}s Settings app: Network & internet \u{2192} Internet \u{2192} the gear next to AndroidWifi \u{2192} the pencil \u{2192} Proxy: Manual.",
      )
    } else {
      androidStep(
        1,
        "In Settings: Network & internet \u{2192} Internet \u{2192} the gear next to your network \u{2192} the pencil \u{2192} Proxy: Manual.",
      )
    }
    let port = "\(androidEndpoint.port)"
    androidStep(2, "Proxy hostname \(androidEndpoint.host), Proxy port \(port). Save.")

    if isEmulator {
      androidCodeCard(
        title: Text("Or run one command"),
        code: AndroidSetupSnippets.proxyCommand(for: androidEndpoint),
      )
      androidNote(
        "10.0.2.2 is this Mac as the emulator sees it. It goes in Android\u{2019}s Settings, not the emulator window\u{2019}s own settings."
      )
      androidNote("To turn it off later: \(AndroidSetupSnippets.proxyOffCommand)")
    } else {
      androidNote("Your phone and this Mac must be on the same Wi-Fi network.")
      androidNote("Samsung: Settings \u{2192} Connections \u{2192} Wi-Fi \u{2192} gear \u{2192} View more \u{2192} Proxy.")
    }
  }

  @ViewBuilder
  private var androidDownloadScene: some View {
    if isEmulator {
      androidStep(3, "Open this address in Chrome in the emulator.")
      androidCodeCard(title: Text("Address"), code: androidCertificateURL)
      androidCodeCard(
        title: Text("Or run one command"),
        code: AndroidSetupSnippets.openCertificateCommand(url: androidCertificateURL),
      )
    } else {
      androidStep(3, "Scan with your phone\u{2019}s camera and open it in Chrome.")
      VStack(spacing: 7) {
        QRCodeView(androidCertificateURL, size: 96)
          .padding(6)
          .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        Text(verbatim: androidCertificateURL)
          .font(.system(size: 9, design: .monospaced))
          .foregroundStyle(stepInk)
          .lineLimit(1)
          .minimumScaleFactor(0.7)
          .textSelection(.enabled)
      }
      .padding(10)
      .frame(maxWidth: .infinity)
      .guideCard(isDark: isDark, ink: ink)
    }
    androidNote("Don\u{2019}t open the downloaded file. Android installs CA certificates only from Settings.")
  }

  @ViewBuilder
  private var androidInstallScene: some View {
    if isEmulator {
      androidStep(4, "Follow these steps in Settings on the emulator:")
    } else {
      androidStep(4, "Follow these steps in Settings on your phone:")
    }
    VStack(alignment: .leading, spacing: 7) {
      androidSubstep(1, "Open Security & privacy")
      androidSubstep(2, "More security & privacy \u{2192} Encryption & credentials")
      androidSubstep(3, "Install a certificate \u{2192} CA certificate")
      androidSubstep(4, "Tap \u{201C}Install anyway\u{201D} and unlock")
      androidSubstep(5, "Pick \(AndroidSetupSnippets.certificateFileName) in Downloads")
    }
    .padding(.leading, 26)
    androidNote(
      "Menus differ by maker and version. Searching Settings for \u{201C}CA certificate\u{201D} goes straight there."
    )
  }

  @ViewBuilder
  private var androidAppTrustScene: some View {
    androidStep(
      5,
      "Chrome trusts the certificate you installed. Other apps ignore it since Android 7 unless the app opts in, so add this to the app you are debugging. It applies to debug builds only. If Chrome is all you need, go on.",
    )
    androidCodeCard(
      title: Text(verbatim: AndroidSetupSnippets.networkSecurityConfigPath),
      code: AndroidSetupSnippets.networkSecurityConfig,
    )
    androidCodeCard(
      title: Text("AndroidManifest.xml, on <application>"),
      code: AndroidSetupSnippets.manifestAttribute,
    )
    androidNote(
      "Apps you can\u{2019}t rebuild, and apps that pin their certificates, stay encrypted.",
      icon: "exclamationmark.triangle",
      tint: .orange,
    )
  }

  private func androidStep(_ number: Int, _ text: LocalizedStringKey) -> some View {
    HStack(alignment: .top, spacing: 9) {
      ZStack {
        Circle()
          .fill(badgeFill(active: true))
        Text(verbatim: "\(number)")
          .font(.system(size: 9, weight: .bold))
          .foregroundStyle(badgeInk)
      }
      .frame(width: 17, height: 17)
      Text(text)
        .font(.system(size: 11.5))
        .lineSpacing(1.7)
        .foregroundStyle(stepInk)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 1)
      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .combine)
  }

  private func androidSubstep(_ number: Int, _ text: LocalizedStringKey) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      Text(verbatim: "\(number).")
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(titleInk)
        .frame(width: 12, alignment: .leading)
      Text(text)
        .font(.system(size: 10.5))
        .lineSpacing(1.2)
        .foregroundStyle(stepInk)
        .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
  }

  private func androidNote(
    _ text: LocalizedStringKey,
    icon: String = "info.circle",
    tint: Color? = nil,
  ) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      Image(systemName: icon)
        .font(.system(size: 9.5, weight: .medium))
        .foregroundStyle(tint ?? badgeInk)
        .accessibilityHidden(true)
      Text(text)
        .font(.system(size: 9.5))
        .lineSpacing(1.2)
        .foregroundStyle(stepInk)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
      Spacer(minLength: 0)
    }
  }

  private func androidCodeCard(title: Text, code: String) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        title
          .font(.system(size: 9.5, weight: .medium))
          .foregroundStyle(summaryInk)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
        Spacer(minLength: 0)
        CopyButton("Copy") { code }
          .font(.system(size: 9.5, weight: .medium))
          .foregroundStyle(badgeInk)
          .fixedSize()
          .buttonStyle(.pressable)
          .accessibilityLabel(Text("Copy \(title)"))
      }
      Text(verbatim: code)
        .font(.system(size: 9.5, design: .monospaced))
        .lineSpacing(1.5)
        .foregroundStyle(titleInk)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(9)
    .guideCard(isDark: isDark, ink: ink)
  }
}
