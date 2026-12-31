import MotionUI
import ProxyEngine
import SwiftUI

@MainActor
@Observable
final class ChatFlight {
  nonisolated static let space = "chatPane"
  private static let patience: Duration = .milliseconds(500)

  private(set) var question: TrafficChat.Message?
  private(set) var end: CGRect?
  private(set) var start: CGRect = .zero

  @ObservationIgnored var field: CGRect = .zero
  @ObservationIgnored private var begun: ContinuousClock.Instant = .now

  func begin(_ question: TrafficChat.Message, at time: ContinuousClock.Instant = .now) {
    begun = time
    start = field
    end = nil
    self.question = question
  }

  func bubbleMoved(_ message: UUID, to place: CGRect, at time: ContinuousClock.Instant = .now) {
    guard question?.id == message, end != place else { return }
    guard end != nil || begun.duration(to: time) < Self.patience else {
      land()
      return
    }
    end = place
  }

  func land(_ message: UUID? = nil) {
    guard question != nil, message == nil || question?.id == message else { return }
    question = nil
    end = nil
  }
}

struct ChatFlightView: View {
  let flight: ChatFlight

  var body: some View {
    if let question = flight.question, let end = flight.end {
      Copy(question: question, start: flight.start, end: end) { flight.land(question.id) }
        .id(question.id)
    }
  }

  private struct Copy: View {
    let question: TrafficChat.Message
    let start: CGRect
    let end: CGRect
    let landed: () -> Void
    @State private var progress = 0.0

    var body: some View {
      ChatQuestionBubble(message: question)
        .frame(width: end.width, height: end.height)
        .modifier(ChatFlightPath(progress: progress, start: start, end: end))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
          withAnimation(.lensSmooth, completionCriteria: .removed) { progress = 1 } completion: { landed() }
        }
    }
  }
}

private struct ChatFlightPath: ViewModifier, Animatable {
  var progress: Double
  let start: CGRect
  let end: CGRect

  nonisolated var animatableData: Double {
    get { progress }
    set { progress = newValue }
  }

  func body(content: Content) -> some View {
    let first = CGPoint(
      x: start.minX - ChatQuestionBubble.padding.width,
      y: start.minY - ChatQuestionBubble.padding.height,
    )
    content
      .environment(\.chatBubbleOpacity, min(progress * 3, 1))
      .offset(x: first.x + (end.minX - first.x) * progress, y: first.y + (end.minY - first.y) * progress)
  }
}

extension EnvironmentValues {
  @Entry var chatBubbleOpacity: Double = 1
}

struct ChatQuestionBubble: View {
  static let padding: CGSize = .init(width: 14, height: 10)

  let message: TrafficChat.Message
  @Environment(AppState.self) private var appState
  @Environment(\.chatBubbleOpacity) private var opacity

  var body: some View {
    VStack(alignment: .trailing, spacing: 6) {
      if let row = message.reference {
        Button {
          AppTelemetry.track(.referenceOpened)
          appState.showInTraffic(row.id)
        } label: {
          ChatAttachmentLabel(row: row)
        }
        .buttonStyle(.plain)
        .disabled(appState.trafficMirror.transaction(byId: row.id) == nil)
      }
      Text(verbatim: message.text).textSelection(.enabled)
    }
    .padding(.horizontal, Self.padding.width).padding(.vertical, Self.padding.height)
    .background(
      .primary.opacity(0.07 * opacity),
      in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 5, topTrailingRadius: 16),
    )
  }
}
