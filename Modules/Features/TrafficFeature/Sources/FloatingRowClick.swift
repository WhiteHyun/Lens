import AppKit
import Observation
import ProxyEngine

@MainActor
@Observable
final class FloatingRowClick {
  private enum Answer { case preview, open }

  private(set) var row: UUID?
  private(set) var rows: [HttpTransaction]?

  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private let interval: Duration
  @ObservationIgnored private var answer: Answer?
  @ObservationIgnored private var pressedRow: UUID?
  @ObservationIgnored private var clickedRow: UUID?
  @ObservationIgnored private var wait: Task<Void, Never>?

  init(clock: any Clock<Duration> = ContinuousClock(), interval: Duration = .seconds(NSEvent.doubleClickInterval)) {
    self.clock = clock
    self.interval = interval
  }

  func pressed(_ row: HttpTransaction, among rows: [HttpTransaction], clickCount: Int) {
    if clickCount == 1 {
      answer = .preview
    } else if let clickedRow {
      answer = clickedRow == row.id ? .open : .preview
    } else {
      answer = nil
    }
    cancel()
    pressedRow = row.id
    self.row = answer == nil ? nil : row.id
    self.rows = rows
  }

  func clicked(preview: @escaping () -> Void, open: () -> Void) {
    switch answer {
    case .preview:
      clickedRow = row
      wait = Task { [clock, interval] in
        try? await clock.sleep(for: interval)
        guard !Task.isCancelled else { return }
        cancel()
        preview()
      }

    case .open:
      open()

    case nil:
      break
    }
  }

  func ended() {
    if wait == nil {
      cancel()
    }
  }

  func disappeared(_ row: HttpTransaction) {
    if pressedRow == row.id {
      ended()
    }
  }

  func cancel() {
    wait?.cancel()
    wait = nil
    pressedRow = nil
    clickedRow = nil
    row = nil
    rows = nil
  }
}
