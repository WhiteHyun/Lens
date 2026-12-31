import Foundation
import Testing
@testable import CodeEditorUI

@MainActor
struct CodeEditorLogicTests {
  @Test
  func `tab inserts two spaces at cursor`() {
    let action = CodeEditorLogic.tabAction(in: "abcdef", selectedRange: NSRange(location: 3, length: 0))
    #expect(action.replacement == "  ")
    #expect(action.replaceRange == NSRange(location: 3, length: 0))
    #expect(action.cursorPosition == 5)
    #expect(action.selectionLength == 0)
  }

  @Test
  func `newline at start of file inserts bare newline`() {
    let action = CodeEditorLogic.newlineAction(in: "hello", selectedRange: NSRange(location: 5, length: 0))
    #expect(action.replacement == "\n")
    #expect(action.cursorPosition == 6)
  }

  @Test
  func `newline preserves current line indentation`() {
    let string = "  abc"
    let action = CodeEditorLogic.newlineAction(in: string, selectedRange: NSRange(location: 4, length: 0))
    #expect(action.replacement == "\n  ")
    #expect(action.cursorPosition == 4 + "\n  ".count)
  }

  @Test
  func `newline on unindented line inserts bare newline`() {
    let string = "foo"
    let action = CodeEditorLogic.newlineAction(in: string, selectedRange: NSRange(location: 3, length: 0))
    #expect(action.replacement == "\n")
  }

  @Test
  func `newline after { increases indent`() {
    let string = "{\n}"
    let action = CodeEditorLogic.newlineAction(in: string, selectedRange: NSRange(location: 1, length: 0))
    #expect(action.replacement == "\n  ")
    #expect(action.cursorPosition == 1 + "\n  ".count)
  }

  @Test
  func `newline after [ increases indent`() {
    let string = "["
    let action = CodeEditorLogic.newlineAction(in: string, selectedRange: NSRange(location: 1, length: 0))
    #expect(action.replacement == "\n  ")
  }

  @Test
  func `newline after < increases indent`() {
    let string = "<"
    let action = CodeEditorLogic.newlineAction(in: string, selectedRange: NSRange(location: 1, length: 0))
    #expect(action.replacement == "\n  ")
  }

  @Test
  func `newline after { respects existing indentation`() {
    let string = "  {"
    let action = CodeEditorLogic.newlineAction(in: string, selectedRange: NSRange(location: 3, length: 0))
    #expect(action.replacement == "\n    ")
  }

  @Test
  func `newline between {} splits into three lines`() {
    let string = "{}"
    let action = CodeEditorLogic.newlineAction(in: string, selectedRange: NSRange(location: 1, length: 0))
    #expect(action.replacement == "\n  \n")
    #expect(action.cursorPosition == 1 + "\n  ".count)
  }

  @Test
  func `newline between [] splits into three lines`() {
    let string = "[]"
    let action = CodeEditorLogic.newlineAction(in: string, selectedRange: NSRange(location: 1, length: 0))
    #expect(action.replacement == "\n  \n")
  }

  @Test
  func `newline between <> splits into three lines`() {
    let string = "<>"
    let action = CodeEditorLogic.newlineAction(in: string, selectedRange: NSRange(location: 1, length: 0))
    #expect(action.replacement == "\n  \n")
  }

  @Test
  func `newline between {} respects existing indent`() {
    let string = "  {}"
    let action = CodeEditorLogic.newlineAction(in: string, selectedRange: NSRange(location: 3, length: 0))
    #expect(action.replacement == "\n    \n  ")
    #expect(action.cursorPosition == 3 + "\n    ".count)
  }

  @Test
  func `newline before } decreases indent`() {
    let string = "{\n  }"
    let action = CodeEditorLogic.newlineAction(in: string, selectedRange: NSRange(location: 4, length: 0))
    #expect(action.replacement == "\n")
  }

  @Test
  func `typing { inserts {} and places cursor between`() {
    let action = CodeEditorLogic.pairInsertAction(char: "{", in: "", selectedRange: NSRange(location: 0, length: 0))
    #expect(action?.replacement == "{}")
    #expect(action?.cursorPosition == 1)
  }

  @Test
  func `typing [ inserts [] and places cursor between`() {
    let action = CodeEditorLogic.pairInsertAction(char: "[", in: "", selectedRange: NSRange(location: 0, length: 0))
    #expect(action?.replacement == "[]")
    #expect(action?.cursorPosition == 1)
  }

  @Test
  func `typing ( inserts () and places cursor between`() {
    let action = CodeEditorLogic.pairInsertAction(char: "(", in: "", selectedRange: NSRange(location: 0, length: 0))
    #expect(action?.replacement == "()")
    #expect(action?.cursorPosition == 1)
  }

  @Test
  func `typing < inserts <> and places cursor between`() {
    let action = CodeEditorLogic.pairInsertAction(char: "<", in: "", selectedRange: NSRange(location: 0, length: 0))
    #expect(action?.replacement == "<>")
    #expect(action?.cursorPosition == 1)
  }

  @Test
  func `typing " inserts paired quotes`() {
    let action = CodeEditorLogic.pairInsertAction(char: "\"", in: "", selectedRange: NSRange(location: 0, length: 0))
    #expect(action?.replacement == "\"\"")
    #expect(action?.cursorPosition == 1)
  }

  @Test
  func `typing " before alphanumeric skips auto-pair`() {
    let action = CodeEditorLogic.pairInsertAction(char: "\"", in: "abc", selectedRange: NSRange(location: 0, length: 0))
    #expect(action == nil)
  }

  @Test
  func `typing { wraps selection`() {
    let string = "hello"
    let action = CodeEditorLogic.pairInsertAction(char: "{", in: string, selectedRange: NSRange(location: 0, length: 5))
    #expect(action?.replacement == "{hello}")
    #expect(action?.cursorPosition == 6)
  }

  @Test
  func `typing [ wraps selection`() {
    let string = "abc"
    let action = CodeEditorLogic.pairInsertAction(char: "[", in: string, selectedRange: NSRange(location: 0, length: 3))
    #expect(action?.replacement == "[abc]")
    #expect(action?.cursorPosition == 4)
  }

  @Test
  func `skip } when already present at cursor`() {
    let pos = CodeEditorLogic.skipPosition(char: "}", in: "{}", selectedRange: NSRange(location: 1, length: 0))
    #expect(pos == 2)
  }

  @Test
  func `skip ] when already present at cursor`() {
    let pos = CodeEditorLogic.skipPosition(char: "]", in: "[]", selectedRange: NSRange(location: 1, length: 0))
    #expect(pos == 2)
  }

  @Test
  func `skip > when already present at cursor`() {
    let pos = CodeEditorLogic.skipPosition(char: ">", in: "<>", selectedRange: NSRange(location: 1, length: 0))
    #expect(pos == 2)
  }

  @Test
  func `no skip when character does not match`() {
    let pos = CodeEditorLogic.skipPosition(char: "}", in: "]", selectedRange: NSRange(location: 0, length: 0))
    #expect(pos == nil)
  }

  @Test
  func `no skip when selection is non-empty`() {
    let pos = CodeEditorLogic.skipPosition(char: "}", in: "{}", selectedRange: NSRange(location: 0, length: 1))
    #expect(pos == nil)
  }

  @Test
  func `backspace deletes {} pair`() {
    let action = CodeEditorLogic.backspacePairAction(in: "{}", selectedRange: NSRange(location: 1, length: 0))
    #expect(action?.replaceRange == NSRange(location: 0, length: 2))
    #expect(action?.replacement == "")
    #expect(action?.cursorPosition == 0)
  }

  @Test
  func `backspace deletes [] pair`() {
    let action = CodeEditorLogic.backspacePairAction(in: "[]", selectedRange: NSRange(location: 1, length: 0))
    #expect(action?.replaceRange == NSRange(location: 0, length: 2))
    #expect(action?.replacement == "")
  }

  @Test
  func `backspace deletes <> pair`() {
    let action = CodeEditorLogic.backspacePairAction(in: "<>", selectedRange: NSRange(location: 1, length: 0))
    #expect(action?.replacement == "")
    #expect(action?.cursorPosition == 0)
  }

  @Test
  func `backspace deletes "" pair`() {
    let action = CodeEditorLogic.backspacePairAction(in: "\"\"", selectedRange: NSRange(location: 1, length: 0))
    #expect(action?.replacement == "")
  }

  @Test
  func `backspace does not delete non-pair`() {
    let action = CodeEditorLogic.backspacePairAction(in: "{a}", selectedRange: NSRange(location: 2, length: 0))
    #expect(action == nil)
  }

  @Test
  func `backspace does nothing at start of string`() {
    let action = CodeEditorLogic.backspacePairAction(in: "{}", selectedRange: NSRange(location: 0, length: 0))
    #expect(action == nil)
  }

  @Test
  func `backspace does nothing when selection is non-empty`() {
    let action = CodeEditorLogic.backspacePairAction(in: "{}", selectedRange: NSRange(location: 0, length: 2))
    #expect(action == nil)
  }
}

extension CodeEditorLogicTests {
  @Test
  func `a remote prefix shifts a UTF16 selection while an edit inside it keeps a valid caret`() {
    let range = NSRange(location: 3, length: 1)
    #expect(CodeTextEditor.rebased(range, from: "A🚀Z", to: "👋A🚀Z") == NSRange(location: 5, length: 1))
    #expect(CodeTextEditor.rebased(range, from: "A🚀Z", to: "AZ") == NSRange(location: 1, length: 1))
    #expect(CodeTextEditor.rebased(range, from: "A🚀Z", to: "") == NSRange(location: 0, length: 0))
  }
}
