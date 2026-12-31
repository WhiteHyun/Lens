import Foundation
import ProxyEngine

@MainActor
public final class MCPBreakpointWatchdog {
  public static let agentBreakpointTimeout: TimeInterval = 60

  private let engine: BreakpointEngine
  private let isAgentRule: @MainActor (UUID) -> Bool
  private let activity: MCPActivityLog
  private let timeout: TimeInterval
  private var task: Task<Void, Never>?

  public init(
    engine: BreakpointEngine,
    isAgentRule: @escaping @MainActor (UUID) -> Bool,
    activity: MCPActivityLog,
    timeout: TimeInterval = agentBreakpointTimeout,
  ) {
    self.engine = engine
    self.isAgentRule = isAgentRule
    self.activity = activity
    self.timeout = timeout
  }

  public func start(checkingEvery interval: Duration = .milliseconds(500)) {
    guard task == nil else { return }
    task = Task { [weak self] in
      while !Task.isCancelled {
        guard let self else { return }
        tick(now: .now)
        try? await Task.sleep(for: interval)
      }
    }
  }

  public func stop() {
    task?.cancel()
    task = nil
  }

  @discardableResult
  public func tick(now: Date) -> Int {
    let expired = engine.activeInterceptions.filter {
      isAgentRule($0.matchedRule.id) && now.timeIntervalSince($0.createdAt) >= timeout
    }
    for interception in expired {
      engine.resumeOriginal(interceptionId: interception.id)
      activity.record(
        client: "Lens",
        action: "Forwarded unchanged after \(Int(timeout)) s: \(interception.method) \(interception.url) "
          + "paused by “\(interception.matchedRule.name)”",
      )
    }
    return expired.count
  }
}
