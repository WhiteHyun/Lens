import DesignTokens
import ProxyEngine
import SwiftUI
import TooltipUI

struct TrafficMarkerLayout {
  struct Entry: Equatable {
    let index: Int
    var count: Int
  }

  private(set) var entries: [UUID: Entry] = [:]
  private(set) var isOrdered = true

  init() {
  }

  @MainActor
  init(rows: [HttpTransaction], markers: [TrafficTools.Marker], newestFirst: Bool) {
    guard !markers.isEmpty else { return }
    var next = 0
    var anchor: UUID?
    var previous: Int?
    for offset in rows.indices {
      let row = rows[newestFirst ? rows.count - 1 - offset : offset]
      if let previous, previous > row.sequenceNumber {
        isOrdered = false
        entries.removeAll()
        return
      }
      previous = row.sequenceNumber
      while next < markers.count, markers[next].after < row.sequenceNumber {
        next += 1
        anchor = nil
      }
      guard next > 0 else { continue }
      if let anchor {
        entries[anchor]?.count += 1
      } else {
        anchor = row.id
        entries[row.id] = Entry(index: next - 1, count: 1)
      }
    }
  }
}

extension TrafficSort {
  var supportsMarkers: Bool {
    column == .time || column == .sequenceNumber
  }
}

@MainActor
@Observable
final class TrafficMarkerDrag {
  private(set) var position: CGPoint?
  @ObservationIgnored var frames: [UUID: CGRect] = [:]

  func update(_ point: CGPoint) {
    position = point
  }

  func reset() {
    position = nil
    frames.removeAll()
  }

  func destination(at point: CGPoint) -> UUID? {
    frames.first { $0.value.insetBy(dx: 0, dy: -8).contains(point) }?.key
  }
}

struct TrafficMarkerGap: View {
  let tools: TrafficTools
  let row: HttpTransaction
  let ascending: Bool
  @Environment(TrafficListPlacement.self) private var placement: TrafficListPlacement?
  @State private var hovered = false

  var body: some View {
    let drag = tools.markerDrag
    Color.clear
      .frame(height: 8)
      .overlay(alignment: .leading) {
        if let point = drag.position {
          GeometryReader { geometry in
            let frame = geometry.frame(in: .global)
            Color.clear
              .onChange(of: frame, initial: true) { drag.frames[row.id] = frame }
              .onDisappear { drag.frames[row.id] = nil }
            if frame.insetBy(dx: 0, dy: -8).contains(point) {
              Rectangle().fill(Color.accentColor).frame(height: 2)
                .frame(maxHeight: .infinity)
            }
          }.allowsHitTesting(false)
        } else if hovered {
          TrafficMarkerInsertion { tools.addMarker(startingAt: row, editName: true) }
        }
      }
      .onHover { hovered = $0 && drag.position == nil && placement?.isButtonDown() != true }
      .onDisappear { hovered = false }
      .offset(y: ascending ? -4 : 4)
  }
}

private struct TrafficMarkerInsertion: View {
  let insert: () -> Void
  @Environment(TrafficListPlacement.self) private var placement: TrafficListPlacement?
  @State private var isReady = false

  var body: some View {
    if isReady {
      Button(action: insert) {
        Rectangle().fill(Color.accentColor).frame(height: 1)
          .overlay(alignment: .leading) {
            Label("Insert Marker", systemImage: "plus")
              .font(.appCaption.weight(.semibold))
              .foregroundStyle(.primary)
              .padding(.horizontal, AppLayout.Padding.sm)
              .frame(height: 18)
              .background(Color.lensBackgroundFloated, in: .rect(cornerRadius: AppLayout.CornerRadius.sm))
              .overlay { RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm).strokeBorder(Color.accentColor) }
              .padding(.leading, AppLayout.Padding.md)
          }
          .frame(maxHeight: .infinity)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("insertTrafficMarker")
    } else {
      Color.clear
        .allowsHitTesting(false)
        .task {
          repeat {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
          } while placement?.isButtonDown() == true || placement?.expectsSecondClick == true
          isReady = true
        }
    }
  }
}

struct TrafficMarkerLine: View {
  static let height: CGFloat = 30

  let tools: TrafficTools
  let marker: TrafficTools.Marker
  let count: Int
  let ascending: Bool
  let save: ((Set<UUID>, String) -> Void)?
  @Environment(TrafficListPlacement.self) private var placement: TrafficListPlacement?
  @State private var draft = ""
  @FocusState private var editing: Bool
  @GestureState private var dragging = false

  var body: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: "flag.fill")
        .foregroundStyle(marker.color.fill)
        .frame(width: 20, height: 24)
        .lensTooltip("Drag to Move Marker")
        .accessibilityIdentifier("trafficMarkerFlag-\(marker.after)")
      if tools.editingMarkerID == marker.id {
        editor
      } else {
        Button {
          tools.editingMarkerID = marker.id
        } label: {
          Text(verbatim: marker.name).font(.appBody.weight(.semibold)).lineLimit(1)
        }
        .buttonStyle(.plain)
        .lensTooltip(verbatim: marker.name)
        .accessibilityIdentifier("activeTrafficMarker")
        Text(marker.time, format: .dateTime.hour().minute().second()).foregroundStyle(.secondary).monospacedDigit()
        Rectangle().fill(marker.color.fill.opacity(0.65)).frame(minWidth: 16, maxWidth: .infinity).frame(height: 1)
        if count > 0 {
          Button { segmentChosen() } label: {
            let title: LocalizedStringKey = count == 1 ? "1 request" : "\(count) requests"
            Label(title, systemImage: ascending ? "arrow.down" : "arrow.up")
              .foregroundStyle(.lensChrome)
              .fixedSize()
          }
          .buttonStyle(.borderless)
          .lensTooltip("Show Only This Segment")
          .accessibilityIdentifier("trafficMarkerFocus-\(marker.after)")
        } else {
          Text("Waiting for next request").foregroundStyle(.secondary)
        }
        Menu { options } label: {
          Label("Traffic Markers", systemImage: "ellipsis")
            .labelStyle(.iconOnly)
            .foregroundStyle(.lensChrome)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityIdentifier("trafficMarkerMenu-\(marker.after)")
      }
    }
    .padding(.horizontal, AppLayout.Padding.md)
    .font(.appCaption)
    .frame(maxWidth: .infinity)
    .frame(height: Self.height)
    .background(Color.lensBackgroundDefault)
    .contentShape(Rectangle())
    .simultaneousGesture(moveGesture, isEnabled: tools.editingMarkerID != marker.id)
    .onChange(of: dragging) {
      if !dragging {
        tools.markerDrag.reset()
      }
    }
    .tint(Color.lensChromeActive)
    .contextMenu { options }
  }

  private var moveGesture: some Gesture {
    DragGesture(minimumDistance: 4, coordinateSpace: .global)
      .updating($dragging) { _, active, _ in active = true }
      .onChanged { tools.markerDrag.update($0.location) }
      .onEnded { value in
        defer { tools.markerDrag.reset() }
        if
          let id = tools.markerDrag.destination(at: value.location),
          let row = tools.rows.first(where: { $0.id == id }) {
          tools.moveMarker(marker.id, startingAt: row)
        }
      }
  }

  private var editor: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      TextField("Marker name", text: $draft)
        .font(.appBody)
        .focused($editing)
        .accessibilityIdentifier("trafficMarkerName")
        .onAppear {
          draft = tools.pendingMarkerID == marker.id ? "" : marker.name
          editing = true
        }
        .onSubmit { commit() }
        .onExitCommand { tools.finishEditing(cancel: true) }
        .onChange(of: editing) {
          if !editing {
            commit()
          }
        }
        .onDisappear { commit() }
      Button("Done", systemImage: "checkmark") { commit() }
      Button("Cancel", systemImage: "xmark") { tools.finishEditing(cancel: true) }
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.borderless)
  }

  private func segmentChosen() {
    placement?.rowsWillChange(from: tools.listedRows.count, to: count)
    tools.focus(marker.id)
  }

  private func commit() {
    guard tools.editingMarkerID == marker.id else { return }
    tools.rename(marker.id, to: draft)
    tools.finishEditing()
  }

  @ViewBuilder
  private var options: some View {
    MarkerColorPicker(tools: tools, marker: marker)
    Button("Rename", systemImage: "pencil") { tools.editingMarkerID = marker.id }
    if count > 0 {
      Button("Show Only This Segment", systemImage: "line.3.horizontal.decrease") { segmentChosen() }
      Button("Traffic Waterfall", systemImage: "chart.bar.xaxis") { tools.destination = .waterfall(marker.id) }
      if let save {
        Button("Save Segment…", systemImage: "archivebox") {
          let ids = Set(tools.segment(marker.id).map(\.id))
          if !ids.isEmpty {
            save(ids, marker.name)
          }
        }
      }
    }
    Divider()
    Button("Remove Marker", systemImage: "trash", role: .destructive) { tools.removeMarker(marker.id) }
  }
}

struct MarkerColorPicker: View {
  let tools: TrafficTools
  let marker: TrafficTools.Marker

  var body: some View {
    Picker("Color", selection: Binding(
      get: { marker.color },
      set: { tools.setColor($0, for: marker.id) },
    )) {
      ForEach(LensIdentityColor.palette) { entry in
        Label { Text(entry.name) } icon: { Image(nsImage: entry.swatch) }
          .tag(entry)
      }
    }
    .pickerStyle(.menu)
  }
}

struct TrafficMarkerScope: View {
  let tools: TrafficTools
  let sort: TrafficSort
  let orderByRequest: () -> Void

  var body: some View {
    if let id = tools.focusedMarkerID, let marker = tools.markers.first(where: { $0.id == id }) {
      HStack {
        Label {
          Text(verbatim: marker.name).lineLimit(1)
        } icon: {
          Image(systemName: "flag.fill").foregroundStyle(marker.color.fill)
        }
        Spacer()
        Button("Show All Traffic") { tools.focus(nil) }
          .accessibilityIdentifier("trafficMarkerShowAll")
      }
      .font(.appBody).buttonStyle(.borderless)
      .tint(Color.lensChromeActive)
      .padding(.horizontal, AppLayout.Padding.md)
      .frame(height: 28)
      .background(marker.color.fill.opacity(0.09))
    } else if !tools.markers.isEmpty, !sort.supportsMarkers || !tools.layout.isOrdered {
      HStack {
        Button("Traffic Markers", systemImage: "flag") { tools.destination = .markers }
        Spacer()
        Button("Show in Request Order", action: orderByRequest)
      }
      .font(.appBody).buttonStyle(.borderless)
      .tint(Color.lensChromeActive)
      .padding(.horizontal, AppLayout.Padding.md)
      .frame(height: 28)
    }
  }
}
