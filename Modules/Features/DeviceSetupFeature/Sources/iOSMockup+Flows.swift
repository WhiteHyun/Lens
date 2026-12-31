import SwiftUI

extension iOSSettingsMockup {
  var proxyScreens: [AnyView] {
    [
      AnyView(settingsMainScreen(highlight: "Wi-Fi")),
      AnyView(wifiListScreen),
      AnyView(wifiDetailScreen),
      AnyView(proxyConfigScreen),
    ]
  }

  var wifiListScreen: some View {
    iOSScreen(title: Text(verbatim: "Wi-Fi"), backTitle: Text("Settings")) {
      iOSSection {
        iOSToggleRow(label: Text(verbatim: "Wi-Fi"), isOn: true)
      }
      iOSSection(header: "MY NETWORKS") {
        iOSWiFiRow(name: "MyNetwork", connected: true, highlighted: true)
      }
      iOSSection(header: "OTHER NETWORKS") {
        iOSWiFiRow(name: "Office-5G", connected: false)
        iOSWiFiRow(name: "Guest", connected: false)
        iOSWiFiRow(name: "Starbucks_Free", connected: false)
      }
      tapIndicator("Tap ⓘ on your network")
    }
  }

  var wifiDetailScreen: some View {
    iOSScreen(title: Text(verbatim: "MyNetwork"), backTitle: Text(verbatim: "Wi-Fi")) {
      iOSSection {
        iOSDetailRow(label: "IP Address", value: Text(verbatim: "192.168.1.42"))
        iOSDetailRow(label: "Subnet Mask", value: Text(verbatim: "255.255.255.0"))
        iOSDetailRow(label: "Router", value: Text(verbatim: "192.168.1.1"))
      }
      scrollIndicator
      iOSSection(header: "HTTP PROXY") {
        iOSNavRow(
          label: "Configure Proxy",
          detail: LocalizedStringResource("ios.off", defaultValue: "Off"),
          highlighted: true,
        )
      }
      tapIndicator("Tap \"Configure Proxy\"")
    }
  }

  var proxyConfigScreen: some View {
    iOSScreen(title: Text("Configure Proxy"), backTitle: Text(verbatim: "MyNetwork")) {
      iOSSection {
        iOSSegmentRow(
          options: [
            String(localized: "ios.off", defaultValue: "Off"),
            String(localized: "Manual"),
            String(localized: "Automatic"),
          ],
          selected: 1,
        )
      }
      iOSSection {
        iOSInputRow(label: "Server", placeholder: "IP address", highlighted: true)
        iOSInputRow(label: "Port", placeholder: "Port number", highlighted: true)
      }
      tapIndicator("Enter Server & Port here")
    }
  }

  var certScreens: [AnyView] {
    [
      AnyView(safariDownloadScreen),
      AnyView(settingsMainScreen(highlight: String(localized: "General"))),
      AnyView(generalScreen(highlight: String(localized: "VPN & Device Management"))),
      AnyView(profileInstallScreen),
      AnyView(settingsMainScreen(highlight: String(localized: "General"))),
      AnyView(generalScreen(highlight: String(localized: "About"))),
      AnyView(aboutScreen),
      AnyView(certificateTrustScreen),
    ]
  }

  var safariDownloadScreen: some View {
    VStack(spacing: 0) {
      HStack {
        Spacer()
        Text("lens.proxy")
          .font(.system(size: 9))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 12)
          .padding(.vertical, 3)
          .background(.ultraThinMaterial, in: Capsule())
        Spacer()
      }
      .padding(.vertical, 6)

      Spacer()

      VStack(spacing: 10) {
        Image(systemName: "arrow.down.doc.fill")
          .font(.system(size: 28))
          .foregroundStyle(.blue)

        Text("This website is trying to download\na configuration profile.")
          .font(.system(size: 9))
          .multilineTextAlignment(.center)
          .foregroundStyle(.primary)

        Text("Do you want to allow this?")
          .font(.system(size: 8))
          .foregroundStyle(.secondary)

        VStack(spacing: 6) {
          iOSDialogButton(label: "Allow", style: .prominent, highlighted: true)
          iOSDialogButton(label: "Ignore", style: .cancel, highlighted: false)
        }
        .padding(.horizontal, 20)
      }
      .padding(16)
      .background(
        .regularMaterial,
        in: RoundedRectangle(cornerRadius: 14, style: .continuous),
      )
      .padding(.horizontal, 12)

      Spacer()
      tapIndicator("Tap \"Allow\"")
    }
    .background(iOSColors.systemGroupedBackground)
  }

  func generalScreen(highlight: String) -> some View {
    iOSScreen(title: Text("General"), backTitle: Text("Settings")) {
      iOSSection {
        iOSNavRow(label: "About")
        iOSNavRow(label: "Software Update")
      }
      iOSSection {
        iOSNavRow(label: "iPhone Storage")
        iOSNavRow(label: "Background App Refresh")
      }
      scrollIndicator
      iOSSection {
        iOSNavRow(
          label: "VPN & Device Management",
          highlighted: highlight == String(localized: "VPN & Device Management"),
        )
      }
      tapIndicator("Tap \"\(highlight)\"")
    }
  }

  var profileInstallScreen: some View {
    iOSScreen(title: Text("Install Profile"), backTitle: Text("General")) {
      Spacer().frame(height: 8)
      VStack(spacing: 6) {
        Image(systemName: "checkmark.shield.fill")
          .font(.system(size: 24))
          .foregroundStyle(.green)
        Text("Lens CA")
          .font(.system(size: 11, weight: .semibold))
        Text("Root Certificate")
          .font(.system(size: 9))
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 12)

      iOSSection {
        iOSDetailRow(label: "Signed", value: Text("Not Signed"))
        iOSDetailRow(label: "Contains", value: Text("Root Certificate"))
      }

      VStack(spacing: 6) {
        iOSDialogButton(label: "Install", style: .prominent, highlighted: true)
      }
      .padding(.horizontal, 12)
      .padding(.top, 8)

      tapIndicator("Tap \"Install\"")
    }
  }

  var aboutScreen: some View {
    iOSScreen(title: Text("About"), backTitle: Text("General")) {
      iOSSection {
        iOSDetailRow(label: "Name", value: Text(verbatim: "iPhone"))
        iOSDetailRow(label: "iOS Version", value: Text(verbatim: "18.3.2"))
        iOSDetailRow(label: "Model Name", value: Text(verbatim: "iPhone 16"))
      }
      scrollIndicator
      iOSSection {
        iOSNavRow(label: "Certificate Trust Settings", highlighted: true)
      }
      tapIndicator("Scroll to bottom, tap here")
    }
  }

  var certificateTrustScreen: some View {
    iOSScreen(title: Text("Certificate Trust Settings"), backTitle: Text("About")) {
      iOSSection(
        header: "ENABLE FULL TRUST FOR ROOT CERTIFICATES",
        footer: """
          Enabling full trust for a root certificate allows that certificate \
          to be used for TLS, providing secure connections to websites and servers.
          """,
      ) {
        iOSToggleRow(label: Text(verbatim: "Lens CA"), isOn: false, highlighted: true)
      }
      tapIndicator("Enable this toggle")
    }
  }

  var certDownloadScreens: [AnyView] {
    [
      AnyView(safariDownloadScreen)
    ]
  }

  var profileInstallScreens: [AnyView] {
    [
      AnyView(settingsMainScreen(highlight: String(localized: "General"))),
      AnyView(generalScreen(highlight: String(localized: "VPN & Device Management"))),
      AnyView(profileInstallScreen),
    ]
  }

  var certTrustScreens: [AnyView] {
    [
      AnyView(settingsMainScreen(highlight: String(localized: "General"))),
      AnyView(generalScreen(highlight: String(localized: "About"))),
      AnyView(aboutScreen),
      AnyView(certificateTrustScreen),
    ]
  }

  func settingsMainScreen(highlight: String) -> some View {
    iOSScreen(title: Text("Settings"), backTitle: nil) {
      iOSSection {
        iOSIconRow(
          icon: "wifi",
          iconBg: .blue,
          label: Text(verbatim: "Wi-Fi"),
          detail: Text(verbatim: "MyNetwork"),
          highlighted: highlight == "Wi-Fi",
        )
        iOSIconRow(
          icon: "antenna.radiowaves.left.and.right",
          iconBg: .green,
          label: Text("Cellular"),
          highlighted: false,
        )
        iOSIconRow(
          icon: "personalhotspot",
          iconBg: .green,
          label: Text("Personal Hotspot"),
          highlighted: false,
        )
      }
      if highlight != "Wi-Fi" {
        scrollIndicator
      }
      iOSSection {
        iOSIconRow(
          icon: "gear",
          iconBg: .gray,
          label: Text("General"),
          highlighted: highlight == String(localized: "General"),
        )
        iOSIconRow(
          icon: "hand.raised.fill",
          iconBg: .blue,
          label: Text("Privacy & Security"),
          highlighted: false,
        )
      }
      if highlight != "Wi-Fi" {
        tapIndicator("Tap \"\(highlight)\"")
      } else {
        tapIndicator("Tap \"Wi-Fi\"")
      }
    }
  }

  var safariScreens: [AnyView] {
    [
      AnyView(safariLoadingScreen),
      AnyView(safariLoadedScreen),
    ]
  }

  var safariLoadingScreen: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Image(systemName: "lock.fill")
          .font(.system(size: 8))
          .foregroundStyle(.secondary)
        Text("example.com")
          .font(.system(size: 11))
          .foregroundStyle(.primary)
        Spacer()
        Image(systemName: "arrow.clockwise")
          .font(.system(size: 10))
          .foregroundStyle(.blue)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(iOSColors.secondarySystemGroupedBackground)
      .clipShape(RoundedRectangle(cornerRadius: 8))
      .padding(.horizontal, 8)
      .padding(.top, 4)

      Spacer()

      ProgressView()
        .controlSize(.small)

      Text("Loading...")
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.top, 4)

      Spacer()
    }
    .background(iOSColors.systemGroupedBackground)
  }

  var safariLoadedScreen: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Image(systemName: "lock.fill")
          .font(.system(size: 8))
          .foregroundStyle(.green)
        Text("example.com")
          .font(.system(size: 11))
          .foregroundStyle(.primary)
        Spacer()
        Image(systemName: "textformat.size")
          .font(.system(size: 10))
          .foregroundStyle(.blue)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(iOSColors.secondarySystemGroupedBackground)
      .clipShape(RoundedRectangle(cornerRadius: 8))
      .padding(.horizontal, 8)
      .padding(.top, 4)

      VStack(alignment: .leading, spacing: 8) {
        Text("Example Domain")
          .font(.system(size: 14, weight: .bold))
        Rectangle()
          .fill(.secondary.opacity(0.2))
          .frame(height: 1)
        Text("This domain is for use in illustrative examples.")
          .font(.system(size: 10))
          .foregroundStyle(.secondary)
      }
      .padding(12)

      Spacer()

      HStack(spacing: 4) {
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 10))
          .foregroundStyle(.green)
        Text("Traffic captured by Lens")
          .font(.system(size: 9))
          .foregroundStyle(.green)
      }
      .padding(.bottom, 8)
    }
    .background(iOSColors.systemGroupedBackground)
  }
}
