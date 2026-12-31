import Foundation
import Testing
@testable import TooltipUI

struct TooltipContentTests {
  @Test
  func `a catalog tooltip reads its text when asked`() {
    let content = TooltipContent("Sent by Lens", shortcut: "⌘R")
    #expect(content.text == "Sent by Lens")
    #expect(content.shortcut == "⌘R")
    #expect(!content.isEmpty)
  }

  @Test
  func `catalog tooltips compare by key and arguments`() {
    let started = "10:02:11"
    let other = "10:02:12"
    #expect(TooltipContent("Started \(started)") == TooltipContent("Started \(started)"))
    #expect(TooltipContent("Started \(started)") != TooltipContent("Started \(other)"))
    #expect(TooltipContent("Duplicate") != TooltipContent("Sent by Lens"))
    #expect(TooltipContent("Duplicate") != TooltipContent("Duplicate", shortcut: "⌘D"))
  }

  @Test
  func `a tooltip with no text shows nothing`() {
    let none = ""
    #expect(TooltipContent(text: "").isEmpty)
    #expect(TooltipContent("\(none)").isEmpty)
    #expect(!TooltipContent(text: "api.example.com").isEmpty)
    #expect(TooltipContent(text: "Duplicate") != TooltipContent("Duplicate"))
  }
}
