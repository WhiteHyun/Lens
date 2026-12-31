import AppKit
import MotionUI
import SwiftUI

public struct WorkButton: View {
  private let title: LocalizedStringResource
  private let role: ButtonRole?
  private let isEnabled: Bool
  private let work: @MainActor () async -> Bool
  @State private var feedback: WorkFeedback = .init()

  public init(
    _ title: LocalizedStringResource,
    role: ButtonRole? = nil,
    isEnabled: Bool = true,
    work: @escaping @MainActor () async -> Bool,
  ) {
    self.title = title
    self.role = role
    self.isEnabled = isEnabled
    self.work = work
  }

  public var body: some View {
    Button(role: role) { pressed() } label: {
      WorkLabel(title, phase: feedback.phase)
    }
    .disabled(!isEnabled && !feedback.isRunning)
  }

  private func pressed() {
    Task { await feedback.run(work) }
  }
}

public struct WorkLabel: View {
  private let title: LocalizedStringResource
  private let workingTitle: LocalizedStringResource?
  private let phase: WorkFeedback.Phase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(
    _ title: LocalizedStringResource,
    working workingTitle: LocalizedStringResource? = nil,
    phase: WorkFeedback.Phase,
  ) {
    self.title = title
    self.workingTitle = workingTitle
    self.phase = phase
  }

  private var name: LocalizedStringResource {
    phase == .working ? workingTitle ?? title : title
  }

  public var body: some View {
    Text(title)
      .opacity(phase == .idle ? 1 : 0)
      .overlay { sign }
      .animation(.lensHover.unlessReduced(reduceMotion), value: phase)
      .accessibilityRepresentation { Text(name) }
  }

  @ViewBuilder
  private var sign: some View {
    switch phase {
    case .idle:
      EmptyView()

    case .working:
      if let workingTitle {
        Text(workingTitle).fixedSize()
      } else {
        ProgressView().controlSize(.small)
      }

    case .done:
      Image(systemName: "checkmark")
    }
  }
}

@MainActor
@Observable
public final class WorkFeedback {
  public enum Phase: Equatable, Sendable {
    case idle
    case working
    case done
  }

  public nonisolated static let patience: Duration = .milliseconds(150)

  public private(set) var phase: Phase = .idle
  public private(set) var isRunning = false
  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private var next: Task<Void, Never>?

  public init(clock: any Clock<Duration> = ContinuousClock()) {
    self.clock = clock
  }

  public func run(_ work: @MainActor () async -> Bool) async {
    guard !isRunning else { return }
    isRunning = true
    show(.idle, then: .working, after: Self.patience)
    let wentThrough = await work()
    isRunning = false
    if wentThrough {
      finished()
    } else {
      show(.idle)
    }
  }

  public func finished() {
    show(.done, then: .idle, after: CopyFeedback.duration)
    AccessibilityNotification.Announcement(String(localized: "Done")).post()
  }

  private func show(_ phase: Phase) {
    next?.cancel()
    next = nil
    if self.phase != phase {
      self.phase = phase
    }
  }

  private func show(_ phase: Phase, then following: Phase, after wait: Duration) {
    show(phase)
    next = Task { [weak self, clock] in
      try? await clock.sleep(for: wait)
      guard !Task.isCancelled else { return }
      self?.phase = following
    }
  }
}
