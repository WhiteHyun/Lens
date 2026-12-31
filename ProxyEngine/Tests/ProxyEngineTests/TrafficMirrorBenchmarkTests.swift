import Foundation
import Testing
@testable import ProxyEngine

@MainActor
struct TrafficMirrorBenchmarkTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_LIST_BENCHMARK"] == "1"))
  func `benchmark mirror batches across capture sizes`() {
    Self.run(rowCount: 50, iterations: 100, appendRequest: false)
    Self.run(rowCount: 100, iterations: 100, appendRequest: false)
    Self.run(rowCount: 1000, iterations: 30)
    Self.run(rowCount: 10000, iterations: 15)
  }

  private static func row(_ index: Int, status: Int?) -> TrafficRow {
    let transaction = HttpTransaction(
      sequenceNumber: index + 1,
      method: "GET",
      url: URL(string: "https://api.example.com/resource/\(index)")!,
      host: "host\(index % 40).example.com",
      requestHeaders: [("Accept", "application/json"), ("User-Agent", "Benchmark")],
      requestBody: nil,
      requestSize: 120,
      isHTTPS: true,
    )
    transaction.statusCode = status
    transaction.responseHeaders = [("Content-Type", "application/json")]
    transaction.responseSize = 512
    return TrafficRow(transaction)
  }

  private static func run(rowCount: Int, iterations: Int, appendRequest: Bool = true) {
    let core = TrafficStore()
    let mirror = TrafficStore()
    let initial = (0 ..< rowCount).map { row($0, status: appendRequest ? 200 : nil) }
    core.apply(TrafficMirrorBatch(
      version: 0,
      isFullSnapshot: true,
      rows: initial,
      removedIDs: [],
      isPaused: false,
    ))
    var version = core.updateVersion
    mirror.apply(core.mirrorChanges(since: -1))

    let changedCount = max(1, rowCount / 100)
    var buildTimes = [Double]()
    var applyTimes = [Double]()
    var nextIndex = rowCount
    for iteration in 0 ..< iterations {
      let changed = (0 ..< changedCount).map { offset in
        let transaction = core.transactions[(iteration * changedCount + offset) % core.transactions.count]
        let updated = TrafficRow(transaction)
        return (updated, 200 + (iteration % 3))
      }
      var rows = changed.map { row, status in
        let transaction = HttpTransaction(mirroring: row)
        transaction.statusCode = status
        return TrafficRow(transaction)
      }
      if appendRequest {
        rows.append(row(nextIndex, status: nil))
        nextIndex += 1
      }
      core.apply(TrafficMirrorBatch(
        version: 0,
        isFullSnapshot: false,
        rows: rows,
        removedIDs: [],
        isPaused: false,
      ))

      let buildStart = ContinuousClock.now
      let batch = core.mirrorChanges(since: version)
      buildTimes.append(milliseconds(ContinuousClock.now - buildStart))

      let applyStart = ContinuousClock.now
      mirror.apply(batch)
      applyTimes.append(milliseconds(ContinuousClock.now - applyStart))
      version = batch.version
      #expect(!batch.isFullSnapshot)
      #expect(batch.rows.count == rows.count)
    }
    #expect(mirror.transactions.count == core.transactions.count)

    let build = metrics(buildTimes)
    let apply = metrics(applyTimes)
    // swiftlint:disable:next no_direct_standard_out_logs
    print(
      String(
        format: """
          TRAFFIC_LIST_BENCHMARK mirror rows=%d changed=%d iterations=%d \
          batch_p50_ms=%.3f batch_p95_ms=%.3f batch_max_ms=%.3f \
          apply_p50_ms=%.3f apply_p95_ms=%.3f apply_max_ms=%.3f
          """,
        rowCount,
        changedCount + (appendRequest ? 1 : 0),
        iterations,
        build.p50,
        build.p95,
        build.max,
        apply.p50,
        apply.p95,
        apply.max,
      )
    )
  }

  private static func milliseconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
  }

  private static func metrics(_ values: [Double]) -> (p50: Double, p95: Double, max: Double) {
    let sorted = values.sorted()
    func percentile(_ fraction: Double) -> Double {
      sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * fraction).rounded()))]
    }
    return (percentile(0.5), percentile(0.95), sorted.last ?? 0)
  }
}
