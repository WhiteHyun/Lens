#if DEBUG
import AppKit
import Darwin
import DesignTokens
import ProxyEngine
import SwiftUI

struct TrafficListPerfSpikeView: View {
  enum Renderer: String, CaseIterable, Identifiable {
    case list = "SwiftUI List"
    case lazyVStack = "ScrollView + LazyVStack"

    var id: String {
      rawValue
    }
  }

  private static let viewportCoordinateSpace = "traffic-list-perf-viewport"

  @State private var renderer: Renderer = .list
  @State private var transactions: [HttpTransaction] = []
  @State private var targetCount = 100_000
  @State private var isAppending = false
  @State private var appendTask: Task<Void, Never>?
  @State private var burstSize = 1
  @State private var nextSequence = 1
  @State private var renderGeneration = 0
  @State private var measuresViewportDrift = true
  @State private var driftMetrics: ViewportDriftMetrics = .init()
  @State private var driftProbe: ViewportDriftProbe = .init()
  @State private var listScrollPosition: ScrollPosition = .init(idType: UUID.self)
  @State private var lazyScrollPosition: ScrollPosition = .init(idType: UUID.self)
  @State private var isFollowingNewest = true

  var body: some View {
    VStack(spacing: 0) {
      controlBar
      Divider()
      renderArea
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .onDisappear {
      appendTask?.cancel()
    }
    .onChange(of: renderer) {
      rendererChanged()
    }
    .onChange(of: measuresViewportDrift) {
      resetDriftMeasurement()
    }
  }

  private var controlBar: some View {
    VStack(spacing: AppLayout.Padding.sm) {
      HStack(spacing: AppLayout.Padding.md) {
        Picker("", selection: $renderer) {
          ForEach(Renderer.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 430)

        Divider().frame(height: 18)

        Text("Rows: \(transactions.count)")
          .monospacedDigit()
          .foregroundStyle(.secondary)

        Menu("Generate \(Self.countLabel(targetCount))") {
          ForEach([1, 20, 1000, 10000, 50000, 100_000, 200_000], id: \.self) { count in
            Button("\(Self.countLabel(count)) rows") {
              targetCount = count
              regenerate(count)
            }
          }
        }
        .frame(width: 150)

        Menu("Burst \(burstSize)") {
          ForEach([1, 10, 50, 200], id: \.self) { count in
            Button("\(count) rows") { burstSize = count }
          }
        }
        .frame(width: 90)

        Button("Prepend") { prependTransactions(count: burstSize) }
          .disabled(transactions.isEmpty)

        Toggle("Live prepend", isOn: $isAppending)
          .toggleStyle(.switch)
          .onChange(of: isAppending) { _, on in
            on ? startAppending() : stopAppending()
          }

        Spacer()

        MemoryMeter()
        FPSMeter()
      }

      HStack(spacing: AppLayout.Padding.md) {
        Toggle("Measure viewport drift", isOn: $measuresViewportDrift)
          .toggleStyle(.switch)

        Divider().frame(height: 18)

        Text(isFollowingNewest ? "following newest" : "browsing")
          .foregroundStyle(isFollowingNewest ? Color.green : Color.secondary)

        driftReadout

        Spacer()

        Text("drift = anchor row minY after prepend − before prepend")
          .font(.caption)
          .foregroundStyle(.tertiary)

        Button("Reset") { resetDriftMeasurement() }
          .disabled(driftMetrics.attemptedCount == 0)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, AppLayout.Padding.sm)
  }

  private var driftReadout: some View {
    HStack(spacing: AppLayout.Padding.md) {
      metricLabel("latest", value: driftMetrics.latestDrift)
      metricLabel("p95", value: driftMetrics.p95AbsoluteDrift, usesAbsoluteValue: true)
      metricLabel("max", value: driftMetrics.maximumAbsoluteDrift, usesAbsoluteValue: true)
      Text("samples \(driftMetrics.resolvedCount)/\(driftMetrics.attemptedCount)")
      if driftMetrics.unresolvedCount > 0 {
        Text("unresolved \(driftMetrics.unresolvedCount)")
          .foregroundStyle(.orange)
      }
    }
    .font(.caption.monospacedDigit())
    .foregroundStyle(.secondary)
  }

  private func metricLabel(_ label: String, value: CGFloat?, usesAbsoluteValue: Bool = false) -> some View {
    let displayedValue = value.map { usesAbsoluteValue ? abs($0) : $0 }
    return Text("\(label) \(displayedValue.map(Self.pointLabel) ?? "—")")
      .foregroundStyle(driftColor(displayedValue))
  }

  private func driftColor(_ drift: CGFloat?) -> Color {
    guard let drift else { return .secondary }
    switch abs(drift) {
    case ..<0.5: return .green
    case ..<4: return .orange
    default: return .red
    }
  }

  @ViewBuilder
  private var renderArea: some View {
    switch renderer {
    case .list:
      List(transactions) { transaction in
        instrumentedRow(transaction)
      }
      .listStyle(.plain)
      .scrollTargetLayout()
      .scrollPosition($listScrollPosition, anchor: .top)
      .modifier(ViewportProbeModifier(
        coordinateSpaceName: Self.viewportCoordinateSpace,
        probe: driftProbe,
        isFollowingNewest: $isFollowingNewest,
      ))

    case .lazyVStack:
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(transactions) { transaction in
            instrumentedRow(transaction)
              .overlay(alignment: .bottom) { Divider() }
          }
        }
        .scrollTargetLayout()
      }
      .scrollPosition($lazyScrollPosition, anchor: .top)
      .modifier(ViewportProbeModifier(
        coordinateSpaceName: Self.viewportCoordinateSpace,
        probe: driftProbe,
        isFollowingNewest: $isFollowingNewest,
      ))
    }
  }

  private func instrumentedRow(_ transaction: HttpTransaction) -> some View {
    let measuresViewportDrift = measuresViewportDrift
    let renderGeneration = renderGeneration
    let coordinateSpace = Self.viewportCoordinateSpace
    return SpikeRow(transaction: transaction)
      .id(transaction.id)
      .onGeometryChange(for: ViewportRowGeometry?.self) { proxy in
        guard measuresViewportDrift else { return nil }
        return ViewportRowGeometry(
          generation: renderGeneration,
          frame: proxy.frame(in: .named(coordinateSpace)),
        )
      } action: { geometry in
        guard let geometry else { return }
        driftProbe.recordFrame(transactionID: transaction.id, geometry: geometry)
        if let sample = driftProbe.sample(for: transaction.id, geometry: geometry) {
          driftMetrics.record(sample)
        }
      }
  }

  private func regenerate(_ count: Int) {
    stopAppending()
    isAppending = false
    resetDriftMeasurement()
    transactions = Self.makeTransactions(count, startingAt: 1)
    nextSequence = count + 1
    renderGeneration += 1
    listScrollPosition = .init(idType: UUID.self)
    lazyScrollPosition = .init(idType: UUID.self)
    isFollowingNewest = true
  }

  private func startAppending() {
    appendTask?.cancel()
    appendTask = Task { @MainActor in
      while !Task.isCancelled {
        prependTransactions(count: burstSize)
        try? await Task.sleep(for: .milliseconds(100))
      }
    }
  }

  private func prependTransactions(count: Int) {
    guard count > 0 else { return }

    let shouldFollowNewest = isFollowingNewest
    let nextGeneration = renderGeneration + 1
    if measuresViewportDrift, !shouldFollowNewest {
      let preparedAnchor = driftProbe.prepareMeasurement(generation: nextGeneration)
      driftMetrics.beginMeasurement(hasAnchor: preparedAnchor)
    }

    let burst = Self.makeTransactions(count, startingAt: nextSequence)
    nextSequence += burst.count
    renderGeneration = nextGeneration
    transactions.insert(contentsOf: burst.reversed(), at: 0)

    guard shouldFollowNewest else { return }
    switch renderer {
    case .list:
      listScrollPosition.scrollTo(edge: .top)
    case .lazyVStack:
      lazyScrollPosition.scrollTo(edge: .top)
    }
  }

  private func stopAppending() {
    appendTask?.cancel()
    appendTask = nil
  }

  private func resetDriftMeasurement() {
    driftProbe.reset()
    driftMetrics = ViewportDriftMetrics()
  }

  private func rendererChanged() {
    isFollowingNewest = true
    resetDriftMeasurement()
  }

  private static func countLabel(_ count: Int) -> String {
    count >= 1000 ? "\(count / 1000)k" : "\(count)"
  }

  private static func pointLabel(_ value: CGFloat) -> String {
    String(format: "%+.1fpt", value)
  }

  static func makeTransactions(_ count: Int, startingAt start: Int) -> [HttpTransaction] {
    let methods = ["GET", "POST", "PUT", "DELETE", "PATCH"]
    let hosts = ["api.lens.dev", "cdn.lens.dev", "ws.lens.dev", "auth.lens.dev"]
    let statuses = [200, 200, 200, 301, 404, 500, 101]
    return (0 ..< count).map { offset in
      let index = start + offset
      let host = hosts[index % hosts.count]
      let url = URL(string: "https://\(host)/v1/resource/\(index)") ?? URL(fileURLWithPath: "/")
      let transaction = HttpTransaction(
        sequenceNumber: index,
        method: methods[index % methods.count],
        url: url,
        host: host,
        requestHeaders: [],
        requestBody: nil,
        requestSize: 256 + index % 2048,
        isHTTPS: true,
      )
      transaction.statusCode = statuses[index % statuses.count]
      transaction.responseSize = 128 + index % 4096
      transaction.completionTime = transaction.startTime.addingTimeInterval(Double(index % 500) / 1000)
      return transaction
    }
  }
}

private nonisolated struct ViewportRowGeometry: Equatable, Sendable {
  let generation: Int
  let frame: CGRect
}

private struct ViewportDriftSample {
  let generation: Int
  let drift: CGFloat
}

private final class ViewportDriftProbe {
  private struct PendingMeasurement {
    let transactionID: UUID
    let baselineMinY: CGFloat
  }

  private var frames: [UUID: ViewportRowGeometry] = [:]
  private var visibleTransactionIDs: Set<UUID> = []
  private var pendingMeasurements: [Int: PendingMeasurement] = [:]
  private var viewportSize: CGSize = .zero

  func updateViewportSize(_ size: CGSize) {
    viewportSize = size
  }

  func updateVisibleTransactionIDs(_ ids: [UUID]) {
    visibleTransactionIDs = Set(ids)

    let pendingIDs = Set(pendingMeasurements.values.map(\.transactionID))
    frames = frames.filter { visibleTransactionIDs.contains($0.key) || pendingIDs.contains($0.key) }
  }

  func recordFrame(transactionID: UUID, geometry: ViewportRowGeometry) {
    frames[transactionID] = geometry
  }

  @discardableResult
  func prepareMeasurement(generation: Int) -> Bool {
    pendingMeasurements = pendingMeasurements.filter { $0.key >= generation - 10 }

    guard let anchor = topVisibleAnchor() else { return false }
    pendingMeasurements[generation] = PendingMeasurement(
      transactionID: anchor.id,
      baselineMinY: anchor.frame.minY,
    )
    return true
  }

  func sample(for transactionID: UUID, geometry: ViewportRowGeometry) -> ViewportDriftSample? {
    guard
      let pending = pendingMeasurements[geometry.generation],
      pending.transactionID == transactionID
    else {
      return nil
    }

    return ViewportDriftSample(
      generation: geometry.generation,
      drift: geometry.frame.minY - pending.baselineMinY,
    )
  }

  func reset() {
    frames.removeAll(keepingCapacity: true)
    visibleTransactionIDs.removeAll(keepingCapacity: true)
    pendingMeasurements.removeAll(keepingCapacity: true)
    viewportSize = .zero
  }

  private func topVisibleAnchor() -> (id: UUID, frame: CGRect)? {
    guard viewportSize.width > 0, viewportSize.height > 0 else { return nil }

    let viewport = CGRect(origin: .zero, size: viewportSize)
    let candidateIDs = visibleTransactionIDs.isEmpty ? Set(frames.keys) : visibleTransactionIDs

    return candidateIDs.compactMap { id -> (id: UUID, frame: CGRect)? in
      guard
        let frame = frames[id]?.frame,
        frame.width.isFinite,
        frame.height.isFinite,
        frame.intersects(viewport)
      else {
        return nil
      }
      return (id, frame)
    }
    .min { lhs, rhs in lhs.frame.minY < rhs.frame.minY }
  }
}

private struct ViewportDriftMetrics {
  private static let sampleLimit = 1000

  private var samplesByGeneration: [Int: CGFloat] = [:]
  private(set) var attemptedCount = 0
  private(set) var resolvedCount = 0
  private(set) var unavailableAnchorCount = 0

  var unresolvedCount: Int {
    max(0, attemptedCount - resolvedCount - unavailableAnchorCount)
  }

  var latestDrift: CGFloat? {
    samplesByGeneration.max(by: { $0.key < $1.key })?.value
  }

  var maximumAbsoluteDrift: CGFloat? {
    samplesByGeneration.values.map(abs).max()
  }

  var p95AbsoluteDrift: CGFloat? {
    let sorted = samplesByGeneration.values.map(abs).sorted()
    guard !sorted.isEmpty else { return nil }
    let index = max(0, Int(ceil(Double(sorted.count) * 0.95)) - 1)
    return sorted[index]
  }

  mutating func beginMeasurement(hasAnchor: Bool) {
    attemptedCount += 1
    if !hasAnchor {
      unavailableAnchorCount += 1
    }
  }

  mutating func record(_ sample: ViewportDriftSample) {
    if samplesByGeneration[sample.generation] == nil {
      resolvedCount += 1
    }
    samplesByGeneration[sample.generation] = sample.drift

    if
      samplesByGeneration.count > Self.sampleLimit,
      let oldestGeneration = samplesByGeneration.keys.min() {
      samplesByGeneration.removeValue(forKey: oldestGeneration)
    }
  }
}

private struct ViewportProbeModifier: ViewModifier {
  private static let topTolerance: CGFloat = 1

  let coordinateSpaceName: String
  let probe: ViewportDriftProbe
  @Binding var isFollowingNewest: Bool

  func body(content: Content) -> some View {
    content
      .coordinateSpace(.named(coordinateSpaceName))
      .onGeometryChange(for: CGSize.self) { proxy in
        proxy.size
      } action: { size in
        probe.updateViewportSize(size)
      }
      .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.01) { ids in
        probe.updateVisibleTransactionIDs(ids)
      }
      .onScrollGeometryChange(for: Bool.self) { geometry in
        geometry.contentOffset.y <= geometry.contentInsets.top + Self.topTolerance
      } action: { _, isAtTop in
        isFollowingNewest = isAtTop
      }
  }
}

private struct SpikeRow: View {
  let transaction: HttpTransaction

  var body: some View {
    HStack(spacing: 12) {
      Text(transaction.method)
        .font(.system(.caption, design: .monospaced))
        .frame(width: 56, alignment: .leading)
      Text(transaction.url.path)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
      Text(transaction.host)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(width: 150, alignment: .leading)
      Text(transaction.statusCode.map(String.init) ?? "—")
        .monospacedDigit()
        .frame(width: 44, alignment: .trailing)
      Text("\(transaction.responseSize ?? 0)")
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .frame(width: 72, alignment: .trailing)
    }
    .font(.callout)
    .padding(.horizontal, 14)
    .padding(.vertical, 5)
    .contentShape(Rectangle())
  }
}

private struct FPSMeter: View {
  @State private var lastTick: Date?
  @State private var fps: Double = 0

  var body: some View {
    TimelineView(.animation) { context in
      Text(String(format: "%.0f fps", fps))
        .monospacedDigit()
        .foregroundStyle(fps >= 50 ? .green : fps >= 30 ? .orange : .red)
        .onChange(of: context.date) { _, now in
          if let lastTick {
            let dt = now.timeIntervalSince(lastTick)
            if dt > 0 {
              fps = fps == 0 ? 1 / dt : fps * 0.85 + (1 / dt) * 0.15
            }
          }
          lastTick = now
        }
    }
    .frame(width: 70, alignment: .trailing)
  }
}

private struct MemoryMeter: View {
  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
      Text(String(format: "%.0f MB", Self.footprintMB()))
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
    .frame(width: 84, alignment: .trailing)
  }

  static func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPointer in
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPointer, &count)
      }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
  }
}
#endif
