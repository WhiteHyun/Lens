import Foundation
import Testing
@testable import ProxyEngine

@MainActor
struct RuleDeviceTargetsTests {
  private static let pro: TrafficClientID = .simulator("0E7A36D4")
  private static let duo: TrafficClientID = .simulator("52982D06")
  private static let url = "https://api.example.com/v1/home"

  private func mock(_ name: String, matchLimit: Int? = nil) -> MapLocalRule {
    MapLocalRule(
      name: name,
      matchPattern: "*/v1/home",
      responseSource: .inlineBody,
      responseBody: name,
      matchLimit: matchLimit,
    )
  }

  @Test
  func `a rule with no choice applies to everyone, and one with no device to nobody`() {
    let everyone = UUID()
    let nobody = UUID()
    let targets = RuleDeviceTargets([nobody: []])
    for sender in [Self.pro, .thisMac, .device("192.0.2.12"), .lens, .unknown] {
      #expect(targets.applies(everyone, to: sender))
      #expect(!targets.applies(nobody, to: sender))
    }
  }

  @Test
  func `the same request gets each simulator's own response`() {
    let engine = MapLocalEngine()
    let forPro = mock("500 for Pro")
    let forDuo = mock("401 for Duo")
    let forAll = mock("200 for the rest")
    engine.rules = [forPro, forDuo, forAll]
    engine.deviceTargets = RuleDeviceTargets([forPro.id: [Self.pro], forDuo.id: [Self.duo]])

    func answer(to sender: TrafficClientID) -> String? {
      engine.matchingRule(fullURL: Self.url, method: "GET", sentBy: sender)?.name
    }
    #expect(answer(to: Self.pro) == "500 for Pro")
    #expect(answer(to: Self.duo) == "401 for Duo")
    #expect(answer(to: .device("192.0.2.12")) == "200 for the rest")
    #expect(answer(to: .thisMac) == "200 for the rest")
    #expect(answer(to: .unknown) == "200 for the rest")
  }

  @Test
  func `another device's request uses up nothing of a match limit`() {
    let engine = MapLocalEngine()
    let once = mock("Once", matchLimit: 1)
    engine.rules = [once]
    engine.deviceTargets = RuleDeviceTargets([once.id: [Self.pro]])

    #expect(engine.claimMatchingRule(fullURL: Self.url, method: "GET", sentBy: Self.duo) == nil)
    #expect(engine.matchesLeft(for: once) == 1)
    #expect(engine.claimMatchingRule(fullURL: Self.url, method: "GET", sentBy: Self.pro)?.id == once.id)
    #expect(engine.claimMatchingRule(fullURL: Self.url, method: "GET", sentBy: Self.pro) == nil)
  }

  @Test
  func `rewrites and breakpoints ask for the sender too`() {
    let rewrite = RewriteEngine()
    let header = RewriteRule(name: "Header", matchPattern: "*/v1/home", actions: [])
    let everyone = RewriteRule(name: "Everyone", matchPattern: "*/v1/home", actions: [])
    rewrite.rules = [header, everyone]
    rewrite.deviceTargets = RuleDeviceTargets([header.id: [Self.pro]])
    #expect(rewrite.matchingRules(fullURL: Self.url, method: "GET", sentBy: Self.pro).map(\.name) == ["Header", "Everyone"])
    #expect(rewrite.matchingRules(fullURL: Self.url, method: "GET", sentBy: Self.duo).map(\.name) == ["Everyone"])

    let breakpoint = BreakpointEngine()
    let pause = BreakpointRule(name: "Pause", matchPattern: "*/v1/home", interceptRequest: true, interceptResponse: true)
    breakpoint.isArmed = true
    breakpoint.rules = [pause]
    breakpoint.deviceTargets = RuleDeviceTargets([pause.id: [Self.pro]])
    for phase in [BreakpointPhase.request, .response] {
      #expect(breakpoint.matchingRule(fullURL: Self.url, method: "GET", phase: phase, sentBy: Self.pro) != nil)
      #expect(breakpoint.matchingRule(fullURL: Self.url, method: "GET", phase: phase, sentBy: Self.duo) == nil)
    }
  }
}
