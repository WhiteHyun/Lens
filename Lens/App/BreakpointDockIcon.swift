import AppKit
import Observation
import ProxyEngine

struct BreakpointDockNotice: Equatable {
  var waiting = 0
  var waitsForPerson = false
  var isLensInFront = true

  var badge: String? {
    isLensInFront || waiting == 0 ? nil : waiting.formatted()
  }

  func bounces(after previous: Self) -> Bool {
    !isLensInFront && waitsForPerson && !previous.waitsForPerson
  }
}

@MainActor
final class BreakpointDockIcon: NSObject {
  static let shared: BreakpointDockIcon = .init(
    showBadge: { NSApp.dockTile.badgeLabel = $0 },
    bounce: { NSApp.requestUserAttention(.informationalRequest) },
  )

  private(set) var notice: BreakpointDockNotice = .init()

  private let showBadge: (String?) -> Void
  private let bounce: () -> Void
  private var isHeldByAgent: [UUID: Bool] = [:]

  init(showBadge: @escaping (String?) -> Void, bounce: @escaping () -> Void) {
    self.showBadge = showBadge
    self.bounce = bounce
  }

  func start(_ appState: AppState) {
    let center = NotificationCenter.default
    center.addObserver(
      self,
      selector: #selector(lensCameToFront),
      name: NSApplication.didBecomeActiveNotification,
      object: nil,
    )
    center.addObserver(
      self,
      selector: #selector(lensLeftFront),
      name: NSApplication.didResignActiveNotification,
      object: nil,
    )
    Task {
      frontChanged(isLensInFront: NSApp.isActive)
      await follow(appState)
    }
  }

  func follow(_ appState: AppState) async {
    let queue = appState.breakpointMirror
    for await waiting in Observations({ queue.activeInterceptions }) {
      queueChanged(waiting, isAgentRule: appState.isAgentRule)
    }
  }

  func frontChanged(isLensInFront: Bool) {
    update { $0.isLensInFront = isLensInFront }
  }

  func queueChanged(_ waiting: [BreakpointInterception], isAgentRule: (UUID) -> Bool) {
    var heldByAgent = [UUID: Bool]()
    for interception in waiting {
      heldByAgent[interception.id] = isHeldByAgent[interception.id] ?? isAgentRule(interception.matchedRule.id)
    }
    isHeldByAgent = heldByAgent
    update {
      $0.waiting = waiting.count
      $0.waitsForPerson = heldByAgent.values.contains(false)
    }
  }

  private func update(_ change: (inout BreakpointDockNotice) -> Void) {
    let previous = notice
    change(&notice)
    if notice.badge != previous.badge {
      showBadge(notice.badge)
    }
    if notice.bounces(after: previous) {
      bounce()
    }
  }

  @objc
  private func lensCameToFront() {
    frontChanged(isLensInFront: true)
  }

  @objc
  private func lensLeftFront() {
    frontChanged(isLensInFront: false)
  }
}
