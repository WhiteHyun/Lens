import Foundation

public nonisolated enum FeatureTourChapter: Int, CaseIterable, Identifiable, Sendable {
  case inspect
  case spaces
  case rules
  case replay

  public var id: Self {
    self
  }

  var title: String {
    switch self {
    case .inspect: String(localized: "See every request")
    case .spaces: String(localized: "Give each project a Space")
    case .rules: String(localized: "Shape the response")
    case .replay: String(localized: "Replay. Compare. Understand.")
    }
  }

  var detail: String {
    switch self {
    case .inspect: String(
        localized: "Follow HTTP and HTTPS traffic, then open a request to inspect its headers, body, and timing."
      )

    case .spaces: String(localized: "Keep traffic and rules together in a Space. Switch projects without mixing their work.")

    case .rules: String(localized: "Serve a file with Map Local, change a response with Rewrite, or pause it with a Breakpoint.")

    case .replay: String(localized: "Send a request again and compare its request and response side by side.")
    }
  }

  var symbol: String {
    switch self {
    case .inspect: "line.3.horizontal.decrease"
    case .spaces: "rectangle.on.rectangle"
    case .rules: "slider.horizontal.3"
    case .replay: "arrow.triangle.2.circlepath"
    }
  }
}

public nonisolated struct FeatureTourPlayback: Equatable, Sendable {
  public static let chapterDuration: TimeInterval = 8.5

  private(set) var chapter: FeatureTourChapter = .inspect
  private(set) var elapsed: TimeInterval = 0
  var isPaused = false

  var progress: Double {
    elapsed / Self.chapterDuration
  }

  mutating func select(_ chapter: FeatureTourChapter) {
    self.chapter = chapter
    elapsed = 0
  }

  mutating func advance(by interval: TimeInterval, reduceMotion: Bool = false) {
    guard !isPaused, !reduceMotion, interval.isFinite, interval > 0 else { return }
    let cycle = Self.chapterDuration * Double(FeatureTourChapter.allCases.count)
    let time = (Double(chapter.rawValue) * Self.chapterDuration + elapsed + interval.truncatingRemainder(dividingBy: cycle))
      .truncatingRemainder(dividingBy: cycle)
    chapter = FeatureTourChapter(rawValue: Int(time / Self.chapterDuration)) ?? .inspect
    elapsed = time.truncatingRemainder(dividingBy: Self.chapterDuration)
  }
}
