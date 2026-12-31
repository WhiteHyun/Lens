import ButtonsUI
import ClientIconUI
import DesignTokens
import LensFoundation
import MethodBadgeUI
import ProxyEngine
import SwiftUI
import TooltipUI
import TransactionDetailUI

struct RuleHitBadge: View {
  let appliedRules: [AppliedRule]

  var body: some View {
    let kinds = AppliedRule.Kind.displayOrder.filter { kind in
      appliedRules.contains { $0.kind == kind }
    }
    HStack(spacing: 3) {
      ForEach(kinds, id: \.self) { kind in
        Image(systemName: kind.glyph)
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(kind.tint)
          .frame(width: 16, height: 16)
          .background(kind.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm))
      }
    }
    .lensTooltip(verbatim: Self.tooltip(for: appliedRules))
  }

  static func tooltip(for rules: [AppliedRule]) -> String {
    rules
      .map { rule in
        let phase = rule.phase == .request ? String(localized: "request") : String(localized: "response")
        return "\(rule.kind.label) · \(rule.ruleName) (\(phase))"
      }
      .joined(separator: "\n")
  }
}

enum TrafficColumnLayout {
  static let method: CGFloat = TrafficColumns.methodWidth
  static let host: CGFloat = 132
  static let deviceCompact: CGFloat = 16
  static let status: CGFloat = 62
  static let time: CGFloat = 84
}

public struct TrafficColumnHeader<Accessory: View>: View {
  @Environment(TrafficTools.self) private var tools: TrafficTools?
  var compact = false
  var showsDevice = false
  @Binding var columns: TrafficColumns
  var sort: TrafficSort?
  var onSort: ((TrafficSort) -> Void)?
  @ViewBuilder var accessory: () -> Accessory

  public init(
    compact: Bool = false,
    showsDevice: Bool = false,
    columns: Binding<TrafficColumns> = .constant(.default),
    sort: TrafficSort? = nil,
    onSort: ((TrafficSort) -> Void)? = nil,
    @ViewBuilder accessory: @escaping () -> Accessory,
  ) {
    self.compact = compact
    self.showsDevice = showsDevice
    _columns = columns
    self.sort = sort
    self.onSort = onSort
    self.accessory = accessory
  }

  public var body: some View {
    let visible = columns.visible(showsDevice: showsDevice, compact: compact)
    HStack(spacing: TrafficColumns.spacing) {
      if visible.contains(.number) {
        caption(for: .number)
      }
      HStack(spacing: AppLayout.Padding.sm) {
        caption("Method · Path", column: .path)
        accessory()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      ForEach(visible.filter { $0 != .number }, id: \.self) { column in
        caption(for: column)
          .overlay(alignment: .leading) { resizeHandle(for: column) }
      }
      if let tools {
        TrafficSmartCells(tools: tools, row: nil)
      }
    }
    .font(.appCaption.weight(.medium))
    .foregroundStyle(.tertiary)
    .padding(.horizontal, AppLayout.Padding.md)
    .padding(.vertical, AppLayout.Padding.sm)
    .contentShape(Rectangle())
    .contextMenu { columnsMenu }
    .onChange(of: columns.hidden) { sortingColumnMayHaveGone() }
  }

  private func sortingColumnMayHaveGone() {
    guard let sort, let onSort, sort != .newestFirst else { return }
    let sortingColumn = TrafficColumns.Column.allCases.first { $0.sortColumn == sort.column }
    if let sortingColumn, !columns.shows(sortingColumn) {
      onSort(.newestFirst)
    }
  }

  @ViewBuilder
  private var columnsMenu: some View {
    ForEach(TrafficColumns.Column.allCases, id: \.self) { column in
      Toggle(column.menuTitle, isOn: $columns[shows: column])
    }
    Divider()
    Button("Reset Columns") { columns = .default }
  }

  @ViewBuilder
  private func caption(for column: TrafficColumns.Column) -> some View {
    let alignment: Alignment = column.isTrailing ? .trailing : .leading
    if column == .device, compact {
      Color.clear.frame(width: TrafficColumnLayout.deviceCompact, height: 1)
    } else if let sortColumn = column.sortColumn {
      caption(column.caption, column: sortColumn)
        .frame(width: columns.width(column), alignment: alignment)
    } else {
      Text(column.caption)
        .lineLimit(1)
        .frame(width: columns.width(column), alignment: alignment)
    }
  }

  @ViewBuilder
  private func resizeHandle(for column: TrafficColumns.Column) -> some View {
    if !(column == .device && compact) {
      TrafficColumnResizeHandle(width: columns.width(column)) { columns.setWidth($0, for: column) }
        .offset(x: -(TrafficColumns.spacing + TrafficColumnResizeHandle.hitWidth) / 2)
    }
  }

  @ViewBuilder
  private func caption(_ title: LocalizedStringKey, column: TrafficTableColumnID) -> some View {
    if let onSort {
      TrafficSortCaption(title: title, direction: direction(of: column)) {
        onSort((sort ?? .newestFirst).tapping(column))
      }
    } else {
      Text(title).lineLimit(1)
    }
  }

  private func direction(of column: TrafficTableColumnID) -> Bool? {
    guard let sort, sort.column == column else { return nil }
    return sort.ascending
  }
}

extension TrafficColumns.Column {
  var caption: LocalizedStringKey {
    switch self {
    case .number: "#"
    case .host: "Host"
    case .device: "Client"
    case .status: "Status"
    case .rule: "Rule"
    case .time: "Time"
    case .duration: "Duration"
    case .requestSize: "Request"
    case .size: "Size"
    }
  }

  var menuTitle: LocalizedStringKey {
    switch self {
    case .number: "Number"
    case .requestSize: "Request Size"
    case .device: "Client (Mixed Captures)"
    default: caption
    }
  }
}

struct TrafficColumnResizeHandle: View {
  static let hitWidth: CGFloat = 8

  let width: CGFloat
  let onResize: (CGFloat) -> Void

  @State private var dragStartWidth: CGFloat?
  @State private var isHovered = false

  var body: some View {
    Color.clear
      .frame(width: Self.hitWidth)
      .frame(maxHeight: .infinity)
      .overlay {
        if isHovered || dragStartWidth != nil {
          Rectangle()
            .fill(Color.primary.opacity(0.25))
            .frame(width: 1)
        }
      }
      .contentShape(Rectangle())
      .pointerStyle(.columnResize)
      .onHover { isHovered = $0 }
      .gesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
          .onChanged(dragChanged)
          .onEnded { _ in dragStartWidth = nil }
      )
      .accessibilityHidden(true)
  }

  private func dragChanged(_ value: DragGesture.Value) {
    let start = dragStartWidth ?? width
    dragStartWidth = start
    onResize(start - value.translation.width)
  }
}

struct TrafficSortCaption: View {
  let title: LocalizedStringKey
  let direction: Bool?
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 2) {
        Text(title)
          .lineLimit(1)
        if let direction {
          Image(systemName: direction ? "chevron.up" : "chevron.down")
            .font(.system(size: 7, weight: .bold))
        }
      }
      .foregroundStyle(direction == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
      .padding(.horizontal, 4)
      .padding(.vertical, 2)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverHighlight(cornerRadius: AppLayout.CornerRadius.sm)
    .padding(.horizontal, -4)
    .accessibilityLabel(Text(title))
    .accessibilityValue(accessibilityValue)
    .accessibilityHint("Sorts the list by this column")
  }

  private var accessibilityValue: Text {
    switch direction {
    case true?: Text("Sorted ascending")
    case false?: Text("Sorted descending")
    case nil: Text("")
    }
  }
}

struct TrafficDeviceLabel: View {
  let client: TrafficClient
  var app: TrafficClientApp?
  var compact = false
  var width: CGFloat = TrafficColumns.defaultWidths[.device] ?? 92

  var body: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Group {
        if let app {
          TrafficClientAppIcon(app: app)
        } else {
          Image(systemName: client.symbolName)
            .font(.system(size: 11))
        }
      }
      .frame(width: TrafficColumnLayout.deviceCompact)
      if !compact {
        Group {
          if let app, let simulator = app.simulator {
            ViewThatFits(in: .horizontal) {
              HStack(spacing: AppLayout.Padding.xs) {
                Text(verbatim: app.name)
                Text(verbatim: simulator.name)
                  .foregroundStyle(.tertiary)
              }
              Text(verbatim: simulator.name)
            }
          } else {
            Text(verbatim: app?.name ?? client.localizedName())
          }
        }
        .font(.appCaption)
        .lineLimit(1)
      }
    }
    .foregroundStyle(.secondary)
    .frame(width: compact ? TrafficColumnLayout.deviceCompact : width, alignment: .leading)
    .lensTooltip(verbatim: description)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: description))
  }

  private var description: String {
    let device = client.localizedDescription()
    return app.map { "\($0.name) · \(device)" } ?? device
  }
}

struct LensOriginTag: View {
  var body: some View {
    Label(TrafficOrigin.lens.displayName, systemImage: TrafficOrigin.lens.symbolName)
      .labelStyle(.titleAndIcon)
      .font(.appBadge)
      .foregroundStyle(.secondary)
      .padding(.horizontal, 4)
      .padding(.vertical, 1)
      .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      .fixedSize()
      .lensTooltip("Sent by Lens")
  }
}

struct NPlusOneTag: View {
  var body: some View {
    Label("N+1", systemImage: "square.stack.3d.down.right")
      .labelStyle(.titleAndIcon)
      .font(.appBadge)
      .foregroundStyle(.secondary)
      .padding(.horizontal, 4)
      .padding(.vertical, 1)
      .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      .fixedSize()
      .lensTooltip("One of 5 or more calls for one item after another, each within a second of the last")
      .accessibilityIdentifier("nPlusOneTag")
  }
}

struct DuplicateCallTag: View {
  let method: String

  static func isWrite(_ method: String) -> Bool {
    ["POST", "PUT", "PATCH", "DELETE"].contains(method.uppercased())
  }

  var body: some View {
    let isWrite = Self.isWrite(method)
    Label { isWrite ? Text("Sent Twice") : Text("Duplicate") } icon: { Image(systemName: "square.on.square") }
      .labelStyle(.titleAndIcon)
      .font(.appBadge)
      .foregroundStyle(isWrite ? AnyShapeStyle(Color.lensTextWarning) : AnyShapeStyle(.secondary))
      .padding(.horizontal, 4)
      .padding(.vertical, 1)
      .background(
        isWrite ? Color.lensFillWarningWeak : Color.secondary.opacity(0.12),
        in: RoundedRectangle(cornerRadius: 4, style: .continuous),
      )
      .fixedSize()
      .lensTooltip(
        isWrite
          ? "The same request was sent again while the first was waiting, or within 2 seconds of it"
          : "Repeats a call made while the first was waiting, or within 2 seconds of it"
      )
      .accessibilityIdentifier("duplicateCallTag")
  }
}

public struct TrafficTransactionRow: View {
  @Environment(TrafficTools.self) private var tools: TrafficTools?
  let transaction: HttpTransaction
  var compact = false
  var client: TrafficClient?
  var columns: TrafficColumns = .default

  public init(
    transaction: HttpTransaction,
    compact: Bool = false,
    client: TrafficClient? = nil,
    columns: TrafficColumns = .default,
  ) {
    self.transaction = transaction
    self.compact = compact
    self.client = client
    self.columns = columns
  }

  public var body: some View {
    let visible = columns.visible(showsDevice: client != nil, compact: compact)
    HStack(spacing: TrafficColumns.spacing) {
      if visible.contains(.number) {
        cell(for: .number)
      }
      MethodBadge(method: transaction.isWebSocket ? "WS" : transaction.method)
        .frame(width: TrafficColumns.methodWidth, alignment: .leading)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: AppLayout.Padding.xs) {
          if transaction.isUninspectedTunnel {
            Image(systemName: "lock")
              .font(.system(size: 9, weight: .medium))
              .foregroundStyle(.secondary)
              .accessibilityLabel("Not inspected")
          }
          Text(Self.titleLabel(transaction))
            .font(.appMonoSmall)
          if transaction.isSentByLens {
            LensOriginTag()
          }
          if transaction.isDuplicate {
            DuplicateCallTag(method: transaction.method)
          }
          if transaction.isNPlusOne {
            NPlusOneTag()
          }
        }
        if compact, columns.shows(.host) {
          HStack(spacing: AppLayout.Padding.xs) {
            Text(verbatim: transaction.isUninspectedTunnel ? String(localized: "Not inspected") : Self.hostLabel(transaction))
              .foregroundStyle(.secondary)
            if client != nil, let simulator = transaction.clientApp?.simulator {
              Text(verbatim: simulator.name)
                .foregroundStyle(.tertiary)
            }
          }
          .font(.appCaption)
        }
      }
      .lineLimit(1)
      .truncationMode(.middle)
      .frame(maxWidth: .infinity, alignment: .leading)
      .lensTooltip(verbatim: Self.titleTooltip(transaction))
      ForEach(visible.filter { $0 != .number }, id: \.self) { column in
        cell(for: column)
      }
      if let tools {
        TrafficSmartCells(tools: tools, row: transaction)
      }
    }
    .opacity(transaction.isUninspectedTunnel ? 0.5 : 1)
  }

  @ViewBuilder
  private func cell(for column: TrafficColumns.Column) -> some View {
    let width = columns.width(column)
    let alignment: Alignment = column.isTrailing ? .trailing : .leading
    switch column {
    case .number:
      Text(verbatim: "\(transaction.sequenceNumber)")
        .font(.appMonoSmall)
        .foregroundStyle(.tertiary)
        .frame(width: width, alignment: alignment)

    case .host:
      Text(verbatim: transaction.isUninspectedTunnel ? "" : Self.hostLabel(transaction))
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(width: width, alignment: alignment)
        .lensTooltip(verbatim: transaction.host)

    case .device:
      if let client {
        TrafficDeviceLabel(client: client, app: transaction.clientApp, compact: compact, width: width)
      }

    case .status:
      StatusBadge(statusCode: transaction.statusCode)
        .frame(width: width, alignment: alignment)

    case .rule:
      RuleHitBadge(appliedRules: transaction.appliedRules)
        .frame(width: width, alignment: alignment)

    case .time:
      Text(Self.timeLabel(transaction))
        .font(.appMonoSmall)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(width: width, alignment: alignment)
        .lensTooltip("Started \(Self.dateLabel(transaction)) \(Self.preciseTimeLabel(transaction))")

    case .duration:
      Text(Self.durationLabel(transaction))
        .font(.appMonoSmall)
        .foregroundStyle(transaction.connectionState == .failed ? Color.red : .primary)
        .lineLimit(1)
        .frame(width: width, alignment: alignment)

    case .requestSize:
      Text(Self.byteLabel(transaction.requestSize))
        .font(.appCaption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(width: width, alignment: alignment)

    case .size:
      Text(Self.sizeLabel(transaction))
        .font(.appCaption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(width: width, alignment: alignment)
    }
  }

  public static func titleLabel(_ transaction: HttpTransaction) -> String {
    transaction.isUninspectedTunnel ? hostLabel(transaction) : pathLabel(transaction)
  }

  static func titleTooltip(_ transaction: HttpTransaction) -> String {
    let address = transaction.url.absoluteString
    return transaction.isUninspectedTunnel ? "\(address)\n\(String(localized: "Not inspected"))" : address
  }

  public static func pathLabel(_ transaction: HttpTransaction) -> String {
    let path = transaction.url.path.isEmpty ? "/" : transaction.url.path
    return path + (transaction.url.query.map { "?\($0)" } ?? "")
  }

  public static func durationLabel(_ transaction: HttpTransaction) -> String {
    if transaction.connectionState != .failed, let duration = transaction.duration {
      return TransactionTiming.formatDuration(duration)
    }
    switch transaction.connectionState {
    case .failed: return transaction.isCancelled ? String(localized: "Cancelled") : String(localized: "Failed")
    case .breakpointed: return String(localized: "Paused")
    case .webSocket: return String(localized: "connection.open", defaultValue: "Open")
    case .responseHeaderReceived: return String(localized: "Receiving")
    case .connecting, .requestSent: return String(localized: "Pending")
    case .completed: return "—"
    }
  }

  private static let dateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
  }()

  private static let timeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    return formatter
  }()

  private static let preciseTimeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss.SSS"
    return formatter
  }()

  static func dateLabel(_ transaction: HttpTransaction) -> String {
    dateFormatter.string(from: transaction.startTime)
  }

  static func timeLabel(_ transaction: HttpTransaction) -> String {
    timeFormatter.string(from: transaction.startTime)
  }

  static func preciseTimeLabel(_ transaction: HttpTransaction) -> String {
    preciseTimeFormatter.string(from: transaction.startTime)
  }

  public static func hostLabel(_ transaction: HttpTransaction) -> String {
    let defaultPort = transaction.isHTTPS ? ":443" : ":80"
    let host = transaction.host
    return host.hasSuffix(defaultPort) ? String(host.dropLast(defaultPort.count)) : host
  }

  public static func hostLabel(_ host: String) -> String {
    for port in [":443", ":80"] where host.hasSuffix(port) {
      return String(host.dropLast(port.count))
    }
    return host
  }

  static func sizeLabel(_ transaction: HttpTransaction) -> String {
    if transaction.isWebSocket {
      return "\(transaction.webSocketMessageCount) msg"
    }
    return byteLabel(transaction.responseSize ?? transaction.requestSize)
  }

  public static func byteLabel(_ bytes: Int) -> String {
    switch bytes {
    case 1_048_576...: String(format: "%.1f MB", Double(bytes) / 1_048_576)
    case 1024...: String(format: "%.1f KB", Double(bytes) / 1024)
    default: "\(bytes) B"
    }
  }
}
