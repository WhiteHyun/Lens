import AppKit
import LensFoundation
import SwiftUI

public struct SaveAsVariableAction {
  private let perform: @MainActor (TrafficValueSelection) -> Void

  public init(_ perform: @escaping @MainActor (TrafficValueSelection) -> Void) {
    self.perform = perform
  }

  @MainActor
  public func callAsFunction(_ selection: TrafficValueSelection) {
    perform(selection)
  }
}

extension EnvironmentValues {
  @Entry public var saveAsVariable: SaveAsVariableAction?
}

public struct TrafficFieldAction {
  public let pick: @MainActor (JSONLocation, Bool) -> Void

  public init(_ pick: @escaping @MainActor (JSONLocation, Bool) -> Void) {
    self.pick = pick
  }
}

extension EnvironmentValues {
  @Entry public var trafficFieldAction: TrafficFieldAction?
}

struct JSONVariableMenu {
  let json: Data
  let kind: TrafficVariableSource.Kind
  let save: SaveAsVariableAction?
  var field: TrafficFieldAction?

  func selection(at location: JSONLocation?) -> TrafficValueSelection? {
    guard
      let location,
      let selection = TrafficValueSelection(kind: kind, location: location, in: json),
      !selection.value.isEmpty
    else { return nil }
    return selection
  }
}

final class MenuAction: NSObject {
  private let perform: @MainActor () -> Void

  private init(_ perform: @escaping @MainActor () -> Void) {
    self.perform = perform
  }

  static func item(title: String, systemImage: String, perform: @escaping @MainActor () -> Void) -> NSMenuItem {
    let action = MenuAction(perform)
    let item = NSMenuItem(title: title, action: #selector(run), keyEquivalent: "")
    item.target = action
    item.representedObject = action
    item.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil)
    return item
  }

  @objc
  private func run() {
    perform()
  }
}

extension View {
  // AppKit: shows selectable text's own menu and never asks SwiftUI for a `contextMenu` there.
  func secondaryClickMenu(_ items: @escaping @MainActor () -> [NSMenuItem]) -> some View {
    overlay { SecondaryClickMenu(items: items) }
  }
}

private struct SecondaryClickMenu: NSViewRepresentable {
  let items: @MainActor () -> [NSMenuItem]

  func makeNSView(context _: Context) -> SecondaryClickMenuView {
    SecondaryClickMenuView()
  }

  func updateNSView(_ view: SecondaryClickMenuView, context _: Context) {
    view.items = items
  }
}

final class SecondaryClickMenuView: NSView {
  var items: @MainActor () -> [NSMenuItem] = { [] }
  var routedEvent: () -> NSEvent? = { NSApp.currentEvent }
  private var isLookingUnder = false

  static func opensMenu(_ event: NSEvent) -> Bool {
    switch event.type {
    case .rightMouseDown: true
    case .leftMouseDown: event.modifierFlags.contains(.control)
    default: false
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard !isLookingUnder, let event = routedEvent(), Self.opensMenu(event) else { return nil }
    return super.hitTest(point)
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    let own = items()
    let menu = menuUnder(event) ?? NSMenu()
    guard !own.isEmpty else { return menu.items.isEmpty ? nil : menu }
    if !menu.items.isEmpty {
      menu.insertItem(.separator(), at: 0)
    }
    for (offset, item) in own.enumerated() {
      menu.insertItem(item, at: offset)
    }
    return menu
  }

  private func menuUnder(_ event: NSEvent) -> NSMenu? {
    guard let root = window?.contentView, let frame = root.superview else { return nil }
    isLookingUnder = true
    defer { isLookingUnder = false }
    var view = root.hitTest(frame.convert(event.locationInWindow, from: nil))
    while let current = view {
      if let menu = current.menu(for: event) {
        return menu
      }
      view = current.superview
    }
    return nil
  }
}
