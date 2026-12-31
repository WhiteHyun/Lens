import Foundation

@MainActor
final class TrafficListUpdateCoalescer {
  private var pendingTask: Task<Void, Never>?

  func schedule(
    delay: Duration,
    _ action: @escaping @MainActor () -> Void,
  ) {
    guard pendingTask == nil else { return }
    pendingTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      self?.pendingTask = nil
      action()
    }
  }

  func cancel() {
    let task = pendingTask
    pendingTask = nil
    task?.cancel()
  }
}
