import AppKit
import LensFoundation
import ProxyEngine
import SwiftUI
import Testing
@testable import TransactionDetailUI

@MainActor
struct JSONVariableMenuTests {
  private let json: Data = .init(#"{"data":{"token":"abc","user":{"id":7}},"empty":"","none":null}"#.utf8)

  private func viewer() throws -> (JSONBodyView.Coordinator, BaseBodyTextView, [String]) {
    let pretty = try #require(JSONPrettyPrinter.prettyPrint(json))
    let coordinator = JSONBodyView.Coordinator()
    let textView = BaseBodyTextView()
    coordinator.textView = textView
    coordinator.setContent(PreparedContent(prettyJSON: pretty))
    return (coordinator, textView, pretty.components(separatedBy: "\n"))
  }

  private let copies = ["Copy Value", "Copy Path"]

  private func titles(_ coordinator: JSONBodyView.Coordinator, _ index: Int) -> [String] {
    coordinator.menuItems(atCharacter: index).map(\.title)
  }

  private func character(of text: String, in textView: NSTextView) throws -> Int {
    let range = (textView.string as NSString).range(of: text)
    try #require(range.location != NSNotFound)
    return range.location
  }

  @Test
  func `A line names the place it shows`() throws {
    let (coordinator, textView, _) = try viewer()
    #expect(try coordinator.location(ofCharacter: character(of: "\"token\"", in: textView))?.expression == "$.data.token")
    #expect(try coordinator.location(ofCharacter: character(of: "\"id\"", in: textView))?.expression == "$.data.user.id")
    #expect(coordinator.location(ofCharacter: 0) == nil)
    #expect(coordinator.location(ofCharacter: (textView.string as NSString).length) == nil)
  }

  @Test
  func `A folded region's line names its container, and lines after it keep their places`() throws {
    let (coordinator, textView, lines) = try viewer()
    let userLine = try #require(lines.firstIndex { $0.contains("\"user\"") })
    coordinator.toggleFold(at: userLine)

    #expect(!textView.string.contains("\"id\""))
    #expect(try coordinator.location(ofCharacter: character(of: "\"user\"", in: textView))?.expression == "$.data.user")
    #expect(try coordinator.location(ofCharacter: character(of: "\"empty\"", in: textView))?.expression == "$.empty")
  }

  @Test
  func `live fields work without variable saving and stay out of request menus`() throws {
    let (coordinator, textView, _) = try viewer()
    var picked = [String]()
    let field = TrafficFieldAction { location, column in
      picked.append((column ? "column " : "watch ") + (location.expression ?? ""))
    }
    coordinator.variableMenu = JSONVariableMenu(json: json, kind: .responseJSON, save: nil, field: field)
    let index = try character(of: "\"id\"", in: textView)
    #expect(titles(coordinator, index) == ["Copy Value", "Copy Path", "", "Watch Value", "Add as Column"])
    for item in coordinator.menuItems(atCharacter: index).suffix(2) {
      _ = try #require(item.target).perform(item.action)
    }
    #expect(picked == ["watch $.data.user.id", "column $.data.user.id"])
    coordinator.variableMenu = JSONVariableMenu(json: json, kind: .requestJSON, save: nil, field: field)
    #expect(titles(coordinator, index) == ["Copy Value", "Copy Path"])
  }

  @Test
  func `The menu offers a value worth saving and nothing for an empty one or a null`() throws {
    let (coordinator, textView, _) = try viewer()
    var saved = [TrafficValueSelection]()
    coordinator.variableMenu = JSONVariableMenu(
      json: json,
      kind: .responseJSON,
      save: SaveAsVariableAction { saved.append($0) },
    )

    #expect(try titles(coordinator, character(of: "\"token\"", in: textView)) == copies + ["", "Save as Variable…"])
    let item = try #require(try coordinator.menuItems(atCharacter: character(of: "\"token\"", in: textView)).last)
    _ = try #require(item.target).perform(#require(item.action))
    #expect(saved.map(\.value) == ["abc"])
    #expect(saved.first?.expression == "$.data.token")
    #expect(saved.first?.suggestedName == "token")
    #expect(saved.first?.kind == .responseJSON)

    #expect(try titles(coordinator, character(of: "\"empty\"", in: textView)) == copies)
    #expect(try titles(coordinator, character(of: "\"none\"", in: textView)) == copies)
    let user = try coordinator.menuItems(atCharacter: character(of: "\"user\"", in: textView))
    _ = try #require(user.last?.target).perform(#require(user.last?.action))
    #expect(saved.last?.value == #"{"id":7}"#)

    coordinator.variableMenu = nil
    #expect(try titles(coordinator, character(of: "\"token\"", in: textView)) == copies)
  }
}

@MainActor
struct RowVariableMenuTests {
  private func host(_ row: KVRow, saved: @escaping @MainActor (TrafficValueSelection) -> Void) -> (NSWindow, NSView) {
    let view = KVTable(rows: [row], transactionID: UUID(), variableKind: .requestHeader)
      .environment(\.saveAsVariable, SaveAsVariableAction(saved))
      .frame(width: 600)
    let host = NSHostingView(rootView: view)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 600, height: 40),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    return (window, host)
  }

  private func event(_ type: NSEvent.EventType, x: CGFloat, in window: NSWindow) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(
      with: type,
      location: NSPoint(x: x, y: 20),
      modifierFlags: [],
      timestamp: 0,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
  }

  private func route(_ event: NSEvent?, in view: NSView) {
    (view as? SecondaryClickMenuView)?.routedEvent = { event }
    for subview in view.subviews {
      route(event, in: subview)
    }
  }

  @Test
  func `A secondary click on the key or the value offers Save as Variable, and keeps the text's menu`() throws {
    var saved = [TrafficValueSelection]()
    let (window, host) = host(KVRow(id: 0, key: "X-Trace", value: "abcdefghijklmnopqrstuvwxyz")) { saved.append($0) }

    for (x, keepsTextMenu) in [(40.0, false), (300.0, true)] {
      let click = try event(.rightMouseDown, x: x, in: window)
      route(click, in: host)
      let menu = try #require(host.hitTest(NSPoint(x: x, y: 20))?.menu(for: click))
      #expect(menu.items.contains { $0.title == "Copy" } == keepsTextMenu)
      let item = try #require(menu.items.first { $0.title == "Save as Variable…" })
      _ = try #require(item.target).perform(#require(item.action))
    }
    #expect(saved.map(\.suggestedName) == ["X-Trace", "X-Trace"])
    #expect(saved.map(\.value) == ["abcdefghijklmnopqrstuvwxyz", "abcdefghijklmnopqrstuvwxyz"])
  }

  @Test
  func `Other clicks go to the row: the text stays selectable`() throws {
    let (window, host) = host(KVRow(id: 0, key: "X-Trace", value: "abcdefghijklmnopqrstuvwxyz")) { _ in }
    let click = try event(.leftMouseDown, x: 300, in: window)
    route(click, in: host)

    let hit = try #require(host.hitTest(NSPoint(x: 300, y: 20)))
    #expect(!(hit is SecondaryClickMenuView))
    #expect(hit !== host)
  }

  @Test
  func `A row with nothing to save has no item`() throws {
    let (window, host) = host(KVRow(id: 0, key: "X-Empty", value: "")) { _ in }
    let click = try event(.rightMouseDown, x: 40, in: window)
    route(click, in: host)

    let menu = try #require(host.hitTest(NSPoint(x: 40, y: 20))?.menu(for: click))
    #expect(!menu.items.contains { $0.title == "Save as Variable…" })
  }
}
