import CommandBarFeature
import Foundation
import Testing

struct ShortcutListTests {
  @Test
  func `commands join their groups, and each key combination is listed once`() {
    let groups = ShortcutList.groups(commands: [
      Command(id: "go.traffic", title: "All Traffic", kind: .navigation, symbol: "", shortcut: "⌘1"),
      Command(id: "go.rules", title: "Rules", kind: .navigation, symbol: "", shortcut: "⌘2"),
      Command(id: "request.new", title: "New Request…", kind: .action, symbol: "", shortcut: "⌘N"),
      Command(id: "go.settings", title: "Open Settings", kind: .navigation, symbol: "", shortcut: "⌘,"),
      Command(id: "go.guide", title: "Setup Guide", kind: .navigation, symbol: ""),
      Command(id: "window.sidebar", title: "Hide Sidebar", kind: .action, symbol: "", shortcut: "⌃⌘S"),
    ])

    #expect(groups == [
      ShortcutList.Group(title: "Lens", items: [
        ShortcutList.Item(action: "Settings", keys: "⌘,"),
        ShortcutList.Item(action: "Command Bar", keys: "⌘L"),
        ShortcutList.Item(action: "Lens Chat", keys: "⌘J"),
        ShortcutList.Item(action: "New Chat", keys: "⇧⌘J"),
        ShortcutList.Item(action: "Search This Page", keys: "⌥⌘F"),
      ]),
      ShortcutList.Group(title: "Go", items: [
        ShortcutList.Item(action: "All Traffic", keys: "⌘1"),
        ShortcutList.Item(action: "Rules", keys: "⌘2"),
        ShortcutList.Item(action: "Back", keys: "⌘["),
        ShortcutList.Item(action: "Forward", keys: "⌘]"),
      ]),
      ShortcutList.Group(title: "Traffic", items: [
        ShortcutList.Item(action: "Find", keys: "⌘F"),
        ShortcutList.Item(action: "Find Next", keys: "⌘G"),
        ShortcutList.Item(action: "Find Previous", keys: "⇧⌘G"),
        ShortcutList.Item(action: "Open or Close Selected Request", keys: "↩"),
        ShortcutList.Item(action: "Preview", keys: "⇧-click"),
        ShortcutList.Item(action: "First Request", keys: "⌘↑"),
        ShortcutList.Item(action: "Last Request", keys: "⌘↓"),
        ShortcutList.Item(action: "Select All", keys: "⌘A"),
        ShortcutList.Item(action: "Copy URL", keys: "⌘C"),
        ShortcutList.Item(action: "Delete Requests", keys: "⌫"),
        ShortcutList.Item(action: "Add Traffic Marker", keys: "⌃⌥M"),
        ShortcutList.Item(action: "New Collection from Selection", keys: "⌃⌘N"),
        ShortcutList.Item(action: "Paste cURL", keys: "⌘V"),
        ShortcutList.Item(action: "Resume", keys: "⌘↩"),
        ShortcutList.Item(action: "Resume Original", keys: "⌥⌘↩"),
        ShortcutList.Item(action: "New Request", keys: "⌘N"),
        ShortcutList.Item(action: "Reopen Closed Request", keys: "⇧⌘T"),
        ShortcutList.Item(action: "Repeat Request", keys: "⌘R"),
        ShortcutList.Item(action: "Edit and Repeat", keys: "⌘E"),
        ShortcutList.Item(action: "Clear Traffic", keys: "⌘K"),
        ShortcutList.Item(action: "Pause or Resume Capture", keys: "⌥⌘P"),
        ShortcutList.Item(action: "Start or Stop Recording", keys: "⇧⌘R"),
        ShortcutList.Item(action: "Save Current Capture", keys: "⇧⌘S"),
      ]),
      ShortcutList.Group(title: "Rules", items: [
        ShortcutList.Item(action: "New Rule", keys: "⇧⌘N"),
        ShortcutList.Item(action: "Save Changes", keys: "⌘S"),
        ShortcutList.Item(action: "Save Rule", keys: "⌘↩"),
      ]),
      ShortcutList.Group(title: "Window", items: [
        ShortcutList.Item(action: "Send Request", keys: "⌘↩"),
        ShortcutList.Item(action: "Cancel Request", keys: "⌘."),
        ShortcutList.Item(action: "Previous Request", keys: "⇧⌘["),
        ShortcutList.Item(action: "Next Request", keys: "⇧⌘]"),
        ShortcutList.Item(action: "Recent Requests", keys: "⌃⇥"),
        ShortcutList.Item(action: "Save Request", keys: "⌘S"),
        ShortcutList.Item(action: "Close Request", keys: "⌘W"),
        ShortcutList.Item(action: "Enter Full Screen", keys: "⌃⌘F"),
        ShortcutList.Item(action: "Hide Sidebar", keys: "⌃⌘S"),
      ]),
    ])
  }

  @Test
  func `no group gives one key two meanings`() {
    for group in ShortcutList.groups(commands: []) {
      let keys = group.items.map(\.keys)
      #expect(Set(keys).count == keys.count, "\(group.title)")
    }
  }

  @Test
  func `a command the bar titles by the moment is listed under its own name`() throws {
    let groups = ShortcutList.groups(commands: [
      Command(
        id: "traffic.clear",
        verbatimTitle: "Clear Traffic for api.example.com",
        kind: .action,
        symbol: "trash",
        shortcut: "⌘K",
      )
    ])

    let traffic = try #require(groups.first { $0.title == "Traffic" })
    #expect(traffic.items.contains(ShortcutList.Item(action: "Clear Traffic", keys: "⌘K")))
    #expect(!traffic.items.contains { $0.action.contains("api.example.com") })
  }

  @Test
  func `New Rule's key is listed once, with the rules`() {
    let groups = ShortcutList.groups(commands: [
      Command(id: "rule.new", title: "New Rule", kind: .action, symbol: "slider.horizontal.3", shortcut: "⇧⌘N")
    ])

    let withKey = groups.filter { $0.items.contains { $0.keys == "⇧⌘N" } }
    #expect(withKey.map(\.title) == ["Rules"])
    #expect(groups.flatMap(\.items).filter { $0.action == "New Rule" }.count == 1)
  }

  @Test
  func `a key that turns something on and off is listed once, for both`() {
    let groups = ShortcutList.groups(commands: [
      Command(id: "capture.pause", title: "Resume Capture", kind: .action, symbol: "", shortcut: "⌥⌘P"),
      Command(id: "capture.record", title: "Stop Recording", kind: .action, symbol: "", shortcut: "⇧⌘R"),
    ])

    let items = groups.flatMap(\.items)
    #expect(items.filter { $0.keys == "⌥⌘P" }.map(\.action) == ["Pause or Resume Capture"])
    #expect(items.filter { $0.keys == "⇧⌘R" }.map(\.action) == ["Start or Stop Recording"])
  }
}
