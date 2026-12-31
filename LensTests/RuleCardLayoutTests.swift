import AppKit
import Observation
import RulesFeature
import SwiftUI
import XCTest
@testable import Lens

final class RuleCardLayoutTests: XCTestCase {
  @MainActor
  func testExpansionAnimatesCardHeightAndMovesTheFollowingCard() throws {
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      throw XCTSkip("Animated geometry is disabled by the system Reduce Motion preference.")
    }
    let fixture = Fixture(width: 720)
    defer { fixture.window.orderOut(nil) }
    let collapsed = try fixture.sample()
    fixture.model.expanded = true
    let expansion = try fixture.samples(for: 0.5)
    let expanded = try XCTUnwrap(expansion.last)

    XCTAssertGreaterThan(expanded.first.height, collapsed.first.height + 100)
    XCTAssertTrue(expansion.contains {
      $0.first.height > collapsed.first.height + 2 && $0.first.height < expanded.first.height - 2
        && $0.second.minY > collapsed.second.minY + 2 && $0.second.minY < expanded.second.minY - 2
    }, "The card must visibly grow while the following card moves, rather than jumping to the final layout: \(expansion)")
    for sample in [collapsed] + expansion {
      XCTAssertEqual(sample.first.minX, sample.second.minX, accuracy: 1)
      XCTAssertEqual(sample.first.width, sample.second.width, accuracy: 1)
      XCTAssertEqual(sample.second.minY - sample.first.maxY, 12, accuracy: 1)
    }
    XCTAssertEqual(expanded.first.height, 272, accuracy: 1)

    fixture.model.expanded = false
    let contraction = try fixture.samples(for: 0.5)
    XCTAssertTrue(contraction.contains {
      $0.first.height > collapsed.first.height + 2 && $0.first.height < expanded.first.height - 2
    }, "Closing must also animate the card height.")
    XCTAssertEqual(try XCTUnwrap(contraction.last).first.height, collapsed.first.height, accuracy: 1)
  }

  @MainActor
  func testCompactCardsRemainAlignedAfterExpansion() throws {
    let fixture = Fixture(width: 440)
    defer { fixture.window.orderOut(nil) }
    let collapsed = try fixture.sample()
    fixture.model.expanded = true
    let samples = try fixture.samples(for: 0.5)
    let expanded = try XCTUnwrap(samples.last)
    XCTAssertGreaterThan(expanded.first.height, collapsed.first.height + 100)
    XCTAssertEqual(expanded.first.minX, 24, accuracy: 1)
    XCTAssertEqual(expanded.first.width, 392, accuracy: 1)
    XCTAssertEqual(expanded.first.minX, expanded.second.minX, accuracy: 1)
    XCTAssertEqual(expanded.first.width, expanded.second.width, accuracy: 1)
    XCTAssertEqual(expanded.second.minY - expanded.first.maxY, 12, accuracy: 1)
  }

  @MainActor
  private final class Fixture {
    let model: Model = .init()
    let hostingView: NSHostingView<Content>
    let window: NSWindow

    init(width: CGFloat) {
      hostingView = NSHostingView(rootView: Content(model: model))
      let rect = NSRect(x: 0, y: 0, width: width, height: 600)
      hostingView.frame = rect
      window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
      window.contentView = hostingView
      window.makeKeyAndOrderFront(nil)
      hostingView.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    func sample() throws -> Sample {
      let first = try XCTUnwrap(model.probes[0])
      let second = try XCTUnwrap(model.probes[1])
      return Sample(
        first: first.convert(first.bounds, to: hostingView),
        second: second.convert(second.bounds, to: hostingView),
      )
    }

    func samples(for duration: TimeInterval) throws -> [Sample] {
      let deadline = Date().addingTimeInterval(duration)
      var result = [Sample]()
      while Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(1 / 120))
        try result.append(sample())
      }
      return result
    }
  }

  private struct Sample: CustomStringConvertible {
    let first: CGRect
    let second: CGRect
    var description: String {
      "height=\(first.height), nextY=\(second.minY)"
    }
  }

  @MainActor
  @Observable
  final class Model {
    var expanded = false
    @ObservationIgnored var probes: [Int: NSView] = [:]
  }

  private struct Content: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: Model

    var body: some View {
      ScrollView {
        VStack(spacing: 12) {
          RuleCard(isExpanded: model.expanded) {
            if model.expanded {
              Text("Expanded rule form").frame(height: 240)
            } else {
              Text("Rule summary").frame(height: 24)
            }
          }
          .background(Probe(model: model, index: 0))
          RuleCard(isExpanded: false) {
            Text("Following rule").frame(height: 24)
          }
          .background(Probe(model: model, index: 1))
        }
        .padding(24)
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: model.expanded)
      }
    }
  }

  private struct Probe: NSViewRepresentable {
    let model: Model
    let index: Int

    func makeNSView(context _: Context) -> NSView {
      let view = NSView()
      model.probes[index] = view
      return view
    }

    func updateNSView(_: NSView, context _: Context) {
    }
  }
}
