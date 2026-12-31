import SwiftUI

extension AndroidSettingsMockup {
  var wifiProxyScreens: [Screen] {
    [
      Screen(settingsHome(highlight: String(localized: "Network & internet"))),
      Screen(networkAndInternetScreen),
      Screen(internetScreen),
      Screen(networkDetailsScreen),
      Screen(editNetworkScreen),
    ]
  }

  func settingsHome(highlight: String) -> some View {
    androidScreen(title: "Settings", showsBack: false) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
        Text("Search settings")
        Spacer()
      }
      .font(.system(size: 9))
      .foregroundStyle(.secondary)
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(AndroidColors.container, in: Capsule())
      .padding(.bottom, 4)

      ForEach(Self.homeRows, id: \.title) { row in
        androidRow(
          icon: row.icon,
          title: Text(verbatim: row.title),
          subtitle: Text(verbatim: row.subtitle),
          highlighted: row.title == highlight,
        )
      }
      tapIndicator("Tap \"\(highlight)\"")
    }
  }

  private static let homeRows: [(icon: String, title: String, subtitle: String)] = [
    ("wifi", String(localized: "Network & internet"), String(localized: "Mobile, Wi-Fi, hotspot")),
    ("dot.radiowaves.left.and.right", String(localized: "Connected devices"), String(localized: "Bluetooth, pairing")),
    ("square.grid.2x2", String(localized: "Apps"), String(localized: "Recent apps, default apps")),
    ("bell", String(localized: "Notifications"), String(localized: "Notification history")),
    ("battery.75percent", String(localized: "Battery"), "75%"),
    ("lock.shield", String(localized: "Security & privacy"), String(localized: "App security, device lock")),
  ]

  var networkAndInternetScreen: some View {
    androidScreen(title: "Network & internet") {
      androidRow(icon: "wifi", title: Text("Internet"), subtitle: Text(verbatim: networkName), highlighted: true)
      androidRow(icon: "phone", title: Text("Calls & SMS"), subtitle: Text("Carrier"))
      androidRow(icon: "simcard", title: Text("SIMs"), subtitle: Text("Carrier"))
      androidRow(icon: "airplane", title: Text("Airplane mode")) { androidToggle(isOn: false) }
      androidRow(
        icon: "personalhotspot",
        title: Text("Hotspot & tethering"),
        subtitle: Text(LocalizedStringResource("android.off", defaultValue: "Off")),
      )
      tapIndicator("Tap \"Internet\"")
    }
  }

  var internetScreen: some View {
    androidScreen(title: "Internet") {
      androidRow(title: Text(verbatim: "Wi-Fi")) { androidToggle(isOn: true) }
      androidRow(icon: "wifi", title: Text(verbatim: networkName), subtitle: Text("Connected")) {
        Image(systemName: "gearshape")
          .font(.system(size: 10))
          .padding(5)
          .androidHighlight(true, cornerRadius: 12)
      }
      androidRow(
        icon: "wifi",
        title: Text(verbatim: "Office-5G"),
        subtitle: Text(LocalizedStringResource("android.saved", defaultValue: "Saved")),
      )
      androidRow(icon: "wifi", title: Text(verbatim: "Guest"))
      tapIndicator("Tap the gear next to your network")
    }
  }

  var networkDetailsScreen: some View {
    androidScreen(title: "Network details", trailingIcon: "pencil") {
      VStack(spacing: 4) {
        Image(systemName: "wifi")
          .font(.system(size: 18))
          .foregroundStyle(AndroidColors.primary)
        Text(networkName)
          .font(.system(size: 12))
        Text("Connected")
          .font(.system(size: 8))
          .foregroundStyle(.secondary)
      }
      .padding(.vertical, 8)

      HStack(spacing: 6) {
        ForEach([String(localized: "Forget"), String(localized: "Disconnect"), String(localized: "Share")], id: \.self) { label in
          Text(label)
            .font(.system(size: 8))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(AndroidColors.container, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
      }
      .padding(.bottom, 4)

      androidRow(title: Text("Signal strength"), subtitle: Text("Excellent"))
      androidRow(title: Text("Security"), subtitle: Text(verbatim: "WPA2/WPA3-Personal"))
      tapIndicator("Tap the pencil at the top right")
    }
  }

  var editNetworkScreen: some View {
    ZStack {
      AndroidColors.surface
      Color.black.opacity(0.32)
      VStack(alignment: .leading, spacing: 7) {
        Text(networkName)
          .font(.system(size: 13))
        HStack(spacing: 3) {
          Text("Advanced options")
          Image(systemName: "chevron.up")
        }
        .font(.system(size: 8))
        .foregroundStyle(.secondary)

        VStack(alignment: .leading, spacing: 2) {
          Text("Proxy")
            .font(.system(size: 7))
            .foregroundStyle(.secondary)
          HStack {
            Text("Manual")
              .font(.system(size: 9.5))
            Spacer()
            Image(systemName: "arrowtriangle.down.fill")
              .font(.system(size: 5))
              .foregroundStyle(.secondary)
          }
          .padding(.vertical, 3)
          .overlay(alignment: .bottom) {
            Rectangle().fill(Color.secondary.opacity(0.5)).frame(height: 0.6)
          }
        }

        androidField(label: "Proxy hostname", value: host, highlighted: true)
        androidField(label: "Proxy port", value: port, highlighted: true)

        HStack(spacing: 2) {
          Spacer()
          androidTextButton("Cancel")
          androidTextButton("Save", highlighted: true)
        }
        tapIndicator("Proxy: Manual, enter both, Save")
      }
      .padding(12)
      .background(AndroidColors.container, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
      .padding(.horizontal, 12)
    }
  }
}

extension AndroidSettingsMockup {
  var certificateDownloadScreens: [Screen] {
    [
      Screen(chromeScreen(isDownloaded: false)),
      Screen(chromeScreen(isDownloaded: true)),
    ]
  }

  func chromeScreen(isDownloaded: Bool) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Image(systemName: "house")
        Text(certificateAddress.replacingOccurrences(of: "http://", with: ""))
          .font(.system(size: 8, design: .monospaced))
          .lineLimit(1)
          .minimumScaleFactor(0.6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 8)
          .padding(.vertical, 5)
          .background(AndroidColors.container, in: Capsule())
          .androidHighlight(!isDownloaded, cornerRadius: 12)
        Image(systemName: "square.on.square")
        Image(systemName: "ellipsis")
          .rotationEffect(.degrees(90))
      }
      .font(.system(size: 9))
      .padding(.horizontal, 10)
      .padding(.vertical, 6)

      Spacer()
      if isDownloaded {
        tapIndicator("Downloaded. Don't open it:\ninstall it from Settings next")
          .padding(.bottom, 8)
        HStack(spacing: 8) {
          Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(AndroidColors.primary)
          VStack(alignment: .leading, spacing: 1) {
            Text("File downloaded")
              .font(.system(size: 9, weight: .medium))
            Text(AndroidSetupSnippets.certificateFileName)
              .font(.system(size: 7.5, design: .monospaced))
              .foregroundStyle(.secondary)
          }
          Spacer()
        }
        .font(.system(size: 12))
        .padding(10)
        .background(AndroidColors.container, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
      } else {
        tapIndicator("Type this address in Chrome")
        Spacer()
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(AndroidColors.surface)
  }
}

extension AndroidSettingsMockup {
  var certificateInstallScreens: [Screen] {
    [
      Screen(scroll: 30, settingsHome(highlight: String(localized: "Security & privacy"))),
      Screen(scroll: 40, securityScreen),
      Screen(moreSecurityScreen),
      Screen(encryptionScreen),
      Screen(installCertificateScreen),
      Screen(installWarningScreen),
      Screen(filePickerScreen),
    ]
  }

  var securityScreen: some View {
    androidScreen(title: "Security & privacy") {
      androidRow(
        icon: "checkmark.shield",
        title: Text("App security"),
        subtitle: Text("Play Protect scanned"),
      )
      androidRow(icon: "lock", title: Text("Device unlock"), subtitle: Text("Screen lock, fingerprint"))
      androidRow(
        icon: "person.crop.circle",
        title: Text("Account security"),
        subtitle: Text("Security checkup"),
      )
      androidRow(icon: "location", title: Text("Device finders"), subtitle: Text("Find My Device"))
      androidRow(
        icon: "arrow.down.circle",
        title: Text("System & updates"),
        subtitle: Text("Up to date"),
      )
      androidRow(
        icon: "hand.raised",
        title: Text(LocalizedStringResource("android.privacy", defaultValue: "Privacy")),
        subtitle: Text("Permissions, controls"),
      )
      androidRow(
        title: Text("More security & privacy"),
        subtitle: Text("Encryption, credentials"),
        highlighted: true,
      )
      tapIndicator("Scroll down, tap \"More security & privacy\"")
    }
  }

  var moreSecurityScreen: some View {
    androidScreen(title: "More security & privacy") {
      androidRow(title: Text("Device admin apps"), subtitle: Text("No active apps"))
      androidRow(title: Text("SIM lock"))
      androidRow(
        title: Text("Encryption & credentials"),
        subtitle: Text("Encrypted"),
        highlighted: true,
      )
      androidRow(title: Text("Trust agents"))
      androidRow(title: Text("App pinning"), subtitle: Text(LocalizedStringResource("android.off", defaultValue: "Off")))
      tapIndicator("Tap \"Encryption & credentials\"")
    }
  }

  var encryptionScreen: some View {
    androidScreen(title: "Encryption & credentials") {
      androidRow(title: Text("Encrypt phone"), subtitle: Text("Encrypted"))
      androidRow(title: Text("Trusted credentials"), subtitle: Text("Display trusted CA certificates"))
      androidRow(title: Text("User credentials"), subtitle: Text("View and modify stored credentials"))
      androidRow(
        title: Text("Install a certificate"),
        subtitle: Text("Install certificates from storage"),
        highlighted: true,
      )
      androidRow(title: Text("Clear credentials"), subtitle: Text("Remove all certificates"))
      tapIndicator("Tap \"Install a certificate\"")
    }
  }

  var installCertificateScreen: some View {
    androidScreen(title: "Install a certificate") {
      androidRow(title: Text("CA certificate"), highlighted: true)
      androidRow(title: Text("VPN & app user certificate"))
      androidRow(title: Text("Wi-Fi certificate"))
      tapIndicator("Tap \"CA certificate\"")
    }
  }

  var installWarningScreen: some View {
    VStack(alignment: .leading, spacing: 8) {
      Image(systemName: "exclamationmark.triangle")
        .font(.system(size: 16))
        .foregroundStyle(AndroidColors.primary)
        .padding(.top, 28)
      Text("Your data won't be private")
        .font(.system(size: 15))
      Text(
        """
        CA certificates are used by websites, apps, and VPNs for encryption. \
        Only install CA certificates from organizations you trust.
        """
      )
      .font(.system(size: 8))
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)

      Spacer()
      tapIndicator("Tap \"Install anyway\"")
      HStack {
        androidTextButton("Don't install")
        Spacer()
        androidTextButton("Install anyway", highlighted: true)
      }
      .padding(.bottom, 4)
    }
    .padding(.horizontal, 14)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(AndroidColors.surface)
  }

  var filePickerScreen: some View {
    androidScreen(title: "Downloads") {
      androidRow(
        icon: "doc",
        title: Text(verbatim: AndroidSetupSnippets.certificateFileName),
        subtitle: Text("Just now"),
        highlighted: true,
      )
      androidRow(icon: "photo", title: Text(verbatim: "IMG_2041.jpg"), subtitle: Text("Yesterday"))
      androidRow(icon: "doc.text", title: Text(verbatim: "invoice.pdf"), subtitle: Text("Monday"))
      tapIndicator("Pick the downloaded certificate")
    }
  }
}
