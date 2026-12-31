import AppKit
import Testing
@testable import ButtonsUI

@MainActor
struct CopyContentTests {
  @Test
  func `a picture is there in each of its types, and takes the place of the text before it`() {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let feedback = CopyFeedback()
    feedback.copy("before", to: pasteboard)
    #expect(pasteboard.string(forType: .string) == "before")

    let jpeg = Data([0xFF, 0xD8])
    let png = Data([0x89, 0x50])
    let types = [
      CopyContent.TypedData(type: "public.jpeg", data: jpeg),
      CopyContent.TypedData(type: "public.png", data: png),
    ]
    feedback.copy(.picture(types), to: pasteboard)
    #expect(feedback.isShown)
    #expect(pasteboard.string(forType: .string) == nil)
    #expect(pasteboard.data(forType: .png) == png)
    #expect(pasteboard.data(forType: NSPasteboard.PasteboardType("public.jpeg")) == jpeg)
    #expect(pasteboard.pasteboardItems?.count == 1)
  }
}
