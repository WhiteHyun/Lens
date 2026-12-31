import Foundation

public enum ShortcutList {
  public struct Item: Equatable, Sendable {
    public var action: String
    public var keys: String

    public init(action: String, keys: String) {
      self.action = action
      self.keys = keys
    }
  }

  public struct Group: Equatable, Sendable {
    public var title: String
    public var items: [Item]

    public init(title: String, items: [Item]) {
      self.title = title
      self.items = items
    }
  }

  static let fixed: [(group: String, item: Item)] = [
    ("Lens", Item(action: String(localized: "Settings"), keys: "⌘,")),
    ("Lens", Item(action: String(localized: "Command Bar"), keys: "⌘L")),
    ("Lens", Item(action: String(localized: "Lens Chat"), keys: "⌘J")),
    ("Lens", Item(action: String(localized: "New Chat"), keys: "⇧⌘J")),
    ("Lens", Item(action: String(localized: "Search This Page"), keys: "⌥⌘F")),
    ("Window", Item(action: String(localized: "Send Request"), keys: "⌘↩")),
    ("Window", Item(action: String(localized: "Cancel Request"), keys: "⌘.")),
    ("Window", Item(action: String(localized: "Previous Request"), keys: "⇧⌘[")),
    ("Window", Item(action: String(localized: "Next Request"), keys: "⇧⌘]")),
    ("Window", Item(action: String(localized: "Recent Requests"), keys: "⌃⇥")),
    ("Window", Item(action: String(localized: "Save Request"), keys: "⌘S")),
    ("Window", Item(action: String(localized: "Close Request"), keys: "⌘W")),
    ("Window", Item(action: String(localized: "Enter Full Screen"), keys: "⌃⌘F")),
    ("Traffic", Item(action: String(localized: "Find"), keys: "⌘F")),
    ("Traffic", Item(action: String(localized: "Find Next"), keys: "⌘G")),
    ("Traffic", Item(action: String(localized: "Find Previous"), keys: "⇧⌘G")),
    ("Traffic", Item(action: String(localized: "Open or Close Selected Request"), keys: "↩")),
    ("Traffic", Item(action: String(localized: "Preview"), keys: String(localized: "⇧-click"))),
    ("Traffic", Item(action: String(localized: "First Request"), keys: "⌘↑")),
    ("Traffic", Item(action: String(localized: "Last Request"), keys: "⌘↓")),
    ("Traffic", Item(action: String(localized: "Select All"), keys: "⌘A")),
    ("Traffic", Item(action: String(localized: "Copy URL"), keys: "⌘C")),
    ("Traffic", Item(action: String(localized: "Delete Requests"), keys: "⌫")),
    ("Traffic", Item(action: String(localized: "Add Traffic Marker"), keys: "⌃⌥M")),
    ("Traffic", Item(action: String(localized: "New Collection from Selection"), keys: "⌃⌘N")),
    ("Traffic", Item(action: String(localized: "Paste cURL"), keys: "⌘V")),
    ("Traffic", Item(action: String(localized: "Resume"), keys: "⌘↩")),
    ("Traffic", Item(action: String(localized: "Resume Original"), keys: "⌥⌘↩")),
    ("Rules", Item(action: String(localized: "New Rule"), keys: "⇧⌘N")),
    ("Rules", Item(action: String(localized: "Save Changes"), keys: "⌘S")),
    ("Rules", Item(action: String(localized: "Save Rule"), keys: "⌘↩")),
  ]

  static let situational: [Command] = [
    Command(id: "go.back", title: "Back", kind: .navigation, symbol: "", shortcut: "⌘["),
    Command(id: "go.forward", title: "Forward", kind: .navigation, symbol: "", shortcut: "⌘]"),
    Command(id: "request.reopen", title: "Reopen Closed Request", kind: .action, symbol: "", shortcut: "⇧⌘T"),
    Command(id: "traffic.repeat", title: "Repeat Request", kind: .action, symbol: "", shortcut: "⌘R"),
    Command(id: "traffic.editRepeat", title: "Edit and Repeat", kind: .action, symbol: "", shortcut: "⌘E"),
    Command(id: "traffic.clear", title: "Clear Traffic", kind: .action, symbol: "", shortcut: "⌘K"),
    Command(id: "capture.pause", title: "Pause or Resume Capture", kind: .action, symbol: "", shortcut: "⌥⌘P"),
    Command(id: "capture.record", title: "Start or Stop Recording", kind: .action, symbol: "", shortcut: "⇧⌘R"),
    Command(id: "capture.save", title: "Save Current Capture", kind: .action, symbol: "", shortcut: "⇧⌘S"),
  ]

  public static func groups(commands: [Command]) -> [Group] {
    var entries = fixed
    let registered = commands.filter { command in !situational.contains { $0.id == command.id } }
    for command in registered + situational {
      guard let keys = command.shortcut, !entries.contains(where: { $0.item.keys == keys }) else { continue }
      let action = command.title.replacingOccurrences(of: "…", with: "")
      entries.append((group(of: command), Item(action: action, keys: keys)))
    }
    return [
      ("Lens", String(localized: "Lens")),
      ("Go", String(localized: "Go")),
      ("Traffic", String(localized: "Traffic")),
      ("Rules", String(localized: "Rules")),
      ("Window", String(localized: "Window")),
    ]
    .map { group, title in Group(title: title, items: entries.filter { $0.group == group }.map(\.item)) }
    .filter { !$0.items.isEmpty }
  }

  private static func group(of command: Command) -> String {
    if command.id.hasPrefix("go.") {
      return "Go"
    }
    return ["traffic.", "request.", "capture."].contains { command.id.hasPrefix($0) } ? "Traffic" : "Window"
  }
}
