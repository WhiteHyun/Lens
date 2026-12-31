import AppKit
import CustomDump
import SwiftUI
import Synchronization
import TabStripUI
import Testing
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct DetailNumbersTests {
  @Test
  func `a finished request has its duration, its size and what else was measured`() throws {
    let request = request()
    let numbers = try #require(DetailNumbers(request))
    let size = ByteCountFormatter.string(fromByteCount: 12400, countStyle: .file)
    expectNoDifference(numbers.duration, "200 ms")
    expectNoDifference(numbers.size, size)
    expectNoDifference(numbers.details, [
      "TTFB 180 ms",
      "Started \(TrafficTransactionRow.preciseTimeLabel(request))",
      "Body + headers \(size)",
    ])
    expectNoDifference(numbers.text(in: .infinity), "200 ms · \(size)")
  }

  @Test(arguments: [ConnectionState.connecting, .requestSent, .responseHeaderReceived, .breakpointed])
  func `a request that isn't finished has none`(state: ConnectionState) {
    let request = request(state)
    request.completionTime = nil
    #expect(DetailNumbers(request) == nil)
  }

  @Test
  func `a request that nothing came back for has its duration alone`() throws {
    let request = request(.failed)
    request.firstByteTime = nil
    request.responseSize = nil
    let numbers = try #require(DetailNumbers(request))
    expectNoDifference(numbers.size, nil)
    expectNoDifference(numbers.details, ["Started \(TrafficTransactionRow.preciseTimeLabel(request))"])
    expectNoDifference(numbers.text(in: .infinity), "200 ms")
  }

  @Test
  func `the parts of a response that is still arriving don't have the strip drawn again`() {
    let request = request(.responseHeaderReceived)
    request.completionTime = nil
    let isDrawnAgain = Mutex(false)
    withObservationTracking {
      _ = DetailNumbers(request)
    } onChange: {
      isDrawnAgain.withLock { $0 = true }
    }

    request.responseSize = 24800
    let afterPart = isDrawnAgain.withLock { $0 }
    #expect(!afterPart)

    request.completionTime = request.startTime.addingTimeInterval(0.2)
    let afterEnd = isDrawnAgain.withLock { $0 }
    #expect(afterEnd)
  }

  @Test
  func `with less and less room the size goes first, then the duration, and neither comes back`() throws {
    let numbers = try #require(DetailNumbers(request()))
    let size = try #require(numbers.size)
    var shown = [String?]()
    for room in stride(from: CGFloat(300), through: -300, by: -1) {
      let text = numbers.text(in: room)
      if shown.last != .some(text) {
        shown.append(text)
      }
    }
    expectNoDifference(shown, ["200 ms · \(size)", "200 ms", nil])
  }

  @Test(arguments: [
    ["요청", "응답", "메시지(12345)", "타임라인"],
    ["Request", "Response", "Messages (12345)", "Timeline"],
  ])
  func `both numbers are there beside a WebSocket's tabs in the narrowest dock`(titles: [String]) throws {
    let numbers = try #require(DetailNumbers(request()))
    let room = DetailNumbers.room(in: 584, besideTabs: titles, buttons: 120)
    expectNoDifference(numbers.text(in: room), numbers.text(in: .infinity))
  }

  private func request(_ state: ConnectionState = .completed) -> HttpTransaction {
    let start = Date(timeIntervalSinceReferenceDate: 1000)
    let request = HttpTransaction(
      sequenceNumber: 1,
      startTime: start,
      method: "GET",
      url: URL(string: "https://api.example.test/users")!,
      host: "api.example.test",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: state,
    )
    request.requestSentTime = start
    request.firstByteTime = start.addingTimeInterval(0.18)
    request.completionTime = start.addingTimeInterval(0.2)
    request.responseSize = 12400
    return request
  }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DetailTabRowTests {
  @Test
  func `every tab is whole in the narrowest dock, with the numbers and the buttons after them`() async throws {
    let line = try await Line(titles: ["요청", "응답", "메시지(1234)", "타임라인"])
    try await line.resize(to: 584)
    let tabs = try line.titles.map { try #require(line.frame(label: $0)) }
    let numbers = try #require(line.numbers)
    let buttons = try #require(line.buttons)
    let first = try #require(tabs.first)
    let last = try #require(tabs.last)
    #expect(abs(first.minX - DetailNumbers.margin) < 1)
    #expect(last.maxX + DetailNumbers.gap <= numbers.minX + 1)
    #expect(abs(numbers.maxX + DetailNumbers.gap - buttons.minX) < 1)
    #expect(abs(buttons.maxX - (584 - DetailNumbers.margin)) < 1)
  }

  @Test
  func `the numbers never take a tab's place`() async throws {
    let line = try await Line(titles: ["Request and Response", "Messages (1234)", "Timeline"])
    var widths = [CGFloat]()
    for width in stride(from: CGFloat(584), through: 344, by: -20) {
      try await line.resize(to: width)
      let buttons = try #require(line.buttons)
      #expect(abs(buttons.maxX - (width - DetailNumbers.margin)) < 1, "at \(width)")
      guard let numbers = line.numbers else {
        widths.append(0)
        continue
      }
      widths.append(numbers.width)
      let last = try #require(line.frame(label: "Timeline"))
      #expect(last.maxX + DetailNumbers.gap <= numbers.minX + 1, "at \(width)")
    }
    #expect(widths == widths.sorted(by: >), "\(widths)")
    #expect(Set(widths.map { $0.rounded() }).count == 3, "\(widths)")
    #expect(widths.last == 0)
  }
}

@MainActor
private final class Line {
  @MainActor
  @Observable
  final class Model {
    var width: CGFloat = 584
    var tab: String

    init(tab: String) {
      self.tab = tab
    }
  }

  private struct Page: View {
    @Bindable var model: Model
    let titles: [String]
    let numbers: DetailNumbers?

    var body: some View {
      DetailTabRow(numbers: numbers, titles: titles) {
        LensTabStrip(items: titles, selection: $model.tab, title: \.self)
      } buttons: {
        Button {
        } label: {
          Color.clear.frame(width: 80, height: 22)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Buttons")
      }
      .frame(width: model.width)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  let titles: [String]
  private let model: Model
  private let window: NSWindow
  private let host: NSView

  init(titles: [String]) async throws {
    _ = NSApplication.shared
    self.titles = titles
    model = Model(tab: titles[0])
    let start = Date(timeIntervalSinceReferenceDate: 1000)
    let request = HttpTransaction(
      sequenceNumber: 1,
      startTime: start,
      method: "GET",
      url: URL(string: "https://api.example.test/users")!,
      host: "api.example.test",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    )
    request.completionTime = start.addingTimeInterval(0.2)
    request.responseSize = 12400
    host = NSHostingView(rootView: Page(model: model, titles: titles, numbers: DetailNumbers(request)))
    window = NSWindow(
      contentRect: CGRect(x: -20000, y: -28000, width: 700, height: 80),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    for _ in 0 ..< 150 where numbers == nil || buttons == nil {
      try await settle()
    }
  }

  isolated deinit {
    window.close()
  }

  var numbers: CGRect? {
    frame { $0.accessibilityIdentifier?() == "transactionNumbers" }
  }

  var buttons: CGRect? {
    frame(label: "Buttons")
  }

  func frame(label: String) -> CGRect? {
    frame { ($0.accessibilityLabel?() ?? nil) == label }
  }

  func resize(to width: CGFloat) async throws {
    model.width = width
    try await settle()
    try await settle()
  }

  private func settle() async throws {
    try await Task.sleep(for: .milliseconds(40))
    host.layoutSubtreeIfNeeded()
  }

  private func frame(where isWanted: (AnyObject) -> Bool) -> CGRect? {
    func find(in element: AnyObject) -> AnyObject? {
      if isWanted(element) {
        return element
      }
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        if let found = find(in: child as AnyObject) {
          return found
        }
      }
      return nil
    }
    return find(in: host)?.accessibilityFrame?().offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
  }
}
