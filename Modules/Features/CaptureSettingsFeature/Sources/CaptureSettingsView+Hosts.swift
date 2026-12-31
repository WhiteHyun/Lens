import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import ProxyEngine
import SettingsUI
import SwiftUI
import TooltipUI

extension CaptureSettingsView {
  var inspectedHostsSection: some View {
    let hosts = InspectedHosts.normalized(store.configuration.inspectedHosts)
    return SettingsSection("Inspected Hosts", lazyRows: true) {
      if hosts.isEmpty {
        Text("No hosts yet. Lens passes all traffic through without capturing it.")
          .foregroundStyle(.secondary)
      }
      ForEach(hosts, id: \.self) { host in
        InspectedHostRow(host: host) { store.send(.removeHostButtonTapped(host)) }
      }
      AddHostRow(store: store)
    } footer: {
      Text(
        """
        Lens captures and decrypts only these hosts. Everything else passes through untouched. Changes apply to \
        new connections.
        """
      )
      .settingsFootnote()
    }
  }
}

private struct AddHostRow: View {
  @Bindable var store: StoreOf<CaptureSettingsFeature>

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Image(systemName: "plus")
          .foregroundStyle(.secondary)
          .frame(width: Metrics.iconWidth)
        TextField("api.example.com or *.example.com", text: $store.hostInput)
          .textFieldStyle(.plain)
          .font(.system(size: 13, design: .monospaced))
          .onSubmit { store.send(.hostInputSubmitted) }
          .accessibilityLabel("Host to inspect")
          .accessibilityIdentifier("settings.capture.hostInput")
        Button("Add") { store.send(.hostInputSubmitted) }
          .allowsWindowActivationEvents(false)
          .disabled(store.hostInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      if let problem = store.hostInputProblem {
        Text(verbatim: catalogText(problem.message))
          .foregroundStyle(.orange)
          .lineLimit(3)
          .settingsCaption()
          .padding(.leading, Metrics.iconWidth + 8)
          .accessibilityIdentifier("settings.capture.hostInputProblem")
      }
    }
  }
}

extension CaptureSettingsFeature.HostInputProblem {
  private static let namedPieces = 3

  fileprivate var message: LocalizedStringResource {
    switch self {
    case .alreadyInspected:
      return "Lens already inspects this host."

    case let .notHosts(pieces):
      let named = pieces.prefix(Self.namedPieces).joined(separator: ", ")
      let rest = pieces.count - Self.namedPieces
      if rest > 0 {
        return "Not host names: \(named) and \(rest) more"
      }
      return pieces.count == 1 ? "Not a host name: \(named)" : "Not host names: \(named)"
    }
  }
}

private enum Metrics {
  static let iconWidth: CGFloat = 16
}

private struct InspectedHostRow: View {
  let host: String
  let remove: () -> Void

  @State private var isHovered = false
  @State private var copyFeedback: CopyFeedback = .init()

  private var coversSubdomains: Bool {
    host.hasPrefix("*.")
  }

  var body: some View {
    let unicodeName = InspectedHosts.unicodeName(of: host)
    HStack(spacing: 8) {
      CopyGlyph(coversSubdomains ? "asterisk" : "globe", isCopied: copyFeedback.isShown)
        .foregroundStyle(.secondary)
        .frame(width: Metrics.iconWidth)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: unicodeName ?? host)
          .font(.system(size: 13, design: .monospaced))
        if unicodeName != nil {
          Text(verbatim: host)
            .font(.appMonoSmall)
            .foregroundStyle(.secondary)
        }
      }
      .lineLimit(1)
      .truncationMode(.middle)
      Spacer(minLength: 8)
      if coversSubdomains {
        Text("Includes subdomains")
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize()
      }
      Button(action: remove) {
        Image(systemName: "minus.circle")
          .foregroundStyle(isHovered ? .secondary : .tertiary)
      }
      .buttonStyle(.plain)
      .allowsWindowActivationEvents(false)
      .lensTooltip("Remove")
      .accessibilityLabel("Remove \(unicodeName ?? host)")
    }
    .contentShape(Rectangle())
    .onHover { isHovered = $0 }
    .contextMenu {
      Button("Copy") { copyFeedback.copy(host) }
      Divider()
      Button("Remove", role: .destructive, action: remove)
    }
  }
}
