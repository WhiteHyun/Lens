import Foundation
import Testing
@testable import ToastUI

@MainActor
struct DeletionUndoTests {
  @MainActor
  private final class List {
    var rows = ["a", "b", "c"]
    var works = true
    let space: UUID = .init()
    let toasts: ToastCenter = .init()
    let undoManager: UndoManager = .init()
    let page: UUID = .init()
    let undo: DeletionUndo

    init(isOnScreen: Bool = true) {
      undo = DeletionUndo(topic: .deletedRules, toasts: toasts)
      undo.scopeChanged(to: space)
      if isOnScreen {
        undo.pageShown(page, undoManager: undoManager)
      }
    }

    func delete(_ row: String, in space: UUID? = nil) {
      delete(row, in: space, saying: "Deleted \(row)")
    }

    func delete(_ row: String, in space: UUID? = nil, saying message: String?) {
      let restore = takeOut(row)!
      undo.deleted(in: space ?? self.space, message, actionName: "Delete \(row)", restore: restore) { [self] in
        takeOut(row)
      }
    }

    private func takeOut(_ row: String) -> DeletionUndo.Restore? {
      guard works, let index = rows.firstIndex(where: { $0.hasPrefix(row) }) else { return nil }
      let taken = rows.remove(at: index)
      return { [self] in
        if works {
          rows.insert(taken, at: min(index, rows.count))
        }
        return works
      }
    }

    var toast: String? {
      toasts.queue.toasts.last?.message
    }

    func pressToast() {
      toasts.performAction(of: toasts.queue.toasts.last!.id)
    }
  }

  @Test
  func `the toast's Undo and ⌘Z bring back the same delete, once`() {
    let list = List()
    list.delete("b")
    #expect(list.toast == "Deleted b")
    #expect(list.undoManager.undoMenuItemTitle == "Undo Delete b")

    list.pressToast()
    #expect(list.rows == ["a", "b", "c"])
    #expect(list.toast == nil)
    #expect(!list.undoManager.canUndo)
    #expect(list.undoManager.redoMenuItemTitle == "Redo Delete b")
  }

  @Test
  func `several deletes come back one after another, the last first, and Redo deletes them again`() {
    let list = List()
    list.delete("a")
    list.delete("b")
    list.undoManager.undo()
    #expect(list.rows == ["b", "c"])
    list.undoManager.undo()
    #expect(list.rows == ["a", "b", "c"])

    list.undoManager.redo()
    #expect(list.rows == ["b", "c"])
    #expect(list.toast == "Deleted a")
    list.undoManager.undo()
    #expect(list.rows == ["a", "b", "c"])
  }

  @Test
  func `what was edited before Redo comes back with the edit`() {
    let list = List()
    list.delete("b")
    list.undoManager.undo()
    list.rows[1] = "b, edited"
    list.undoManager.redo()
    #expect(list.rows == ["a", "c"])
    list.undoManager.undo()
    #expect(list.rows == ["a", "b, edited", "c"])
  }

  @Test
  func `a delete made elsewhere has the toast, and ⌘Z once the list is on screen`() {
    let list = List(isOnScreen: false)
    list.delete("a")
    #expect(!list.undoManager.canUndo)

    list.undo.pageShown(list.page, undoManager: list.undoManager)
    #expect(list.undoManager.canUndo)
    list.undo.pageLeft(list.page)
    #expect(!list.undoManager.canUndo)

    list.pressToast()
    #expect(list.rows == ["a", "b", "c"])
    list.undo.pageShown(list.page, undoManager: list.undoManager)
    #expect(!list.undoManager.canUndo)
  }

  @Test
  func `⌘Z takes back only what was deleted in the Space on screen`() {
    let list = List()
    let other = UUID()
    list.delete("a")

    list.undo.scopeChanged(to: other)
    #expect(!list.undoManager.canUndo)
    #expect(list.toast == nil)

    list.delete("b")
    #expect(list.toast == nil)
    #expect(!list.undoManager.canUndo)

    list.undo.scopeChanged(to: list.space)
    list.undoManager.undo()
    list.undoManager.undo()
    #expect(list.rows == ["a", "b", "c"])
  }

  @Test(arguments: [true, false])
  func `what couldn't be put back can be tried again`(isOnScreen: Bool) async {
    let list = List(isOnScreen: isOnScreen)
    list.delete("a")
    list.works = false
    list.pressToast()
    for _ in 0 ..< 10 {
      await Task.yield()
    }
    #expect(list.rows == ["b", "c"])
    #expect(!list.undoManager.canRedo)

    list.works = true
    list.undo.pageShown(list.page, undoManager: list.undoManager)
    list.undoManager.undo()
    #expect(list.rows == ["a", "b", "c"])
    #expect(!list.undoManager.canUndo)
    #expect(list.undoManager.canRedo)
  }

  @Test
  func `a change that the list itself shows has ⌘Z and Redo without a toast`() {
    let list = List()
    list.delete("b", saying: nil)
    #expect(list.toast == nil)
    #expect(list.undoManager.undoMenuItemTitle == "Undo Delete b")

    list.undoManager.undo()
    #expect(list.rows == ["a", "b", "c"])
    list.undoManager.redo()
    #expect(list.rows == ["a", "c"])
    #expect(list.toast == nil)

    list.undoManager.undo()
    list.delete("a")
    list.delete("c", saying: nil)
    #expect(list.toast == "Deleted a")
    list.pressToast()
    #expect(list.rows == ["a", "b"])
  }

  @Test
  func `a new delete leaves nothing to redo`() {
    let list = List()
    list.delete("a")
    list.undoManager.undo()
    list.delete("b")
    #expect(!list.undoManager.canRedo)
    #expect(list.rows == ["a", "c"])
  }

  @Test
  func `only the last twenty deletes are kept`() {
    let list = List()
    list.rows = (0 ..< 25).map(String.init)
    for row in list.rows {
      list.delete(row)
    }
    var count = 0
    while list.undoManager.canUndo {
      list.undoManager.undo()
      count += 1
    }
    #expect(count == DeletionUndo.limit)
    #expect(list.rows.count == DeletionUndo.limit)
  }
}
