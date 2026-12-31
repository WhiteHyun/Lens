import Foundation
import Testing
@testable import CommandBarFeature

struct CommandMatcherTests {
  private let rules: Command = .init(id: "go.rules", title: "Rules", kind: .navigation, symbol: "list.bullet")
  private let start: Command = .init(id: "proxy.start", title: "Start Proxy", kind: .action, symbol: "play", isSuggested: true)
  private let save: Command = .init(
    id: "capture.save",
    title: "Save Current Capture",
    kind: .action,
    symbol: "square.and.arrow.down",
    shortcut: "⇧⌘S",
    keywords: ["session", "record"],
    isSuggested: true,
  )
  private let sessions: Command = .init(id: "go.sessions", title: "Sessions", kind: .navigation, symbol: "tray")

  private var all: [Command] {
    [rules, start, save, sessions]
  }

  private func titles(_ query: String, recents: [String] = []) -> [String] {
    CommandMatcher.sections(for: query, in: all, recents: recents).flatMap(\.commands).map(\.title)
  }

  @Test
  func `characters must appear in order`() {
    #expect(CommandMatcher.score("scc", in: "Save Current Capture") != nil)
    #expect(CommandMatcher.score("ccs", in: "Save Current Capture") == nil)
  }

  @Test
  func `word starts beat letters inside words`() {
    #expect(titles("sp") == ["Start Proxy", "Save Current Capture"])
    #expect(titles("s").last == "Rules")
  }

  @Test
  func `keywords find a command whose title doesn't`() {
    #expect(titles("record") == ["Save Current Capture"])
  }

  @Test
  func `a word of the title comes before the same word in the keywords`() {
    let record = Command(id: "capture.record", title: "Start Recording…", kind: .action, symbol: "record.circle")
    let sections = CommandMatcher.sections(for: "record", in: all + [record], recents: [])
    #expect(sections.flatMap(\.commands).map(\.title) == ["Start Recording…", "Save Current Capture"])
    #expect(titles("se").first == "Sessions")
  }

  @Test
  func `a suggested command wins a tie`() {
    let commands = [
      Command(id: "collection.new", title: "New Collection", kind: .action, symbol: "folder"),
      Command(id: "request.new", title: "New Request", kind: .action, symbol: "paperplane", isSuggested: true),
      Command(id: "rule.new", title: "New Rule", kind: .action, symbol: "list.bullet"),
    ]
    let sections = CommandMatcher.sections(for: "new", in: commands, recents: [])
    #expect(sections.flatMap(\.commands).map(\.title) == ["New Request", "New Collection", "New Rule"])
  }

  @Test
  func `recent use breaks a close race`() {
    #expect(titles("se").first == "Sessions")
    #expect(titles("se", recents: ["capture.save"]).first == "Save Current Capture")
  }

  @Test
  func `an empty query lists Recent then Suggestions without repeats`() {
    let sections = CommandMatcher.sections(for: "", in: all, recents: ["capture.save", "go.rules"])
    #expect(sections.map(\.title) == ["Recent", "Suggestions"])
    #expect(sections[0].commands.map(\.title) == ["Save Current Capture", "Rules"])
    #expect(sections[1].commands.map(\.title) == ["Start Proxy"])
  }

  @Test
  func `running a command moves it to the front of a short list`() {
    let recents = (1 ... 8).map { "c\($0)" }
    #expect(CommandMatcher.recording("c5", in: recents).prefix(2) == ["c5", "c1"])
    #expect(CommandMatcher.recording("new", in: recents).count == 8)
    #expect(CommandMatcher.recording("new", in: recents).last == "c7")
  }
}
