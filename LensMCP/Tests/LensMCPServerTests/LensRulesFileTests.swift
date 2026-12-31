import Foundation
import LensMCPServer
import ProxyEngine
import Testing

struct LensRulesFileTests {
  private let mock: MapLocalRule = .init(
    name: "Mock orders",
    matchPattern: "*/orders",
    matchMethod: "POST",
    responseSource: .inlineBody,
    responseBody: #"{"error":"boom"}"#,
    responseContentType: "application/json",
    statusCode: 500,
    responseHeaders: [("X-Mock", "1")],
  )
  private let pause: BreakpointRule = .init(isEnabled: false, name: "Pause login", matchPattern: "*/login")
  private let rewrite: RewriteRule = .init(
    name: "Add header",
    matchPattern: "*",
    actions: [RewriteAction(type: .addHeader, phase: .request, headerName: "X-Debug", headerValue: "1")],
  )

  private var file: LensRulesFile {
    LensRulesFile(items: [
      .folder(.init(name: "Checkout", isEnabled: false, items: [.rule(.mapLocal(mock)), .rule(.rewrite(rewrite))])),
      .rule(.breakpoint(pause)),
    ])
  }

  @Test
  func `a file reads back as the same tree of rules and folders`() throws {
    let decoded = try LensRulesFile.decode(file.encoded())

    #expect(decoded == file)
    #expect(decoded.ruleCount == 3)
    #expect(decoded.folderCount == 1)
  }

  @Test
  func `the JSON names its format version and each item's type`() throws {
    let json = try #require(JSONSerialization.jsonObject(with: file.encoded()) as? [String: Any])
    let items = try #require(json["items"] as? [[String: Any]])

    #expect(json["formatVersion"] as? Int == 1)
    #expect(items.map { $0["type"] as? String } == ["folder", "breakpoint"])
    #expect((items[0]["items"] as? [[String: Any]])?.map { $0["type"] as? String } == ["map_local", "rewrite"])
  }

  @Test
  func `a newer format version is refused with a reason`() throws {
    let data = Data(#"{"formatVersion": 2, "items": []}"#.utf8)

    #expect(throws: LensRulesFile.ReadError.newerVersion(2)) { try LensRulesFile.decode(data) }
  }

  @Test
  func `something that isn't a rules file is refused`() throws {
    #expect(throws: LensRulesFile.ReadError.notARulesFile) { try LensRulesFile.decode(Data("[1, 2]".utf8)) }
    #expect(throws: LensRulesFile.ReadError.notARulesFile) {
      try LensRulesFile.decode(Data(#"{"formatVersion": 1, "items": [{"type": "teleport"}]}"#.utf8))
    }
  }

  @Test
  func `imported copies get new ids so they never replace existing rules`() {
    let copies = file.withNewRuleIDs()

    #expect(copies.ruleCount == 3)
    #expect(Set(copies.rules.map(\.id)).isDisjoint(with: file.rules.map(\.id)))
    #expect(copies.rules.map(\.name) == file.rules.map(\.name))
  }

  @Test
  func `a Map Local rule's match limit survives the file and the copy`() throws {
    var once = mock
    once.matchLimit = 1
    let limited = LensRulesFile(items: [.rule(.mapLocal(once)), .rule(.mapLocal(mock))])

    let decoded = try LensRulesFile.decode(limited.encoded())
    #expect(decoded == limited)

    let limits = decoded.withNewRuleIDs().rules.map { rule -> Int? in
      guard case let .mapLocal(rule) = rule else { return nil }
      return rule.matchLimit
    }
    #expect(limits == [1, nil])
  }

  @Test
  func `a rule and a folder for some devices stay limited in the file and the copy`() throws {
    let limited = LensRulesFile(
      items: [
        .folder(.init(name: "Checkout", isEnabled: true, limitsToDevices: true, items: [.rule(.rewrite(rewrite))])),
        .folder(.init(name: "Login", isEnabled: true, items: [.rule(.mapLocal(mock))])),
        .rule(.breakpoint(pause)),
      ],
      limitedRuleIDs: [mock.id],
    )

    let decoded = try LensRulesFile.decode(limited.encoded())
    #expect(decoded == limited)

    let copies = decoded.withNewRuleIDs()
    #expect(copies.rules.filter { copies.limitedRuleIDs.contains($0.id) }.map(\.name) == ["Mock orders"])
    #expect(copies.items.map { item -> Bool in
      guard case let .folder(folder) = item else { return false }
      return folder.limitsToDevices
    } == [true, false, false])
  }

  @Test
  func `a limited rule that was copied by hand with its id stays limited, both times`() {
    let copies = LensRulesFile(items: [.rule(.mapLocal(mock)), .rule(.mapLocal(mock))], limitedRuleIDs: [mock.id])
      .withNewRuleIDs()

    #expect(copies.limitedRuleIDs.count == 2)
    #expect(copies.limitedRuleIDs == Set(copies.rules.map(\.id)))
  }

  @Test
  func `a file without the key limits nothing, and unlimited rules don't write it`() throws {
    let text = try #require(String(data: file.encoded(), encoding: .utf8))

    #expect(!text.contains("limitsToDevices"))
    #expect(try LensRulesFile.decode(Data(text.utf8)).limitedRuleIDs.isEmpty)
  }
}
