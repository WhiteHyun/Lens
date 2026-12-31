import ButtonsUI
import LensTelemetry
import SettingsUI
import SwiftUI

struct PrivacySettingsView: View {
  @AppStorage(TelemetrySettings.shareAnalyticsKey) private var sharesAnalytics = true
  @AppStorage(TelemetrySettings.shareCrashReportsKey) private var sharesCrashReports = true

  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      SettingsSection("Share with Lens") {
        LabeledContent {
          Toggle("Share anonymous usage statistics", isOn: $sharesAnalytics)
            .labelsHidden()
        } label: {
          SettingsRowLabel {
            Text("Share anonymous usage statistics")
          } detail: {
            Text(
              "Lens sends feature use, proxy and setup results, and daily capture, rule, simulator and MCP counts to Amplitude."
            )
          }
        }
        .settingsAnchor(.shareAnalytics)
        LabeledContent {
          Toggle("Share crash reports", isOn: $sharesCrashReports)
            .labelsHidden()
        } label: {
          SettingsRowLabel {
            Text("Share crash reports")
          } detail: {
            Text("When Lens crashes or stops responding, the report is sent to Sentry.")
          }
        }
        .settingsAnchor(.shareCrashReports)
      } footer: {
        HStack(alignment: .firstTextBaseline) {
          Text(
            """
            These reports exclude captured traffic, Space names and rule names. Team Space sharing is separate. \
            Rules and saved requests you share go to Supabase and may include URLs, headers and bodies. \
            Review them for secrets before sharing.
            """
          )
          .settingsFootnote()
          Spacer(minLength: 12)
          Link("What Lens sends", destination: Self.privacyPage)
        }
      }
    }
    .toggleStyle(.lensSwitch)
    .controlSize(.small)
    .onChange(of: sharesAnalytics) { AppTelemetry.settingsChanged() }
    .onChange(of: sharesCrashReports) { AppTelemetry.settingsChanged() }
  }

  static let privacyPage: URL = .init(string: "https://lens.whitehyun.com/privacy")!
}
