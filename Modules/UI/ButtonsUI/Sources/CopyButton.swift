import AppKit
import MotionUI
import SwiftUI

public struct CopyButton<Content: View>: View {
  private let pasteboard: NSPasteboard
  private let sharedFeedback: CopyFeedback?
  private let contents: @MainActor () async -> CopyContent?
  private let content: (_ isCopied: Bool) -> Content
  @State private var ownFeedback: CopyFeedback = .init()

  public init(
    to pasteboard: NSPasteboard = .general,
    feedback: CopyFeedback? = nil,
    text: @escaping @MainActor () async -> String?,
    @ViewBuilder content: @escaping (_ isCopied: Bool) -> Content,
  ) {
    self.pasteboard = pasteboard
    sharedFeedback = feedback
    contents = { await text().map(CopyContent.text) }
    self.content = content
  }

  public init(
    to pasteboard: NSPasteboard,
    contents: @escaping @MainActor () async -> CopyContent?,
    @ViewBuilder content: @escaping (_ isCopied: Bool) -> Content,
  ) {
    self.pasteboard = pasteboard
    sharedFeedback = nil
    self.contents = contents
    self.content = content
  }

  private var feedback: CopyFeedback {
    sharedFeedback ?? ownFeedback
  }

  public var body: some View {
    Button { copyButtonTapped() } label: {
      content(feedback.isShown)
    }
  }

  private func copyButtonTapped() {
    let changeCount = pasteboard.changeCount
    Task {
      guard let contents = await contents(), pasteboard.changeCount == changeCount else { return }
      feedback.copy(contents, to: pasteboard)
    }
  }
}

extension CopyButton where Content == CopyLabel {
  public init(
    _ title: LocalizedStringResource,
    to pasteboard: NSPasteboard = .general,
    text: @escaping @MainActor () async -> String?,
  ) {
    self.init(to: pasteboard, text: text) { CopyLabel(title: title, isCopied: $0) }
  }
}

public struct CopyLabel: View {
  let title: LocalizedStringResource
  let isCopied: Bool

  public init(title: LocalizedStringResource, isCopied: Bool) {
    self.title = title
    self.isCopied = isCopied
  }

  public var body: some View {
    Label {
      Text(title)
    } icon: {
      CopyGlyph(isCopied: isCopied)
    }
  }
}

// SwiftUI: VoiceOver names an icon-only `Label` through its icon.
public struct CopyGlyph: View {
  private let symbol: String
  private let isCopied: Bool

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(_ symbol: String = "doc.on.doc", isCopied: Bool) {
    self.symbol = symbol
    self.isCopied = isCopied
  }

  public var body: some View {
    Image(systemName: symbol)
      .hidden()
      .overlay {
        Image(systemName: isCopied ? "checkmark" : symbol)
          .contentTransition(.symbolEffect(.replace))
          .animation(.lensSnappy.unlessReduced(reduceMotion), value: isCopied)
      }
  }
}

@MainActor
@Observable
public final class CopyFeedback {
  public nonisolated static let duration: Duration = .milliseconds(1200)

  public private(set) var isShown = false
  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private var expiry: Task<Void, Never>?

  public init(clock: any Clock<Duration> = ContinuousClock()) {
    self.clock = clock
  }

  public func copy(_ text: String, to pasteboard: NSPasteboard = .general) {
    copy(.text(text), to: pasteboard)
  }

  func copy(_ contents: CopyContent, to pasteboard: NSPasteboard) {
    contents.write(to: pasteboard)
    copied()
    AccessibilityNotification.Announcement(String(localized: "Copied")).post()
  }

  public func copied() {
    isShown = true
    expiry?.cancel()
    expiry = Task { [weak self, clock] in
      try? await clock.sleep(for: Self.duration)
      guard !Task.isCancelled else { return }
      self?.isShown = false
    }
  }
}
