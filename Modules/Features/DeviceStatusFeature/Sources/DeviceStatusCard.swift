import AlertUI
import AppKit
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import DeviceStatusClient
import LensFoundation
import MotionUI
import SetupClient
import SwiftUI
import ToastUI
import TooltipUI

public struct DeviceStatusCard: View {
  let onToggleProxy: () -> Void
  @Bindable var store: StoreOf<DeviceStatusFeature>
  let forcedState: DeviceStatusCardState?
  let pasteboard: NSPasteboard

  @AppStorage("deviceStatusCardExpanded") private var isExpanded = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHeaderHovered = false
  @State private var hostCopied: CopyFeedback = .init()
  @State private var portCopied: CopyFeedback = .init()

  public init(
    store: StoreOf<DeviceStatusFeature>,
    forcedState: DeviceStatusCardState? = nil,
    pasteboard: NSPasteboard = .general,
    onToggleProxy: @escaping () -> Void,
  ) {
    self.store = store
    self.forcedState = forcedState
    self.pasteboard = pasteboard
    self.onToggleProxy = onToggleProxy
  }

  private var status: DeviceStatus {
    store.status ?? DeviceStatus()
  }

  private static let expandAnimation: Animation = .bouncy(duration: 0.5, extraBounce: 0.02)

  private var cardShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous)
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 0) {
        headerButton
        if let action = closedCardAction {
          HeaderActionButton(action: action) { headerActionButtonTapped(action) }
            .padding(.trailing, -AppLayout.SemanticSpacing.gapS)
            .transition(.opacity)
        }
      }

      if isExpanded {
        expandedContent
          .allowsWindowActivationEvents(false)
          .padding(.top, AppLayout.Padding.sm)
          .transition(.blurReplace)
      }
    }
    .padding(AppLayout.Padding.md)
    .compositingGroup()
    .clipShape(cardShape)
    .glassEffect(.regular.interactive(), in: cardShape)
    .animation(reduceMotion ? nil : Self.expandAnimation, value: isExpanded)
    .task { await store.send(.task).finish() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      store.send(.appBecameActive)
    }
    .lensAlert(
      isPresented: $store.actionError.isPresented,
      title: "Helper Installation Failed",
      verbatimMessage: { store.actionError ?? "" },
      onPrimary: { store.actionError = nil },
    )
    .lensAlert(
      isPresented: $store.routingError.isPresented,
      title: "Couldn't Change the System Proxy",
      verbatimMessage: { store.routingError ?? "" },
      onPrimary: { store.routingError = nil },
    )
  }

  private var state: DeviceStatusCardState {
    forcedState ?? store.card
  }

  private var stateColor: Color {
    switch state {
    case .healthy: .green
    case .stopped: .secondary
    case .starting: .secondary
    case .paused: .orange
    case .recording: .red
    case let .warning(warning): warning.isError ? .red : .orange
    }
  }

  private var isStarting: Bool {
    if case .starting = state {
      return true
    }
    return false
  }

  private var headerButton: some View {
    Button {
      isExpanded.toggle()
    } label: {
      summaryHeader
    }
    .buttonStyle(.plain)
    .disabled(isStarting)
    .accessibilityIdentifier("deviceStatusCard")
    .overlayPreferenceValue(ProxyAddressBoundsKey.self) { bounds in
      if let address = shownAddress {
        GeometryReader { proxy in
          ForEach(ProxyAddressPart.allCases, id: \.self) { part in
            if let anchor = bounds[part] {
              let inset = -AppLayout.Padding.xxs
              let frame = proxy[anchor].insetBy(dx: inset, dy: inset)
              addressCopyButton(part, of: address)
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
            }
          }
        }
      }
    }
    .onHover { isHeaderHovered = $0 }
  }

  private var closedCardAction: DeviceStatusCardState.HeaderAction? {
    isExpanded ? nil : state.headerAction
  }

  private func headerActionButtonTapped(_ action: DeviceStatusCardState.HeaderAction) {
    SecondClickGuard.shared.start()
    switch action {
    case .pauseCapture: store.send(.pauseCaptureButtonTapped)
    case .resumeCapture: store.send(.resumeCaptureButtonTapped)
    case .startProxy: onToggleProxy()
    case .stopRecording: store.send(.stopRecordingButtonTapped)
    }
  }

  private var summaryHeader: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      leadingIndicator

      VStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
        titleText
          .font(.appBody)
          .fontWeight(.semibold)
          .lineLimit(1)
        if case .recording = state {
          recordingStatsText
            .font(.appMonoSmall)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else if let address = shownAddress {
          addressLabel(address)
        } else if let subtitle = headerSubtitle {
          Text(subtitle)
            .font(.appCaption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .mask {
        HStack(spacing: 0) {
          Rectangle()
          LinearGradient(colors: [.black, .clear, .clear], startPoint: .leading, endPoint: .trailing)
            .frame(width: isHoverChevronShown ? Self.hoverChevronWidth : 0)
        }
      }

      if !isStarting, closedCardAction == nil {
        chevron
      }
    }
    .contentShape(Rectangle())
    .overlay(alignment: .trailing) {
      if closedCardAction != nil {
        chevron
          .opacity(isHoverChevronShown ? 1 : 0)
      }
    }
    .animation(.lensHover.unlessReduced(reduceMotion), value: isHoverChevronShown)
  }

  private var chevron: some View {
    Image(systemName: isExpanded ? "chevron.up" : "chevron.right")
      .font(.caption2)
      .foregroundStyle(.tertiary)
  }

  private var isHoverChevronShown: Bool {
    isHeaderHovered && closedCardAction != nil
  }

  private static let hoverChevronWidth: CGFloat = 20

  @ViewBuilder
  private var leadingIndicator: some View {
    switch state {
    case .starting:
      ProgressView()
        .controlSize(.small)
        .frame(width: 12, height: 12)

    case .paused:
      Image(systemName: "pause.circle.fill")
        .font(.appCaption)
        .foregroundStyle(.orange)
        .frame(width: 8, height: 8)

    case .recording:
      Image(systemName: "record.circle.fill")
        .font(.appCaption)
        .foregroundStyle(.red)
        .frame(width: 8, height: 8)

    default:
      Circle()
        .fill(stateColor)
        .frame(width: 8, height: 8)
    }
  }

  private var titleText: Text {
    switch state {
    case .healthy:
      Text("Proxy \(Text("Running").foregroundStyle(.green))")
        .foregroundStyle(.primary)

    case .stopped:
      Text("Proxy Stopped")
        .foregroundStyle(.primary)

    case .starting:
      Text("Starting Proxy…")
        .foregroundStyle(.primary)

    case .paused:
      Text("Capture Paused")
        .foregroundStyle(.primary)

    case .recording:
      Text("Recording")
        .foregroundStyle(stateColor)

    case let .warning(warning):
      Text(warning.title)
        .foregroundStyle(stateColor)
    }
  }

  private var headerSubtitle: String? {
    switch state {
    case .stopped: String(localized: "Not capturing traffic")
    case .starting: String(localized: "Setting up the proxy engine.")
    case .healthy, .paused, .recording, .warning: nil
    }
  }

  private var recordingStatsText: Text {
    let recording = status.recording ?? DeviceStatus.Recording()
    let size = ByteCountFormatter.string(fromByteCount: Int64(recording.byteCount), countStyle: .file)

    if let startedAt = recording.startedAt {
      return Text("\(startedAt, style: .timer) · \(recording.requestCount) req · \(size)")
    }

    return Text("\(recording.requestCount) req · \(size)")
  }

  private var shownAddress: ProxyAddressText? {
    switch state {
    case .healthy, .paused: status.endpointAddress.flatMap(ProxyAddressText.init(address:))
    default: nil
    }
  }

  private func addressLabel(_ address: ProxyAddressText) -> some View {
    HStack(alignment: .lastTextBaseline, spacing: 0) {
      Text(address.shownHost)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
        .opacity(hostCopied.isShown ? 0 : 1)
        .anchorPreference(key: ProxyAddressBoundsKey.self, value: .bounds) { [.host: $0] }
      Text(verbatim: ":")
        .fixedSize()
      Text(address.port)
        .fixedSize()
        .opacity(portCopied.isShown ? 0 : 1)
        .anchorPreference(key: ProxyAddressBoundsKey.self, value: .bounds) { [.port: $0] }
    }
    .font(.appMonoSmall)
    .foregroundStyle(.secondary)
    .animation(.lensSnappy.unlessReduced(reduceMotion), value: hostCopied.isShown)
    .animation(.lensSnappy.unlessReduced(reduceMotion), value: portCopied.isShown)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: address.address))
  }

  private func addressCopyButton(_ part: ProxyAddressPart, of address: ProxyAddressText) -> some View {
    CopyButton(to: pasteboard, feedback: part == .host ? hostCopied : portCopied) {
      part.text(of: address)
    } content: { isCopied in
      Color.clear
        .contentShape(Rectangle())
        .overlay {
          if isCopied {
            Image(systemName: "checkmark")
              .font(.appMonoSmall)
              .foregroundStyle(.secondary)
              .transition(.scale(scale: 0.6).combined(with: .opacity))
          }
        }
        .animation(.lensSnappy.unlessReduced(reduceMotion), value: isCopied)
    }
    .buttonStyle(.plain)
    .hoverHighlight(cornerRadius: AppLayout.CornerRadius.sm)
    .lensTooltip(part.title)
    .contextMenu { addressMenu(address) }
    .accessibilityLabel(Text(part.title))
    .accessibilityIdentifier(part.identifier)
  }

  @ViewBuilder
  private func addressMenu(_ address: ProxyAddressText) -> some View {
    Button("Copy Address") {
      copy(address.host, confirmation: String(localized: "Copied address"))
    }
    Button("Copy Port") {
      copy(address.port, confirmation: String(localized: "Copied port"))
    }
    Button("Copy Address and Port") {
      copy(address.address, confirmation: String(localized: "Copied address and port"))
    }
    Divider()
    Button("Copy Shell Export") {
      copy(address.shellExport, confirmation: String(localized: "Copied shell export"))
    }
  }

  private func copy(_ text: String, confirmation: String) {
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
    ToastCenter.shared.show(confirmation, topic: .copied)
  }

  @ViewBuilder
  private var expandedContent: some View {
    switch state {
    case .healthy:
      Divider()
        .padding(.bottom, AppLayout.Padding.sm)
      statusRows(muted: false)
      stopProxyButton
        .padding(.top, AppLayout.Padding.sm)

    case .stopped:
      Divider()
        .padding(.bottom, AppLayout.Padding.sm)
      VStack(spacing: AppLayout.Padding.sm) {
        startProxyButton
        statusRows(muted: true)
      }

    case .starting:
      EmptyView()

    case .paused:
      pausedBody

    case .recording:
      recordingBody

    case let .warning(warning):
      warningBody(warning)
    }
  }

  private var recordingBody: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text("Recording live traffic into a session. Stop to save it to Sessions.")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      Button {
        store.send(.stopRecordingButtonTapped)
      } label: {
        Label("Stop Recording", systemImage: "stop.fill")
          .font(.appCaption)
          .fontWeight(.medium)
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.lens(size: .compact, tone: .danger, variant: .fill))

      stopProxyButton
    }
  }

  private var pausedBody: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text("Capture is paused — new requests aren't being recorded. The proxy is still running.")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      Button {
        store.send(.resumeCaptureButtonTapped, animation: reduceMotion ? nil : Self.expandAnimation)
      } label: {
        Label("Resume Capture", systemImage: "play.fill")
          .font(.appCaption)
          .fontWeight(.medium)
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.lens(size: .compact, tone: .warning, variant: .fill))

      stopProxyButton
    }
  }

  @ViewBuilder
  private func statusRows(muted: Bool) -> some View {
    let certOK = status.certificate.status == .installed
    let proxyOn = status.isSystemProxyEnabled
    let online = status.isNetworkAvailable

    VStack(spacing: AppLayout.Padding.sm) {
      StatusRow(
        glyph: "lock.shield",
        title: String(localized: "Certificate"),
        value: certificateStatusText,
        accent: rowAccent(ok: certOK, muted: muted),
        muted: muted,
      )

      if status.isXcodeAvailable, status.simulatorCertificate == .installed {
        StatusRow(
          glyph: "iphone.gen3",
          title: String(localized: "Simulator Certificate"),
          value: String(localized: "Installed"),
          accent: rowAccent(ok: true, muted: muted),
          muted: muted,
        )
      }

      StatusRow(
        glyph: "globe",
        title: String(localized: "System Proxy"),
        accent: rowAccent(ok: proxyOn, muted: muted),
        muted: muted,
      ) {
        systemProxySwitch
      }

      StatusRow(
        glyph: "wifi",
        title: String(localized: "Network"),
        value: online ? String(localized: "Connected") : String(localized: "Disconnected"),
        accent: rowAccent(ok: online, muted: muted),
        muted: muted,
      )
    }
  }

  private var systemProxySwitch: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      if store.pendingRoute != nil {
        ProgressView()
          .controlSize(.mini)
      }
      Toggle(
        "Route this Mac's traffic through Lens",
        isOn: $store.routesMacTraffic.sending(\.routesMacTrafficToggled),
      )
      .labelsHidden()
      .toggleStyle(.lensSwitch)
      .controlSize(.mini)
      .disabled(store.pendingRoute != nil)
      .accessibilityIdentifier("deviceStatusCard-systemProxySwitch")
    }
  }

  private func rowAccent(ok: Bool, muted: Bool) -> Color {
    if muted {
      return .secondary
    }
    return ok ? .green : .secondary
  }

  private var startProxyButton: some View {
    Button(action: onToggleProxy) {
      Label("Start Proxy", systemImage: "play.fill")
        .font(.appCaption)
        .fontWeight(.medium)
        .frame(maxWidth: .infinity)
    }
    .buttonStyle(.lensPrimary)
  }

  private var stopProxyButton: some View {
    Button(action: onToggleProxy) {
      Label("Stop Proxy", systemImage: "stop.fill")
        .font(.appCaption)
        .fontWeight(.medium)
        .frame(maxWidth: .infinity)
    }
    .buttonStyle(.lensDanger)
  }

  private func warningBody(_ warning: DeviceStatusCardState.Warning) -> some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text(warningMessage(warning))
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      Button { store.send(.warningActionTapped(warning)) } label: {
        Text(warning.ctaTitle)
          .font(.appCaption)
          .fontWeight(.medium)
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.lens(size: .compact, tone: warning.isError ? .danger : .warning, variant: .fill))

      if status.isProxyRunning {
        stopProxyButton
      } else if warning.isPersistenceWarning {
        safeModeStartProxyButton
      }
    }
  }

  private func warningMessage(_ warning: DeviceStatusCardState.Warning) -> String {
    warning.isPersistenceWarning ? status.storageMessage : warning.message
  }

  private var safeModeStartProxyButton: some View {
    Button(action: onToggleProxy) {
      Label("Start Proxy", systemImage: "play.fill")
        .font(.appCaption)
        .fontWeight(.medium)
        .frame(maxWidth: .infinity)
    }
    .buttonStyle(.lensQuiet)
  }

  private var certificateStatusText: String {
    switch status.certificate.status {
    case .installed: String(localized: "Trusted")
    case .notInstalled: String(localized: "Not Installed")
    case .mismatch: String(localized: "Mismatch")
    case .error: String(localized: "Error")
    case .unknown where status.certificate.isChecking || status.certificate.isBusy: String(localized: "Checking…")
    case .unknown: String(localized: "Not Checked")
    }
  }
}

private struct HeaderActionButton: View {
  let action: DeviceStatusCardState.HeaderAction
  let onTap: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Button(action: onTap) {
      Image(systemName: action.symbol)
        .font(.system(size: AppLayout.IconSize.sm))
        .foregroundStyle(action == .stopRecording ? Color.red : Color.secondary)
        .contentTransition(.symbolEffect(.replace))
        .animation(.lensSnappy.unlessReduced(reduceMotion), value: action)
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
        .hoverHighlight()
    }
    .buttonStyle(.plain)
    .allowsWindowActivationEvents(false)
    .lensTooltip(action.title, shortcut: action.shortcut)
    .accessibilityLabel(Text(action.title))
    .accessibilityIdentifier("deviceStatusCard-action")
  }
}

private struct StatusRow<Trailing: View>: View {
  let glyph: String
  let title: String
  let accent: Color
  let muted: Bool
  @ViewBuilder let trailing: () -> Trailing

  var body: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: glyph)
        .font(.system(size: 13))
        .foregroundStyle(accent)
        .frame(width: 28, height: 28)
        .background(
          accent.opacity(0.12),
          in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm, style: .continuous),
        )

      Text(title)
        .font(.appCaption)
        .foregroundStyle(muted ? .secondary : .primary)

      Spacer(minLength: AppLayout.Padding.sm)

      trailing()
    }
  }
}

extension StatusRow where Trailing == StatusRowValue {
  init(glyph: String, title: String, value: String, accent: Color, muted: Bool) {
    self.init(glyph: glyph, title: title, accent: accent, muted: muted) {
      StatusRowValue(value: value, accent: accent)
    }
  }
}

private struct StatusRowValue: View {
  let value: String
  let accent: Color

  var body: some View {
    Text(value)
      .font(.appCaption)
      .foregroundStyle(accent)
      .lineLimit(1)
  }
}

private enum ProxyAddressPart: CaseIterable {
  case host
  case port

  var title: LocalizedStringResource {
    switch self {
    case .host: "Copy Address"
    case .port: "Copy Port"
    }
  }

  var identifier: String {
    switch self {
    case .host: "deviceStatusCard-copyAddress"
    case .port: "deviceStatusCard-copyPort"
    }
  }

  func text(of address: ProxyAddressText) -> String {
    switch self {
    case .host: address.host
    case .port: address.port
    }
  }
}

private struct ProxyAddressBoundsKey: PreferenceKey {
  static var defaultValue: [ProxyAddressPart: Anchor<CGRect>] {
    [:]
  }

  static func reduce(
    value: inout [ProxyAddressPart: Anchor<CGRect>],
    nextValue: () -> [ProxyAddressPart: Anchor<CGRect>],
  ) {
    value.merge(nextValue()) { first, _ in first }
  }
}
