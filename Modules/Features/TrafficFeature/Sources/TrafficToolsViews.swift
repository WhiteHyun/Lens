import ButtonsUI
import DesignTokens
import LensFoundation
import MotionUI
import ProxyEngine
import SwiftUI
import TooltipUI
import TransactionDetailUI

extension FocusedValues {
  @Entry public var trafficCommands: TrafficCommands?
}

public struct TrafficCommands: Equatable {
  let tools: TrafficTools
  let loader: TrafficBodyLoader

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.tools === rhs.tools
  }

  @MainActor
  public func showFloatingTraffic() {
    tools.floating.show(tools: tools, loader: loader)
  }

  @MainActor
  public func addMarker() {
    tools.addMarker()
  }
}

struct TrafficToolsMenu: View {
  let tools: TrafficTools
  @Environment(\.trafficBodyLoader) private var loader

  var body: some View {
    Menu {
      if !tools.markers.isEmpty {
        Button("Traffic Markers", systemImage: "flag.2.crossed") { tools.destination = .markers }
      }
      Button("Traffic Waterfall", systemImage: "chart.bar.xaxis") { tools.destination = .waterfall(tools.focusedMarkerID) }
        .disabled(tools.rows.isEmpty)
      if !tools.watches.isEmpty {
        Menu("Remove Watch") {
          ForEach(tools.watches) { field in
            Button(field.title) { tools.remove(field, column: false) }
          }
        }
      }
      if !tools.columns.isEmpty {
        Menu("Remove Column") {
          ForEach(tools.columns) { field in
            Button(field.title) { tools.remove(field, column: true) }
          }
        }
      }
    } label: {
      Label("Traffic Tools", systemImage: "waveform.path.ecg.rectangle")
        .labelStyle(.iconOnly)
        .font(.system(size: AppLayout.IconSize.sm))
        .foregroundStyle(.secondary)
        .frame(width: 32, height: 32)
        .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .hoverHighlight()
    .lensTooltip("Traffic Tools")
    .accessibilityIdentifier("trafficTools")
    .focusedSceneValue(\.trafficCommands, TrafficCommands(tools: tools, loader: loader))
  }
}

struct TrafficToolsSheet: ViewModifier {
  let tools: TrafficTools?
  let save: ((Set<UUID>, String) -> Void)?
  @State private var segment: (Set<UUID>, String)?
  @State private var openedRule: UUID?
  @Environment(\.ruleLinks) private var ruleLinks

  func body(content: Content) -> some View {
    if let tools {
      @Bindable var tools = tools
      content.sheet(item: $tools.destination, onDismiss: { sheetClosed() }) { destination in
        VStack(spacing: 0) {
          HStack {
            Text(title(for: destination)).font(.title2.weight(.semibold))
            Spacer()
            Button("Done") { tools.destination = nil }
              .buttonStyle(.lensQuiet)
              .keyboardShortcut(.cancelAction)
              .accessibilityIdentifier("trafficToolsDone")
          }
          .padding(AppLayout.Padding.lg)
          Divider()
          switch destination {
          case .markers:
            TrafficMarkersView(tools: tools, canSave: save != nil) { ids, name in
              segment = (ids, name)
              tools.destination = nil
            }

          case let .waterfall(id): TrafficWaterfallView(tools: tools, markerID: id)

          case let .rules(row):
            TrafficRulesView(row: row) { ruleID in
              openedRule = ruleID
              tools.destination = nil
            }

          case let .report(row): TrafficReportView(row: row)
          }
        }
        .frame(width: 680, height: 480)
        .buttonsIgnoreActivatingClick()
      }
    } else {
      content
    }
  }

  private func sheetClosed() {
    if let segment {
      self.segment = nil
      save?(segment.0, segment.1)
    }
    if let openedRule {
      self.openedRule = nil
      ruleLinks?.open(openedRule)
    }
  }

  private func title(for destination: TrafficTools.Destination) -> LocalizedStringKey {
    switch destination {
    case .markers: "Traffic Markers"
    case .waterfall: "Traffic Waterfall"
    case .rules: "Why This Rule?"
    case .report: "Debug Snapshot"
    }
  }
}

private struct TrafficMarkersView: View {
  let tools: TrafficTools
  let canSave: Bool
  let save: (Set<UUID>, String) -> Void
  @State private var collapsed: Set<UUID> = []

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Each marker starts a group of requests in the current filter.")
          .font(.appBody).foregroundStyle(.secondary)
        Spacer()
      }.padding(AppLayout.Padding.md)
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(tools.markers.reversed()) { marker in
            let group = tools.segment(marker.id)
            HStack(spacing: AppLayout.Padding.sm) {
              Button {
                if !collapsed.insert(marker.id).inserted {
                  collapsed.remove(marker.id)
                }
              } label: {
                Image(systemName: collapsed.contains(marker.id) ? "chevron.right" : "chevron.down")
                  .foregroundStyle(.secondary)
                  .frame(width: 16, height: 24)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Toggle Requests")
              Menu {
                MarkerColorPicker(tools: tools, marker: marker)
              } label: {
                Image(systemName: "flag.fill")
                  .foregroundStyle(marker.color.fill)
                  .frame(width: 20, height: 24)
                  .contentShape(Rectangle())
              }
              .menuStyle(.button)
              .buttonStyle(.plain)
              .menuIndicator(.hidden)
              .fixedSize()
              .accessibilityLabel("Color")
              TextField("Marker name", text: Binding(
                get: { marker.name },
                set: { tools.rename(marker.id, to: $0, whileTyping: true) },
              ))
              .textFieldStyle(.plain).font(.appHeadline)
              Text(marker.time, style: .time).foregroundStyle(.secondary)
              Text(verbatim: String(group.count)).monospacedDigit()
              if canSave {
                Button("Save Segment…") { save(Set(group.map(\.id)), marker.name) }
                  .buttonStyle(.lensQuiet).disabled(group.isEmpty)
              }
              Button { tools.removeMarker(marker.id) } label: {
                Label("Remove Marker", systemImage: "xmark")
                  .labelStyle(.iconOnly)
                  .foregroundStyle(.secondary)
                  .frame(width: 20, height: 24)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .allowsWindowActivationEvents(false)
            }
            .font(.appBody)
            .padding(.horizontal, AppLayout.Padding.md)
            .frame(height: 40)
            .background(Color.lensBackgroundLower)
            if !collapsed.contains(marker.id) {
              ForEach(group) { row in
                Button {
                  tools.focus(nil)
                  tools.jump = .init(id: row.id)
                  tools.destination = nil
                } label: {
                  HStack {
                    Text(verbatim: "#\(row.sequenceNumber)").foregroundStyle(.secondary)
                    Text(verbatim: TransactionCopyService.methodAndPath(for: row)).lineLimit(1)
                    Spacer()
                    TrafficStatus(row: row)
                  }
                  .font(.appMonoSmall)
                  .padding(.horizontal, AppLayout.Padding.lg)
                  .frame(height: 28)
                  .contentShape(Rectangle())
                }.buttonStyle(.plain)
              }
            }
          }
        }
      }
    }
  }
}

struct TrafficStatus: View {
  let row: HttpTransaction

  var body: some View {
    if let status = row.statusCode {
      Text(verbatim: String(status)).foregroundStyle(Color.forStatusCode(status))
    } else {
      Text(verbatim: TrafficTransactionRow.durationLabel(row))
        .foregroundStyle(row.isTrafficError ? Color.red : .secondary)
    }
  }
}

private struct TrafficWaterfallView: View {
  let tools: TrafficTools
  @State private var rows: [HttpTransaction] = []
  @State private var sample: Date = .init()
  @State private var markerID: UUID?

  init(tools: TrafficTools, markerID: UUID?) {
    self.tools = tools
    _markerID = State(initialValue: markerID)
  }

  var body: some View {
    let scale = TrafficInterval(rows: rows, now: sample)
    VStack(spacing: 0) {
      HStack {
        if !tools.markers.isEmpty {
          Picker("Traffic Markers", selection: $markerID) {
            Text("All Traffic").tag(UUID?.none)
            ForEach(tools.markers) { marker in
              Text(verbatim: marker.name).tag(Optional(marker.id))
            }
          }
          .labelsHidden()
          .font(.appBody)
          .frame(maxWidth: 180)
          .accessibilityIdentifier("waterfallScope")
        }
        Text("Start order · elapsed time").foregroundStyle(.secondary)
        Spacer()
        Text(verbatim: String(format: "%.3f s", scale.duration)).monospacedDigit()
        Button("Refresh", systemImage: "arrow.clockwise") { refresh() }
          .buttonStyle(.borderless).labelStyle(.iconOnly)
          .allowsWindowActivationEvents(false)
      }.padding(AppLayout.Padding.md)
      Divider()
      ScrollView {
        LazyVStack(spacing: 0) {
          if rows.isEmpty {
            Text("No Matching Results").font(.appBody).foregroundStyle(.secondary)
              .padding(AppLayout.Padding.xl)
          }
          ForEach(rows) { row in
            Button {
              tools.focus(nil)
              tools.jump = .init(id: row.id)
              tools.destination = nil
            } label: {
              HStack(spacing: AppLayout.Padding.sm) {
                Text(verbatim: TransactionCopyService.methodAndPath(for: row))
                  .truncationMode(.middle).frame(width: 204, alignment: .leading)
                TrafficStatus(row: row).frame(width: 62)
                GeometryReader { geometry in
                  let left = scale.fraction(row.startTime)
                  let right = scale.fraction(row.completionTime ?? sample)
                  let width = geometry.size.width
                  ZStack(alignment: .leading) {
                    ForEach(0 ..< 5, id: \.self) { mark in
                      Rectangle().fill(Color.lensBorderDefault)
                        .frame(width: 0.5).offset(x: width * CGFloat(mark) / 4)
                    }
                    RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm)
                      .fill(row.isTrafficError ? Color.red : Color.accentColor)
                      .opacity(row.completionTime == nil ? 0.4 : 0.8)
                      .frame(width: max(2, width * (right - left)), height: 8)
                      .offset(x: min(left * width, max(0, width - 2)))
                  }.frame(maxHeight: .infinity)
                }
                Text(verbatim: TrafficTransactionRow.durationLabel(row)).frame(width: 86, alignment: .trailing)
              }
              .padding(.horizontal, AppLayout.Padding.md)
              .frame(height: 28)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("waterfall-\(row.sequenceNumber)")
          }
        }
      }
    }
    .font(.appMonoSmall).lineLimit(1)
    .onAppear { refresh() }
    .onChange(of: tools.rows.map(\.id)) { refresh() }
    .onChange(of: markerID) { refresh() }
    .onChange(of: tools.markers) {
      if !tools.markers.contains(where: { $0.id == markerID }) {
        markerID = nil
      }
      refresh()
    }
  }

  private func refresh() {
    sample = Date()
    let group = markerID.map { tools.segment($0) } ?? tools.rows
    rows = group.sorted { $0.startTime < $1.startTime }
  }
}

extension View {
  @ViewBuilder
  func trafficFields(_ tools: TrafficTools?, row: HttpTransaction) -> some View {
    if let tools {
      environment(\.trafficFieldAction, TrafficFieldAction { location, column in
        tools.add(TrafficField(row: row, location: location), asColumn: column)
      })
    } else {
      self
    }
  }
}

extension EnvironmentValues {
  @Entry var trafficColumnLimit: Int = 0
}

struct TrafficSmartCells: View {
  @Environment(\.trafficColumnLimit) private var limit
  let tools: TrafficTools
  let row: HttpTransaction?

  var body: some View {
    ForEach(tools.columns.suffix(limit)) { field in
      Group {
        if let row {
          if field.matches(row) {
            TrafficReadingLabel(tools: tools, field: field, row: row)
          } else {
            Text(verbatim: "—").foregroundStyle(.tertiary)
          }
        } else {
          HStack(spacing: AppLayout.Padding.xs) {
            Text(verbatim: field.label).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 0)
            Button("Remove Column", systemImage: "xmark") { tools.remove(field, column: true) }
              .buttonStyle(.borderless).labelStyle(.iconOnly)
          }.lensTooltip(verbatim: field.title)
        }
      }.frame(width: Self.width, alignment: .leading)
    }
  }

  static let width: CGFloat = 100
}
