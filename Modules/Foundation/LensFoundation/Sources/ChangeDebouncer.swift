import Foundation

public final class ChangeDebouncer: Sendable {
  private var tasks: [String: Task<Void, Never>] = [:]

  public init() {
  }

  @MainActor
  public func schedule(key: String, delay: Duration = .milliseconds(500), _ action: @escaping @MainActor () -> Void) {
    tasks[key]?.cancel()
    tasks[key] = Task { @MainActor [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      action()
      self?.tasks.removeValue(forKey: key)
    }
  }

  @MainActor
  public func cancel(key: String) {
    tasks.removeValue(forKey: key)?.cancel()
  }
}
