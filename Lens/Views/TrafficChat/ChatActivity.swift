import DesignTokens
import MotionUI
import SwiftUI

enum ChatStep: Hashable {
  case reading(Int?)
  case searching
  case writing
  case running

  var symbol: String {
    switch self {
    case .reading: "waveform.path.ecg"
    case .searching: "magnifyingglass"
    case .writing: "text.alignleft"
    case .running: "slider.horizontal.3"
    }
  }

  var title: LocalizedStringKey {
    switch self {
    case .reading(nil): "Reading the capture…"
    case let .reading(number?): "Reading #\(number)…"
    case .searching: "Searching the capture…"
    case .writing: "Writing the answer…"
    case .running: "Running MCP action…"
    }
  }

  var pastTitle: LocalizedStringKey {
    switch self {
    case .reading(nil): "Read the capture"
    case let .reading(number?): "Read #\(number)"
    case .searching: "Searched the capture"
    case .writing: "Wrote the answer"
    case .running: "Ran the MCP action"
    }
  }
}

struct ChatWork: Equatable {
  let steps: [ChatStep]
  let time: Duration

  init?(steps: [ChatStep], time: Duration) {
    guard time >= .seconds(1), !steps.isEmpty else { return nil }
    self.steps = steps
    self.time = time
  }
}

struct ChatActivity: View {
  let step: ChatStep?
  private static let delay: Duration = .milliseconds(250)
  private static let shortestStep: Duration = .milliseconds(500)

  @State private var isShown = false
  @State private var named: ChatStep?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 12) {
      ChatMark(running: true)
        .opacity(isShown ? 1 : 0)
      ZStack {
        if let named {
          HStack(spacing: 6) {
            Image(systemName: named.symbol).foregroundStyle(.secondary)
            ChatShimmer(text: named.title)
          }
          .font(.appBody)
          .id(named)
          .transition(.blurReplace)
        } else {
          ChatDots().transition(.blurReplace)
        }
      }
      .padding(.horizontal, 12)
      .frame(height: 28)
      .background(.primary.opacity(0.055))
      .clipShape(Capsule())
      .scaleEffect(isShown || reduceMotion ? 1 : 0.6, anchor: .leading)
      .opacity(isShown ? 1 : 0)
    }
    .ambientMotionFollowsWindow()
    .task { await appeared() }
    .task(id: step) { await stepChanged() }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(step.map { Text($0.title) } ?? Text("Analyzing on this Mac…"))
    .accessibilityIdentifier("chatActivity")
  }

  private func appeared() async {
    try? await Task.sleep(for: Self.delay)
    guard !Task.isCancelled else { return }
    withAnimation(.lensPop.unlessReduced(reduceMotion)) { isShown = true }
  }

  private func stepChanged() async {
    try? await Task.sleep(for: Self.shortestStep)
    guard !Task.isCancelled else { return }
    withAnimation(.lensSmooth.unlessReduced(reduceMotion)) { named = step }
  }
}

private struct ChatDots: View {
  @Environment(\.ambientMotion) private var ambientMotion
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !ambientMotion.isRunning)) { context in
      let time = ambientMotion.time(at: context.date)
      HStack(spacing: 4) {
        ForEach(0 ..< 3, id: \.self) { index in
          Circle()
            .fill(.secondary)
            .frame(width: 5, height: 5)
            .opacity(reduceMotion ? 0.7 : 0.35 + 0.65 * wave(at: time - Double(index) * 0.16))
        }
      }
    }
  }

  private func wave(at time: TimeInterval) -> Double {
    let phase = (time / 1.1).truncatingRemainder(dividingBy: 1)
    let positive = phase < 0 ? phase + 1 : phase
    return positive < 0.5 ? sin(positive * 2 * .pi) : 0
  }
}

private struct ChatShimmer: View {
  let text: LocalizedStringKey
  @Environment(\.ambientMotion) private var ambientMotion
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !ambientMotion.isRunning)) { context in
      Text(text)
        .foregroundStyle(reduceMotion
          ? AnyShapeStyle(.secondary)
          : AnyShapeStyle(light(at: ambientMotion.time(at: context.date))))
    }
  }

  private func light(at time: TimeInterval) -> LinearGradient {
    let place = (time / 1.8).truncatingRemainder(dividingBy: 1) * 2 - 0.5
    return LinearGradient(
      colors: [.primary.opacity(0.55), .primary, .primary.opacity(0.55)],
      startPoint: UnitPoint(x: place - 0.35, y: 0.5),
      endPoint: UnitPoint(x: place + 0.35, y: 0.5),
    )
  }
}

struct ChatWorkLine: View {
  let work: ChatWork
  let willResize: () -> Void
  let resized: () -> Void
  @State private var isOpen = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button(action: lineTapped) {
        HStack(spacing: 4) {
          Text("Worked for \(work.time.formatted(.units(allowed: [.minutes, .seconds], width: .narrow)))")
          Image(systemName: "chevron.right")
            .font(.appBadge)
            .rotationEffect(.degrees(isOpen ? 90 : 0))
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("chatWork")
      if isOpen {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(work.steps, id: \.self) { step in
            Label { Text(step.pastTitle) } icon: { Image(systemName: step.symbol).frame(width: 16) }
          }
        }
        .transition(.opacity)
      }
    }
    .font(.appBody)
    .foregroundStyle(.secondary)
  }

  private func lineTapped() {
    withAnimation(.lensToggle.unlessReduced(reduceMotion)) {
      willResize()
      isOpen.toggle()
    } completion: {
      resized()
    }
  }
}
