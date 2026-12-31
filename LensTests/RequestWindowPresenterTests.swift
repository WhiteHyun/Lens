import AppFeature
import AppKit
import ComposableArchitecture
import LensFoundation
import RequestWindowFeature
import SwiftUI
import Testing
@testable import Lens

@MainActor
struct RequestWindowPresenterTests {
  @Test
  func `one window is made, comes forward again, and goes when dismissed`() throws {
    let presenter = RequestWindowPresenter()
    presenter.animates = false
    #expect(!presenter.isPresented)

    presenter.present(content: { Color.clear }, onRequestClose: {
    })
    let window = try #require(presenter.window)
    #expect(window.isVisible)
    #expect(window.identifier?.rawValue == RequestWindowPresenter.identifier)
    #expect(window.contentMinSize == RequestWindowPresenter.minimumContentSize)
    #expect(window.titleVisibility == .hidden)
    #expect(!window.isRestorable)

    window.orderOut(nil)
    presenter.present(content: { Color.clear }, onRequestClose: {
    })
    #expect(presenter.window === window)
    #expect(window.isVisible)

    presenter.dismiss()
    #expect(!presenter.isPresented)
    #expect(!window.isVisible)
  }

  @Test
  func `the close button and File › Close ask the request to close and leave the window`() throws {
    let presenter = RequestWindowPresenter()
    presenter.animates = false
    var asked = 0
    presenter.present(content: { Color.clear }, onRequestClose: { asked += 1 })
    let window = try #require(presenter.window)
    defer { presenter.dismiss() }

    window.performClose(nil)
    #expect(asked == 1)
    #expect(window.isVisible)

    let button = try #require(window.standardWindowButton(.closeButton))
    button.performClick(nil)
    #expect(asked == 2)
    #expect(window.isVisible)
  }

  @Test
  func `⌘S in the Request window is Save, and the window goes when the request closes`() async throws {
    let appState = AppState()
    var shown = 0
    var closed = 0
    appState.requestWindow = (show: { shown += 1 }, close: { closed += 1 })
    appState.appStore.send(.requestWindow(.open(RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Orders",
      method: "GET",
      urlString: "https://example.com/orders",
    ))))
    #expect(appState.hasOpenRequest)
    try await waitUntil { shown == 1 }

    let presenter = RequestWindowPresenter()
    presenter.animates = false
    presenter.present(
      content: {
        RequestWindowContent()
          .environment(appState)
          .environment(appState.trafficMirror)
          .environment(appState.breakpointMirror)
      },
      onRequestClose: { appState.requestWindowCloseRequested() },
    )
    let window = try #require(presenter.window)
    defer { presenter.dismiss() }
    window.contentView?.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(300))

    let save = try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: .command,
      timestamp: 0,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "s",
      charactersIgnoringModifiers: "s",
      isARepeat: false,
      keyCode: 1,
    ))
    #expect(window.performKeyEquivalent(with: save))

    window.performClose(nil)
    #expect(!appState.hasOpenRequest)
    try await waitUntil { closed == 1 }
  }

  @Test
  func `⌘S with nothing to save stays in the Request window`() async throws {
    let appState = AppState()
    appState.appStore.send(.requestWindow(.open(RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "",
      method: "GET",
      urlString: "",
    ))))
    let presenter = RequestWindowPresenter()
    presenter.animates = false
    presenter.present(
      content: {
        RequestWindowContent()
          .environment(appState)
          .environment(appState.trafficMirror)
          .environment(appState.breakpointMirror)
      },
      onRequestClose: {
      },
    )
    let window = try #require(presenter.window)
    defer { presenter.dismiss() }
    try await Task.sleep(for: .milliseconds(300))
    #expect(!appState.appStore.requestWindow.isAwaitingSaveRequest)

    let save = try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: .command,
      timestamp: 0,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "s",
      charactersIgnoringModifiers: "s",
      isARepeat: false,
      keyCode: 1,
    ))
    #expect(window.performKeyEquivalent(with: save))
    #expect(!appState.appStore.requestWindow.isAwaitingSaveRequest)
    let other = try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: .command,
      timestamp: 0,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "j",
      charactersIgnoringModifiers: "j",
      isARepeat: false,
      keyCode: 38,
    ))
    #expect(!window.performKeyEquivalent(with: other))
  }

  @Test
  func `an opened request has nothing focused, and a new one starts in the address bar`() async throws {
    func firstResponder(source: RepeatableRequest.Source) async throws -> NSResponder? {
      let appState = AppState()
      appState.appStore.send(.requestWindow(.open(RepeatableRequest(
        id: UUID(),
        source: source,
        name: "Orders",
        method: "GET",
        urlString: "https://example.com/orders",
      ))))
      let presenter = RequestWindowPresenter()
      presenter.animates = false
      presenter.present(
        content: {
          RequestWindowContent()
            .environment(appState)
            .environment(appState.trafficMirror)
            .environment(appState.breakpointMirror)
        },
        onRequestClose: {
        },
      )
      let window = try #require(presenter.window)
      try await Task.sleep(for: .milliseconds(400))
      let responder = window.firstResponder
      let isWindow = responder === window
      presenter.dismiss()
      return isWindow ? nil : responder
    }

    #expect(try await firstResponder(source: .transaction) == nil)
    #expect(try await firstResponder(source: .new) is NSTextView)
  }

  @Test
  func `the window grows out of where it was asked for, and shrinks away when dismissed`() async throws {
    func transitions() -> [NSWindow] {
      NSApp.windows.filter { $0.identifier?.rawValue == RequestWindowTransition.identifier && $0.isVisible }
    }
    let presenter = RequestWindowPresenter()
    presenter.present(content: { Color.white }, from: NSPoint(x: 200, y: 200), onRequestClose: {
    })
    let window = try #require(presenter.window)
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      presenter.dismiss()
      return
    }
    #expect(window.isVisible)
    #expect(window.alphaValue == 0)
    #expect(transitions().count == 1)

    try await Task.sleep(for: .milliseconds(700))
    #expect(window.alphaValue == 1)
    #expect(transitions().isEmpty)

    presenter.dismiss()
    #expect(!presenter.isPresented)
    #expect(!window.isVisible)
    #expect(transitions().count == 1)
    try await Task.sleep(for: .milliseconds(500))
    #expect(transitions().isEmpty)
  }

  @Test
  func `a window dismissed while it opens leaves nothing behind`() async throws {
    let presenter = RequestWindowPresenter()
    presenter.present(content: { Color.white }, onRequestClose: {
    })
    let window = try #require(presenter.window)
    presenter.dismiss()
    let left = NSApp.windows.filter { $0.identifier?.rawValue == RequestWindowTransition.identifier && $0.isVisible }
    #expect(left.isEmpty)
    #expect(!window.isVisible)
    #expect(window.alphaValue == 1)
    try await Task.sleep(for: .milliseconds(1200))
    #expect(!window.isVisible)
    #expect(!presenter.isPresented)
  }

  @Test
  func `a click is where the window grows from, unless a key came after it or it is old`() {
    let recorder = InputRecorder()
    #expect(recorder.recentClick(now: 100) == nil)

    recorder.recordClick(at: NSPoint(x: 40, y: 60), time: 100)
    #expect(recorder.recentClick(now: 100.4) == NSPoint(x: 40, y: 60))
    #expect(recorder.recentClick(now: 102) == nil)

    recorder.recordClick(at: NSPoint(x: 40, y: 60), time: 200)
    recorder.recordKey(at: 200.2)
    #expect(recorder.recentClick(now: 200.4) == nil)
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !condition(), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition())
  }
}
