import AppKit
import LensFoundation
import MotionUI
import SwiftUI

public final class FieldRows<Row: Identifiable & Equatable> {
  public struct List {
    let rows: () -> [Row]
    let isEmpty: (Row) -> Bool
    let read: (String) -> [PastedField]?
    let add: () -> Void
    let remove: (Row.ID) -> Void
    let paste: ([PastedField], Row.ID) -> Void
    let swap: (RowSwap<Row>) -> Void
    let removeName: LocalizedStringResource

    public init(
      rows: @escaping () -> [Row],
      isEmpty: @escaping (Row) -> Bool,
      read: @escaping (String) -> [PastedField]?,
      add: @escaping () -> Void,
      remove: @escaping (Row.ID) -> Void,
      paste: @escaping ([PastedField], Row.ID) -> Void,
      swap: @escaping (RowSwap<Row>) -> Void,
      removeName: LocalizedStringResource,
    ) {
      self.rows = rows
      self.isEmpty = isEmpty
      self.read = read
      self.add = add
      self.remove = remove
      self.paste = paste
      self.swap = swap
      self.removeName = removeName
    }
  }

  private struct Place: Hashable {
    let row: Row.ID
    let part: RowField.Part
  }

  private struct WeakField {
    weak var view: VariableNSTextField?
  }

  private enum Caret {
    case start
    case end
  }

  private var list: List?
  private var source: AnyHashable?
  private var animation: Animation?
  private weak var window: NSWindow?
  private var fields: [Place: WeakField] = [:]
  private var awaited: Place?
  private let hold: KeyHold = .init()
  private var isPressSpent = false

  public init() {
  }

  public func name(of row: Row.ID) -> RowField {
    RowField(list: self, row: row, part: .name)
  }

  public func value(of row: Row.ID) -> RowField {
    RowField(list: self, row: row, part: .value)
  }

  public func add() {
    guard let list else { return }
    let known = Set(list.rows().map(\.id))
    withAnimation(animation, list.add, completion: showCaret)
    if let added = list.rows().last(where: { !known.contains($0.id) }) {
      moveCaret(to: Place(row: added.id, part: .name))
    }
  }

  public func remove(_ row: Row.ID) {
    guard let list else { return }
    if rowWithCaret == row {
      window?.makeFirstResponder(nil)
    }
    change(named: list.removeName) { list.remove(row) }
  }

  private func change(named name: LocalizedStringResource, adding count: Int = 0, _ change: () -> Void) {
    guard let list else { return }
    let before = list.rows()
    withAnimation(count > 50 ? nil : animation, change) {
      if count > 0 {
        self.showCaret()
      }
    }
    let undo = RowSwap(from: list.rows(), backTo: before)
    if !undo.outgoing.isEmpty || !undo.incoming.allSatisfy(list.isEmpty) {
      register(undo, named: catalogText(name))
    }
  }

  private func register(_ step: RowSwap<Row>, named name: String) {
    guard let undoManager = window?.undoManager else { return }
    undoManager.registerUndo(withTarget: self) { _ in self.take(step, named: name) }
    undoManager.setActionName(name)
  }

  private func take(_ step: RowSwap<Row>, named name: String) {
    guard let list else { return }
    let before = list.rows()
    let caret = rowWithCaret
    withAnimation(animation) { list.swap(step) }
    register(RowSwap(from: list.rows(), backTo: before), named: name)

    let shown = step.incoming.first.map { Place(row: $0.id, part: .name) }
    if let caret, step.outgoing.contains(caret) {
      if let shown {
        moveCaret(to: shown)
      } else {
        window?.makeFirstResponder(nil)
      }
    } else if let shown {
      layOut()
      fields[shown]?.view?.scrollIntoView()
    }
  }

  private func forgetSteps() {
    window?.undoManager?.removeAllActions(withTarget: self)
  }

  private var rowWithCaret: Row.ID? {
    guard
      let editor = window?.firstResponder as? VariableFieldEditor,
      let field = editor.owner?.coordinator?.parent.row, field.list === self
    else { return nil }
    return field.row.base as? Row.ID
  }

  private func moveCaret(to place: Place, at caret: Caret = .end) {
    layOut()
    guard !takeCaret(to: place, at: caret), let window else { return }
    awaited = place
    hold.start(in: window) { [weak self] in self?.gaveUp() }
  }

  // SwiftUI: makes the field of a new row only when it lays the list out.
  private func layOut() {
    window?.contentView?.layoutSubtreeIfNeeded()
  }

  private func showCaret() {
    guard rowWithCaret != nil else { return }
    layOut()
    (window?.firstResponder as? VariableFieldEditor)?.owner?.scrollIntoView()
  }

  private func takeCaret(to place: Place, at caret: Caret) -> Bool {
    guard
      let field = fields[place]?.view, let window = field.window,
      window.makeFirstResponder(field), let editor = field.currentEditor()
    else { return false }
    editor.selectedRange = NSRange(location: caret == .start ? 0 : editor.string.utf16.count, length: 0)
    field.scrollIntoView()
    return true
  }

  private func gaveUp() {
    layOut()
    if let awaited, !takeCaret(to: awaited, at: .end) {
      window?.makeFirstResponder(nil)
    }
    stopWaiting()
  }

  private func stopWaiting() {
    awaited = nil
    hold.stop()
  }

  fileprivate func update(_ list: List, source: AnyHashable, isInUse: Bool, animation: Animation?) {
    self.list = list
    self.animation = animation
    if self.source != source || !isInUse {
      forgetSteps()
      self.source = source
    }
  }

  fileprivate func moved(to newWindow: NSWindow?) {
    guard newWindow !== window else { return }
    forgetSteps()
    if awaited != nil {
      stopWaiting()
    }
    window = newWindow
  }
}

extension FieldRows: RowFieldList {
  private func place(of field: RowField) -> Place? {
    (field.row.base as? Row.ID).map { Place(row: $0, part: field.part) }
  }

  func contains(_ field: RowField) -> Bool {
    guard let list, let place = place(of: field) else { return true }
    return list.rows().contains { $0.id == place.row }
  }

  func attach(_ view: VariableNSTextField, as field: RowField) {
    guard let place = place(of: field), fields[place]?.view !== view else { return }
    fields[place] = WeakField(view: view)
  }

  func detach(_ view: VariableNSTextField, from field: RowField) {
    guard let place = place(of: field), fields[place]?.view === view else { return }
    fields[place] = nil
  }

  func arrived(_ field: RowField) {
    guard let awaited, awaited == place(of: field) else { return }
    // SwiftUI: is still putting the row in, so this waits a turn.
    DispatchQueue.main.async { [self] in
      guard self.awaited == awaited, takeCaret(to: awaited, at: .end) else { return }
      stopWaiting()
    }
  }

  func handle(_ command: Selector, isHeld: Bool, in field: RowField) -> Bool {
    guard let list, let place = place(of: field) else { return false }
    let rows = list.rows()
    guard let index = rows.firstIndex(where: { $0.id == place.row }) else { return false }
    if !isHeld {
      isPressSpent = false
    }
    switch command {
    case #selector(NSResponder.insertNewline(_:)):
      if !isHeld {
        returnPressed(in: place, at: index, of: rows)
      }
      return true

    case #selector(NSResponder.deleteBackward(_:)):
      guard place.part == .name, list.isEmpty(rows[index]) else { return isPressSpent }
      if !isHeld {
        emptyRowDeleted(at: index, of: rows)
      }
      return true

    case #selector(NSResponder.moveUp(_:)) where index > 0:
      moveCaret(to: Place(row: rows[index - 1].id, part: place.part))
      return true

    case #selector(NSResponder.moveDown(_:)) where index + 1 < rows.count:
      moveCaret(to: Place(row: rows[index + 1].id, part: place.part))
      return true

    default:
      return false
    }
  }

  private func returnPressed(in place: Place, at index: Int, of rows: [Row]) {
    let isLast = index == rows.count - 1
    if isLast, list?.isEmpty(rows[index]) == true {
      remove(place.row)
    } else if place.part == .name {
      moveCaret(to: Place(row: place.row, part: .value))
    } else if isLast {
      add()
    } else {
      moveCaret(to: Place(row: rows[index + 1].id, part: .name))
    }
  }

  private func emptyRowDeleted(at index: Int, of rows: [Row]) {
    isPressSpent = true
    if index > 0 {
      moveCaret(to: Place(row: rows[index - 1].id, part: .value))
    } else if rows.count > 1 {
      moveCaret(to: Place(row: rows[1].id, part: .name), at: .start)
    }
    remove(rows[index].id)
  }

  func paste(_ text: String, into field: RowField) -> Bool {
    guard
      let list, let place = place(of: field), place.part == .name,
      let row = list.rows().first(where: { $0.id == place.row }), list.isEmpty(row),
      let pasted = list.read(text)
    else { return false }
    change(named: "Paste", adding: pasted.count) { list.paste(pasted, row.id) }
    let rows = list.rows()
    if let first = rows.firstIndex(where: { $0.id == row.id }) {
      let last = min(first + pasted.count, rows.count) - 1
      moveCaret(to: Place(row: rows[last].id, part: .value))
    }
    return true
  }
}

public struct RowField {
  enum Part {
    case name
    case value
  }

  let list: any RowFieldList
  let row: AnyHashable
  let part: Part
}

protocol RowFieldList: AnyObject {
  func contains(_ field: RowField) -> Bool
  func attach(_ view: VariableNSTextField, as field: RowField)
  func detach(_ view: VariableNSTextField, from field: RowField)
  func arrived(_ field: RowField)
  func handle(_ command: Selector, isHeld: Bool, in field: RowField) -> Bool
  func paste(_ text: String, into field: RowField) -> Bool
}

extension VariableNSTextField {
  fileprivate func scrollIntoView() {
    scrollToVisible(bounds.insetBy(dx: 0, dy: -8))
  }
}

extension View {
  public func fieldRows<Row>(
    _ rows: FieldRows<Row>,
    _ list: FieldRows<Row>.List,
    source: some Hashable,
  ) -> some View {
    background {
      FieldRowsAnchor(rows: rows, list: list, source: AnyHashable(source))
        .accessibilityHidden(true)
    }
  }
}

private struct FieldRowsAnchor<Row: Identifiable & Equatable>: NSViewRepresentable {
  final class Anchor: NSView {
    var moved: (NSWindow?) -> Void = { _ in }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      super.viewWillMove(toWindow: newWindow)
      moved(newWindow)
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }
  }

  let rows: FieldRows<Row>
  let list: FieldRows<Row>.List
  let source: AnyHashable

  func makeNSView(context _: Context) -> Anchor {
    let anchor = Anchor()
    anchor.moved = { [rows] in rows.moved(to: $0) }
    return anchor
  }

  func updateNSView(_: Anchor, context: Context) {
    let animation = Animation.lensHover.unlessReduced(context.environment.accessibilityReduceMotion)
    rows.update(list, source: source, isInUse: context.environment.isEnabled, animation: animation)
  }
}
