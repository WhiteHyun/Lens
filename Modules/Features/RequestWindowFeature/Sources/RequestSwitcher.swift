import AppKit
import ComposableArchitecture
import Foundation
import LensFoundation
import Observation

@MainActor
@Observable
final class RequestSwitcher {
  static let patience: Duration = .milliseconds(150)
  static let glance: Duration = .milliseconds(100)

  private(set) var choice: UUID?
  private(set) var isListShown = false

  @ObservationIgnored var recent: () -> (ids: [UUID], inView: UUID?) = { ([], nil) }
  @ObservationIgnored var select: (UUID) -> Void = { _ in }
  @ObservationIgnored var isControlDown = { NSEvent.modifierFlags.contains(.control) }

  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private var pointer: RestingPointer = .init()
  @ObservationIgnored private var waiting: Task<Void, Never>?

  init(clock: any Clock<Duration> = ContinuousClock()) {
    self.clock = clock
  }

  func tabKeyPressed(_ step: Int) -> Bool {
    let (ids, inView) = recent()
    guard ids.count > (inView == nil ? 0 : 1) else {
      cancel()
      return false
    }
    let index = (choice ?? inView).flatMap { ids.firstIndex(of: $0) } ?? (step > 0 ? -1 : 0)
    choose(ids[(index + step + ids.count) % ids.count])
    if waiting == nil {
      wait()
    }
    return true
  }

  func arrowKeyPressed(_ direction: SelectionDirection) {
    guard choice != nil, let next = direction.next(after: choice, in: recent().ids) else { return }
    choose(next)
  }

  func controlReleased() {
    guard let choice else { return }
    go(to: choice)
  }

  func pointerMoved(to location: CGPoint, over id: UUID?) {
    guard isListShown, pointer.move(to: location), let id, id != choice else { return }
    choice = id
  }

  func rowPressed(_ id: UUID) {
    go(to: id)
  }

  func cancel() {
    waiting?.cancel()
    waiting = nil
    if choice != nil {
      choice = nil
      isListShown = false
      pointer = RestingPointer()
    }
  }

  private func go(to id: UUID) {
    cancel()
    select(id)
  }

  private func choose(_ id: UUID) {
    pointer.rest()
    choice = id
  }

  private func wait() {
    waiting = Task {
      try? await clock.sleep(for: Self.patience)
      guard !Task.isCancelled else { return }
      isListShown = isControlDown()
      while isControlDown() {
        try? await clock.sleep(for: Self.glance)
        guard !Task.isCancelled else { return }
      }
      controlReleased()
    }
  }
}

extension RequestWindowFeature.State {
  public func tab(steppedBy step: Int) -> UUID? {
    guard let activeTabID, let index = tabs.index(id: activeTabID) else { return switcherIDs.first }
    guard tabs.count > 1 else { return nil }
    return tabs[(index + step + tabs.count) % tabs.count].id
  }
}
