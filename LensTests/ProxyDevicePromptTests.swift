import AlertUI
import Foundation
import ProxyEngine
import Testing
@testable import Lens

@MainActor
struct ProxyDevicePromptTests {
  private let phone: ProxyDevice = .init(address: "192.0.2.12", platform: .iPhone)
  private let other: ProxyDevice = .init(address: "192.0.2.40", platform: nil)

  @Test
  func `devices are asked about one at a time, and only the person's click allows one`() throws {
    var shown = [AlertContent]()
    var answers = [String]()
    let prompt = ProxyDevicePrompt(present: { shown.append($0) }, dismiss: {
    })
    let answer: @MainActor (ProxyDevice, Bool) -> Void = { device, allows in answers.append("\(device.address) \(allows)") }

    prompt.ask(about: [phone], answer: answer)
    prompt.ask(about: [phone, other], answer: answer)
    #expect(shown.count == 1)
    let first = try #require(shown.first)
    #expect(first.title.contains("iPhone"))
    #expect(first.message.contains("192.0.2.12"))
    #expect(first.opensByItself)

    #expect(first.actions.map(\.title) == ["Deny", "Allow"])
    #expect(first.actions.map(\.shortcut) == [.cancel, .none])
    first.actions.last?.action()
    #expect(answers == ["192.0.2.12 true"])

    prompt.ask(about: [other], answer: answer)
    #expect(shown.count == 2)
    shown.last?.actions.first { $0.shortcut == .cancel }?.action()
    #expect(answers == ["192.0.2.12 true", "192.0.2.40 false"])
  }

  @Test
  func `the prompt goes away once its device waits no more`() {
    var presented = 0
    var dismissed = 0
    let prompt = ProxyDevicePrompt(present: { _ in presented += 1 }, dismiss: { dismissed += 1 })
    prompt.ask(about: [phone]) { _, _ in }
    prompt.ask(about: []) { _, _ in }
    #expect(presented == 1)
    #expect(dismissed == 1)

    prompt.ask(about: [phone]) { _, _ in }
    #expect(presented == 2)
  }
}
