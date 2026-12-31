import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import ProxyEngine
import QRCodeUI
import SwiftUI

extension DeviceSetupView {
  private var isEmulator: Bool {
    store.device == .androidEmulator
  }

  private var certificateURL: String {
    store.deviceEndpoint.map(AndroidSetupSnippets.certificateURL(for:)) ?? ""
  }

  var androidProxyStep: some View {
    VStack(spacing: 0) {
      stepHeader(icon: "wifi", title: "Configure Wi-Fi Proxy")

      if let endpoint = store.deviceEndpoint {
        HStack(spacing: AppLayout.Padding.xl) {
          AndroidSettingsMockup(
            flow: .wifiProxy,
            networkName: isEmulator ? "AndroidWifi" : "MyNetwork",
            host: endpoint.host,
            port: "\(endpoint.port)",
          )

          VStack(spacing: AppLayout.Padding.md) {
            infoBanner(
              isEmulator
                ? "The emulator reaches this Mac at 10.0.2.2. Enter that, not this Mac's own address."
                : "Your phone and this Mac must be on the same Wi-Fi network."
            )

            serverPortCard(serverLabel: "Proxy hostname", ip: endpoint.host, port: endpoint.port)

            if isEmulator {
              codeCard(
                title: Text("Or run one command"),
                code: AndroidSetupSnippets.proxyCommand(for: endpoint),
              )
              Text("To turn it off later: adb shell settings put global http_proxy :0")
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
              copyButton(label: "Copy Hostname:Port", value: endpoint.displayAddress)
              Text("Samsung: Settings → Connections → Wi-Fi → gear → View more → Proxy.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, AppLayout.Padding.xl)
        .padding(.vertical, AppLayout.Padding.md)
      }
    }
  }

  var androidDownloadStep: some View {
    VStack(spacing: 0) {
      stepHeader(icon: "arrow.down.doc", title: "Download Certificate")

      HStack(spacing: AppLayout.Padding.xl) {
        AndroidSettingsMockup(flow: .certificateDownload, certificateAddress: certificateURL)

        VStack(spacing: AppLayout.Padding.md) {
          if isEmulator {
            Text("Open this address in Chrome in the emulator")
              .font(.callout)
              .foregroundStyle(.secondary)
          } else {
            Text("Scan with your phone's camera and open it in Chrome")
              .font(.callout)
              .foregroundStyle(.secondary)

            QRCodeView(certificateURL, size: 130)
              .padding(AppLayout.Padding.sm)
              .background(.white, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
              .shadow(color: .black.opacity(0.05), radius: 4, y: 2)
          }

          Text(certificateURL)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)

          if isEmulator {
            codeCard(
              title: Text("Or open it with one command"),
              code: AndroidSetupSnippets.openCertificateCommand(url: certificateURL),
            )
          } else {
            copyButton(label: "Copy URL", value: certificateURL)
          }

          infoBanner("Don't open the downloaded file. Android installs CA certificates only from Settings.")
        }
        .frame(maxWidth: .infinity)
      }
      .padding(.horizontal, AppLayout.Padding.xl)
      .padding(.vertical, AppLayout.Padding.md)
    }
  }

  var androidInstallStep: some View {
    VStack(spacing: 0) {
      stepHeader(icon: "square.and.arrow.down", title: "Install CA Certificate")

      HStack(spacing: AppLayout.Padding.xl) {
        AndroidSettingsMockup(flow: .certificateInstall)

        VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
          Text(
            isEmulator
              ? "Follow these steps in Settings on the emulator:"
              : "Follow these steps in Settings on your phone:"
          )
          .font(.callout)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)

          VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
            instructionStep(1, "Open Security & privacy")
            instructionStep(2, "More security & privacy → Encryption & credentials")
            instructionStep(3, "Install a certificate → CA certificate")
            instructionStep(4, "Tap \"Install anyway\" and unlock")
            instructionStep(5, "Pick \(AndroidSetupSnippets.certificateFileName) in Downloads")
          }

          Spacer()

          infoBanner(
            "Menus differ by maker and version. Searching Settings for \"CA certificate\" goes straight there."
          )
        }
        .frame(maxWidth: .infinity)
      }
      .padding(.horizontal, AppLayout.Padding.xl)
      .padding(.vertical, AppLayout.Padding.md)
    }
  }

  var androidAppTrustStep: some View {
    VStack(spacing: 0) {
      stepHeader(icon: "checkmark.shield", title: "Let Your App Trust It")

      VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
        Text(
          """
          Chrome trusts the certificate you installed. Other apps ignore it since Android 7 \
          unless the app opts in, so add this to the app you are debugging. It applies to debug builds only. \
          If Chrome is all you need, go on.
          """
        )
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

        codeCard(
          title: Text(verbatim: AndroidSetupSnippets.networkSecurityConfigPath),
          code: AndroidSetupSnippets.networkSecurityConfig,
        )
        codeCard(
          title: Text("AndroidManifest.xml, on <application>"),
          code: AndroidSetupSnippets.manifestAttribute,
        )

        Spacer(minLength: 0)

        warningBanner(Text("Apps you can't rebuild, and apps that pin their certificates, stay encrypted."))
      }
      .padding(.horizontal, AppLayout.Padding.xl)
      .padding(.vertical, AppLayout.Padding.lg)
    }
  }

  private func infoBanner(_ text: LocalizedStringResource) -> some View {
    banner(Text(text), icon: "info.circle", tint: .blue)
  }

  private func warningBanner(_ text: Text) -> some View {
    banner(text, icon: "exclamationmark.triangle", tint: .orange)
  }

  private func banner(_ text: Text, icon: String, tint: Color) -> some View {
    HStack(alignment: .top, spacing: AppLayout.Padding.xs) {
      Image(systemName: icon)
        .foregroundStyle(tint)
      text
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(AppLayout.Padding.sm)
    .background(tint.opacity(0.05), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
  }

  private func codeCard(title: Text, code: String) -> some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
      HStack {
        title
          .font(.caption)
          .foregroundStyle(.secondary)
        Spacer()
        CopyButton("Copy") { code }
          .font(.caption)
          .buttonStyle(.borderless)
          .accessibilityLabel("Copy \(title)")
      }
      Text(code)
        .font(.system(size: 11, design: .monospaced))
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(AppLayout.Padding.sm)
    .background(.quaternary, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
  }
}
