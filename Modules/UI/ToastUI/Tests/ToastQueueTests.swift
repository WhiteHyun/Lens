import SwiftUI
import Testing
@testable import ToastUI

struct ToastQueueTests {
  @Test
  func `a toast leaves after five seconds`() {
    var queue = ToastQueue()
    queue.show(Toast("Copied URL"))
    queue.tick(4.9)
    #expect(queue.toasts.map(\.message) == ["Copied URL"])
    queue.tick(0.2)
    #expect(queue.toasts.isEmpty)
  }

  @Test
  func `hovering the stack keeps toasts on screen`() {
    var queue = ToastQueue()
    queue.show(Toast("Copied URL"))
    queue.setPaused(true)
    queue.tick(10)
    #expect(queue.toasts.count == 1)
    queue.setPaused(false)
    queue.tick(5)
    #expect(queue.toasts.isEmpty)
  }

  @Test
  func `the same message again restarts instead of stacking`() {
    var queue = ToastQueue()
    queue.show(Toast("Copied URL"))
    queue.tick(4)
    queue.show(Toast("Copied URL"))
    queue.tick(4)
    #expect(queue.toasts.map(\.message) == ["Copied URL"])
  }

  @Test
  func `a notice about the same thing changes the one in front in place`() throws {
    var queue = ToastQueue()
    let first = queue.show(Toast("Copied URL", topic: .copied))
    queue.tick(4)
    let second = queue.show(Toast("Copied cURL command", topic: .copied))

    #expect(second == first)
    let entry = try #require(queue.entries.first)
    #expect(queue.entries.count == 1)
    #expect(entry.toast.message == "Copied cURL command")
    #expect(entry.remaining == ToastQueue.lifetime)
    #expect(entry.repeats == 1)

    queue.show(Toast("Copied cURL command", topic: .copied))
    #expect(queue.entries.map(\.repeats) == [2])
  }

  @Test
  func `one that stands behind comes to the front with the newer words`() {
    var queue = ToastQueue()
    queue.show(Toast("Copied URL", topic: .copied))
    queue.show(Toast("Saved to “API”", topic: .savedToCollection))
    queue.show(Toast("Copied cURL command", topic: .copied))

    #expect(queue.toasts.map(\.message) == ["Saved to “API”", "Copied cURL command"])
    #expect(queue.entries.map(\.repeats) == [0, 0])
  }

  @Test
  func `a failure and a success about the same thing are two notices`() {
    var queue = ToastQueue()
    queue.show(Toast("Copied request body", topic: .copied))
    queue.show(Toast("The request body isn't text, so nothing was copied", kind: .failure, topic: .copied))
    #expect(queue.toasts.count == 2)
  }

  @Test
  func `different words with nothing said to be shared stack`() {
    var queue = ToastQueue()
    queue.show(Toast("Added Breakpoint", actionTitle: "Show"))
    queue.show(Toast("Added Map Local", actionTitle: "Show"))
    #expect(queue.toasts.map(\.message) == ["Added Breakpoint", "Added Map Local"])
    #expect(queue.entries.map(\.repeats) == [0, 0])
  }

  @Test
  func `the button of a repeated notice is the newest one's, or none`() {
    var queue = ToastQueue()
    queue.show(Toast("Saved to “API”", topic: .savedToCollection, actionTitle: "Change"))
    queue.show(Toast("Saved to “Web”", topic: .savedToCollection, actionTitle: "Undo"))
    #expect(queue.toasts.map(\.actionTitle) == ["Undo"])
    queue.show(Toast("Saved to “Web”", topic: .savedToCollection))
    #expect(queue.toasts.map(\.actionTitle) == [nil])
  }

  @Test
  func `only the newest three stay`() {
    var queue = ToastQueue()
    for message in ["a", "b", "c", "d"] {
      queue.show(Toast(message))
    }
    #expect(queue.toasts.map(\.message) == ["b", "c", "d"])
  }

  @Test
  func `dismissing removes just that toast`() {
    var queue = ToastQueue()
    let first = Toast("a")
    queue.show(first)
    queue.show(Toast("b"))
    queue.dismiss(first.id)
    #expect(queue.toasts.map(\.message) == ["b"])
  }
}

@MainActor
struct ToastCenterTests {
  @Test
  func `a toast's action runs once and closes the toast`() throws {
    let center = ToastCenter()
    var runs = 0
    center.show("Saved to “API”", action: "Change") { runs += 1 }
    let toast = try #require(center.queue.toasts.first)
    #expect(toast.actionTitle == "Change")

    center.performAction(of: toast.id)
    center.performAction(of: toast.id)
    #expect(runs == 1)
    #expect(center.queue.toasts.isEmpty)
  }

  @Test
  func `a repeated message keeps its toast and does the newest action`() throws {
    let center = ToastCenter()
    var opened = [Int]()
    center.show("Saved to “API”", action: "Change") { opened.append(1) }
    center.show("Saved to “API”", action: "Change") { opened.append(2) }
    #expect(center.queue.toasts.count == 1)
    let toast = try #require(center.queue.toasts.first)

    center.performAction(of: toast.id)
    #expect(opened == [2])
  }

  @Test
  func `a repeated notice without a button drops what the earlier one's did`() throws {
    let center = ToastCenter()
    var runs = 0
    center.show("Saved to “API”", topic: .savedToCollection, action: "Change") { runs += 1 }
    center.show("Saved to “Web”", topic: .savedToCollection)
    let toast = try #require(center.queue.toasts.first)
    #expect(center.queue.toasts.count == 1)
    #expect(toast.actionTitle == nil)

    center.performAction(of: toast.id)
    #expect(runs == 0)
  }
}

struct ToastBumpTests {
  @Test
  func `a toast shown again grows by 2 percent and is back within 0,2 seconds`() {
    let timeline = KeyframeTimeline<CGFloat>(initialValue: 1) { ToastBump.keyframes() }
    #expect(abs(timeline.duration - 0.2) < 0.0001)
    #expect(abs(timeline.value(time: 0.1) - 1.02) < 0.0001)
    #expect(abs(timeline.value(time: timeline.duration) - 1) < 0.0001)
  }
}
