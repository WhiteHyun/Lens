import ButtonsUI
import ClientIconUI
import ComposableArchitecture
import DesignTokens
import LensDatabase
import LensFoundation
import ProxyEngine
import SwiftUI
import TooltipUI

struct SessionRow: View {
  let store: StoreOf<SessionsFeature>
  let run: CaptureRunSummary
  let isCompact: Bool
  let standing: ListStanding
  @State private var isHovered = false

  private static let iconSize: CGFloat = 24
  private static let toolSize: CGFloat = 24

  private var digest: CaptureRunDigest? {
    store.digests[run.id]
  }

  private var isSelected: Bool {
    store.selectedRunID == run.id
  }

  private var refusal: String {
    run.spaceId == store.spaceId ? "" : String(localized: "Switch to this session's Space to open it")
  }

  private var isRenaming: Bool {
    store.renamingRunID == run.id
  }

  var body: some View {
    let showsTools = isHovered && !isRenaming
    Group {
      if isRenaming {
        content(showsTools: showsTools)
      } else {
        Button(action: rowTapped) {
          content(showsTools: showsTools)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lensTooltip(verbatim: refusal)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityActions { SessionActions(store: store, run: run) }
        .accessibilityIdentifier("session-\(run.id.uuidString)")
      }
    }
    .background {
      RoundedRectangle(cornerRadius: SessionsListMetrics.rowRadius, style: .continuous)
        .fill(isSelected ? Color.primary.opacity(0.08) : Color.lensFillHover)
        .opacity(isSelected || isHovered ? 1 : 0)
    }
    .overlay(alignment: .trailing) {
      tools
        .padding(.trailing, AppLayout.Padding.sm)
        .opacity(showsTools ? 1 : 0)
        .allowsHitTesting(showsTools)
    }
    .onGeometryChange(for: CGRect?.self) { [isSelected] in isSelected ? $0.frame(in: .global) : nil } action: { frame in
      if let frame {
        standing.selected = (run.id, frame)
      }
    }
    .onHover { isHovered = $0 }
    .contextMenu { SessionActions(store: store, run: run) }
    .allowsWindowActivationEvents()
  }

  private func rowTapped() {
    if store.state.canOpen(run) {
      SecondClickGuard.shared.start()
    }
    store.send(.openButtonTapped(run.id))
  }

  private func pinButtonTapped() {
    if store.filter == .pinned {
      SecondClickGuard.shared.start()
    }
    store.send(.pinButtonTapped(run.id))
  }

  private func content(showsTools: Bool) -> some View {
    HStack(spacing: AppLayout.Padding.md) {
      SessionSenderIcon(run: run, sender: digest?.sender, isRead: digest != nil, size: Self.iconSize)
        .frame(width: SessionsListMetrics.iconSlot, height: SessionsListMetrics.iconSlot)
      VStack(alignment: .leading, spacing: 3) {
        title
        summaryLine
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      if let failedCount = digest?.failedCount, failedCount > 0 {
        failures(failedCount)
      }
      if run.completedAt == nil {
        Text("Recording")
          .foregroundStyle(.secondary)
          .fixedSize()
      } else if !isCompact {
        Text(verbatim: digest.map(SessionFormat.countLabel(of:)) ?? "")
          .foregroundStyle(.secondary)
          .fixedSize()
          .frame(minWidth: 72, alignment: .trailing)
      }
      Text(verbatim: SessionFormat.timeLabel(run.savedAt))
        .foregroundStyle(.secondary)
        .fixedSize()
        .frame(minWidth: 60, alignment: .trailing)
        .opacity(showsTools ? 0 : 1)
    }
    .font(.appCaption)
    .monospacedDigit()
    .padding(.horizontal, AppLayout.Padding.md)
    .frame(height: SessionsListMetrics.rowHeight)
  }

  @ViewBuilder
  private var title: some View {
    if isRenaming {
      SessionNameField(store: store, id: run.id)
    } else {
      HStack(spacing: AppLayout.Padding.xs) {
        Text(verbatim: run.name)
          .font(.appHeadline)
          .foregroundStyle(.primary)
        if run.isPinned {
          Image(systemName: "pin.fill")
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
            .accessibilityLabel("Pinned")
        }
      }
    }
  }

  private var summaryLine: some View {
    let summary = summary
    let retention = run.archivedAt.map { SessionFormat.retentionLabel(archivedAt: $0) }
    return HStack(spacing: 0) {
      Text(verbatim: summary.isEmpty && retention == nil ? " " : summary)
        .truncationMode(.tail)
      if let retention {
        Text(verbatim: summary.isEmpty ? retention : " · \(retention)")
          .fixedSize()
      }
    }
    .font(.appCaption)
    .foregroundStyle(.secondary)
  }

  private var summary: String {
    var parts = [String]()
    if store.filter == .archived, store.showsAllArchivedSpaces {
      parts.append(store.state.spaceName(for: run))
    }
    if case let .client(client) = digest?.sender, client.id == .unknown {
      parts.append(String(localized: "Imported HAR"))
    }
    if let hosts = SessionFormat.hostsLabel(digest?.hosts ?? []) {
      parts.append(hosts)
    }
    if let environment = run.environment, !environment.isEmpty {
      parts.append(environment)
    }
    parts += run.tags
    return parts.joined(separator: " · ")
  }

  private func failures(_ count: Int) -> some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Circle()
        .frame(width: 5, height: 5)
      Text("\(count.formatted()) failed")
    }
    .foregroundStyle(.red)
    .fixedSize()
  }

  private var tools: some View {
    HStack(spacing: AppLayout.Padding.xxs) {
      if store.state.canManage(run) {
        Button(action: pinButtonTapped) {
          tool(run.isPinned ? "pin.slash" : "pin")
        }
        .buttonStyle(.plain)
        .focusable(false)
        .lensTooltip(run.isPinned ? "Unpin" : "Pin")
        .accessibilityLabel(run.isPinned ? "Unpin" : "Pin")
      }
      Menu {
        SessionActions(store: store, run: run)
      } label: {
        tool("ellipsis")
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .fixedSize()
      .focusable(false)
      .lensTooltip("More actions")
      .accessibilityLabel("More actions for \(run.name)")
    }
  }

  private func tool(_ symbol: String) -> some View {
    Image(systemName: symbol)
      .font(.system(size: AppLayout.IconSize.sm, weight: .medium))
      .foregroundStyle(.secondary)
      .frame(width: Self.toolSize, height: Self.toolSize)
      .contentShape(Rectangle())
      .hoverHighlight()
  }
}

private struct SessionSenderIcon: View {
  let run: CaptureRunSummary
  let sender: CaptureRunDigest.Sender?
  let isRead: Bool
  let size: CGFloat

  var body: some View {
    switch sender {
    case let .app(app):
      TrafficClientAppIcon(app: app, size: size)
        .lensTooltip(verbatim: app.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: app.name))

    case let .client(client):
      let name = client.id == .unknown ? "" : client.localizedDescription()
      glyph(client.id == .unknown ? "doc" : client.symbolName)
        .lensTooltip(verbatim: name)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityHidden(name.isEmpty)

    case nil:
      if run.completedAt == nil {
        glyph("record.circle")
          .accessibilityHidden(true)
      } else if isRead {
        glyph("clock")
          .accessibilityHidden(true)
      } else {
        Color.clear
      }
    }
  }

  private func glyph(_ symbol: String) -> some View {
    Image(systemName: symbol)
      .font(.system(size: AppLayout.IconSize.md))
      .foregroundStyle(.secondary)
  }
}

private struct SessionNameField: View {
  @Bindable var store: StoreOf<SessionsFeature>
  let id: UUID
  @FocusState private var isFocused: Bool

  private static let inset: CGFloat = 5

  var body: some View {
    Text(verbatim: " ")
      .font(.appHeadline)
      .frame(maxWidth: 360)
      .hidden()
      .overlay {
        TextField("Session name", text: $store.nameDraft)
          .textFieldStyle(.plain)
          .font(.appHeadline)
          .focused($isFocused)
          .onSubmit { store.send(.renameCommitted) }
          .onExitCommand { store.send(.renameCancelled) }
          .onChange(of: isFocused) { _, isFocused in
            if !isFocused {
              fieldLeft()
            }
          }
          .onAppear { isFocused = true }
          .onDisappear(perform: fieldLeft)
          .accessibilityIdentifier("sessions-renameField")
      }
      .background {
        let shape = RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md, style: .continuous)
        shape
          .fill(Color("AppSurfaceSecondary", bundle: .main))
          .overlay { shape.strokeBorder(.tint.opacity(0.6), lineWidth: 1.5) }
          .padding(.horizontal, -Self.inset)
          .padding(.vertical, -2)
      }
  }

  private func fieldLeft() {
    if store.renamingRunID == id {
      store.send(.renameCommitted)
    }
  }
}
