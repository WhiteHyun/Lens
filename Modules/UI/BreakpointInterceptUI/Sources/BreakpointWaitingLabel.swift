import DesignTokens
import Foundation
import SwiftUI

public struct BreakpointWaitingLabel: View {
  let start: Date

  public init(since start: Date) {
    self.start = start
  }

  public var body: some View {
    TimelineView(.periodic(from: start, by: 1)) { context in
      Text(Self.text(since: start, now: context.date))
        .font(.appCaption.weight(.medium))
        .monospacedDigit()
        .foregroundStyle(.orange)
    }
  }

  static func text(since start: Date, now: Date) -> String {
    let seconds = max(0, Int(now.timeIntervalSince(start) + 0.001))
    if seconds < 60 {
      return String(localized: "Waiting \(String(seconds))s")
    }
    let minutes = seconds / 60
    let remainder = seconds % 60
    return String(localized: "Waiting \(String(minutes))m \(String(remainder))s")
  }
}
