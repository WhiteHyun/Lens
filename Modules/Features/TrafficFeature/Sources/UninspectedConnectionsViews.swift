import ButtonsUI
import DesignTokens
import LensFoundation
import SwiftUI
import ThemeUI
import TooltipUI

public enum UninspectedSummary: Equatable {
  case folded(count: Int)
  case shown(count: Int)
  case host(String, count: Int)

  var count: Int {
    switch self {
    case let .folded(count), let .shown(count), let .host(_, count): count
    }
  }
}

public struct UninspectedConnectionsBar: View {
  let summary: UninspectedSummary
  let onToggle: () -> Void

  @Environment(\.inspectedHosts) private var inspectedHosts
  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.lensThemePalette) private var palette

  public init(summary: UninspectedSummary, onToggle: @escaping () -> Void) {
    self.summary = summary
    self.onToggle = onToggle
  }

  public var body: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Image(systemName: "lock")
        .font(.system(size: 10))
      Text(Self.countLabel(summary.count))
        .monospacedDigit()
      Text(verbatim: "·")
        .foregroundStyle(.tertiary)
      trailing
      Spacer(minLength: 0)
    }
    .font(.appCaption)
    .foregroundStyle(.secondary)
    .lineLimit(1)
    .padding(.horizontal, AppLayout.Padding.md)
    .frame(height: 28)
    .background(.quaternary.opacity(0.4))
    .overlay(alignment: .bottom) { Divider() }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("uninspectedConnectionsBar")
  }

  @ViewBuilder
  private var trailing: some View {
    switch summary {
    case .folded:
      textButton("Show", identifier: "showUninspectedConnections", action: onToggle)
        .lensTooltip("List the connections Lens passed through without decrypting")

    case .shown:
      textButton("Hide", identifier: "hideUninspectedConnections", action: onToggle)
        .lensTooltip("Fold these connections back into this line")

    case let .host(host, _):
      if !inspectedHosts.isInspectionEnabled {
        Text("HTTPS Inspection Off")
          .lensTooltip("Lens is passing all HTTPS through unread. Turn on Inspect HTTPS traffic in Settings › HTTPS.")
      } else if inspectedHosts.contains(host) {
        Text("Inspecting new connections")
          .lensTooltip("Lens inspects new connections to this host")
      } else {
        textButton("Inspect Host", identifier: "inspectListedHost") { inspectedHosts.add(host) }
          .allowsWindowActivationEvents(false)
          .lensTooltip("Add this host to Inspected Hosts to read its requests")
      }
    }
  }

  private func textButton(
    _ title: LocalizedStringKey,
    identifier: String,
    action: @escaping () -> Void,
  ) -> some View {
    Button(action: action) {
      Text(title)
        .fontWeight(.medium)
        .foregroundStyle(theme?.palette.fillAccent ?? palette.fillAccent)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(identifier)
  }

  static func countLabel(_ count: Int) -> String {
    count == 1
      ? String(localized: "1 connection not inspected")
      : String(localized: "\(count.formatted()) connections not inspected")
  }
}

struct UninspectedHostsGuide: View {
  static let hostLimit = 5

  let hosts: [(host: String, count: Int)]
  let connectionCount: Int
  let onShowConnections: () -> Void

  @Environment(\.inspectedHosts) private var inspectedHosts

  var body: some View {
    ScrollView {
      VStack(spacing: AppLayout.Padding.lg) {
        if inspectedHosts.isInspectionEnabled {
          heading(
            symbol: "lock.open",
            title: "Choose a Host to Inspect",
            message: "Lens reads only the hosts you choose. Pick one, then send the request again.",
          )
          hostList
        } else {
          heading(
            symbol: "lock",
            title: "HTTPS Inspection Off",
            message: "Lens is passing all HTTPS through unread. Turn on Inspect HTTPS traffic in Settings › HTTPS.",
          )
        }
        Button(Self.showLabel(connectionCount), action: onShowConnections)
          .buttonStyle(.lensQuiet)
          .accessibilityIdentifier("showUninspectedConnections")
      }
      .frame(maxWidth: .infinity)
      .padding(.horizontal, AppLayout.Padding.lg)
      .padding(.top, AppLayout.Padding.xl * 2)
      .padding(.bottom, AppLayout.Padding.lg)
    }
    .scrollBounceBehavior(.basedOnSize)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("uninspectedHostsGuide")
  }

  private func heading(
    symbol: String,
    title: LocalizedStringResource,
    message: LocalizedStringResource,
  ) -> some View {
    VStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: symbol)
        .font(.system(size: 28))
        .foregroundStyle(.tertiary)
      Text(title)
        .font(.title3.weight(.semibold))
      Text(message)
        .font(.callout)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
  }

  private var hostList: some View {
    VStack(spacing: 0) {
      ForEach(Array(hosts.enumerated()), id: \.element.host) { index, entry in
        if index > 0 {
          Divider()
        }
        hostRow(entry.host, count: entry.count)
      }
    }
    .frame(maxWidth: 480)
    .overlay {
      RoundedRectangle(cornerRadius: AppLayout.CornerRadius.xl, style: .continuous)
        .strokeBorder(Color("AppBorder", bundle: .main).opacity(0.6), lineWidth: 1)
    }
  }

  private func hostRow(_ host: String, count: Int) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Text(host)
        .font(.appMonoSmall)
        .foregroundStyle(.primary)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
      Text(Self.connectionsLabel(count))
        .font(.appCaption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .fixedSize()
      if inspectedHosts.contains(host) {
        Label("Inspecting new connections", systemImage: "checkmark")
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .fixedSize()
      } else {
        Button("Inspect Host") { inspectedHosts.add(host) }
          .buttonStyle(.lensQuiet)
          .allowsWindowActivationEvents(false)
          .accessibilityIdentifier("inspectHost-\(host)")
      }
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .frame(height: 36)
  }

  static func connectionsLabel(_ count: Int) -> String {
    count == 1 ? String(localized: "1 connection") : String(localized: "\(count.formatted()) connections")
  }

  static func showLabel(_ count: Int) -> String {
    count == 1 ? String(localized: "Show 1 Connection") : String(localized: "Show \(count.formatted()) Connections")
  }
}

extension InspectedHostsContext {
  func explanation(for host: String) -> LocalizedStringResource {
    if !isInspectionEnabled {
      "Lens is passing all HTTPS through unread. Turn on Inspect HTTPS traffic in Settings › HTTPS."
    } else if contains(host) {
      "Lens inspects new connections to this host"
    } else {
      "Lens passed this connection through without decrypting it. Add the host to Inspected Hosts to read its requests."
    }
  }
}

struct UninspectedConnectionNotice: View {
  let host: String?

  @Environment(\.inspectedHosts) private var inspectedHosts

  var body: some View {
    ScrollView {
      VStack(spacing: AppLayout.Padding.sm) {
        Image(systemName: "lock")
          .font(.system(size: 20))
          .foregroundStyle(.tertiary)
        Text("Connection Not Inspected")
          .font(.appHeadline)
        if let host {
          Text(inspectedHosts.explanation(for: host))
            .font(.appBody)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
          if inspectedHosts.canAdd(host) {
            Button("Inspect Host") { inspectedHosts.add(host) }
              .buttonStyle(.lensQuiet)
              .allowsWindowActivationEvents(false)
              .padding(.top, AppLayout.Padding.xs)
              .accessibilityIdentifier("noticeInspectHost")
          }
        }
      }
      .frame(maxWidth: 420)
      .frame(maxWidth: .infinity)
      .padding(AppLayout.Padding.lg)
    }
    .scrollBounceBehavior(.basedOnSize)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("uninspectedConnectionNotice")
  }
}
