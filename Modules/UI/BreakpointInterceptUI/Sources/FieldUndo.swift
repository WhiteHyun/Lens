import AppKit
import SwiftUI

struct FieldUndo: NSViewRepresentable {
  let interceptionID: UUID

  final class Listener: NSView {
    private var interceptionID: UUID?

    override init(frame: NSRect) {
      super.init(frame: frame)
      for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
        NotificationCenter.default.addObserver(self, selector: #selector(textWasUndone), name: name, object: nil)
      }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    func show(_ id: UUID) {
      let last = interceptionID
      interceptionID = id
      guard last != nil, last != id else { return }
      Task { [weak self] in self?.fieldEditor?.undoManager?.removeAllActions() }
    }

    @objc
    private func textWasUndone(_ notification: Notification) {
      guard let fieldEditor, fieldEditor.undoManager === notification.object as? UndoManager else { return }
      fieldEditor.didChangeText()
    }

    private var fieldEditor: NSTextView? {
      guard
        let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor,
        let field = editor.delegate as? NSView, bounds.intersects(convert(field.bounds, from: field))
      else { return nil }
      return editor
    }
  }

  func makeNSView(context _: Context) -> Listener {
    Listener()
  }

  func updateNSView(_ view: Listener, context _: Context) {
    view.show(interceptionID)
  }
}
