import ButtonsUI
import DesignTokens
import MethodBadgeUI
import MotionUI
import OnboardingIntroUI
import ProxyEngine
import SwiftUI
import TooltipUI

struct ChatMark: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var arrived = false
  var height: CGFloat = 22
  var running = false
  var enter = false

  var body: some View {
    let size = CGSize(width: height * LensMark.aspectRatio, height: height)
    let paths = LensMark.panes(in: size)
    ZStack {
      ForEach(paths.indices, id: \.self) { index in
        let direction: CGFloat = index == 0 ? -1 : 1
        let portion = !reduceMotion && !running && !arrived && enter ? 1.0 : 0.0
        paths[index]
          .fill(Color(red: 119 / 255, green: 125 / 255, blue: 1))
          .rotationEffect(.degrees(-12 * portion))
          .offset(x: direction * height * 0.12 * portion, y: direction * height * 0.08 * portion)
          .opacity(1 - 0.32 * portion)
          .modifier(ChatMarkPulse(running: running && !reduceMotion, index: index, height: height))
      }
    }
    .frame(width: size.width, height: size.height)
    .shadow(color: .indigo.opacity(running ? 0.22 : 0), radius: height * 0.28)
    .accessibilityHidden(true)
    .onAppear {
      guard enter, !reduceMotion else { return }
      withAnimation(.lensSmooth) { arrived = true }
    }
  }
}

private struct ChatMarkPulse: ViewModifier {
  let running: Bool
  let index: Int
  let height: CGFloat

  func body(content: Content) -> some View {
    if running {
      content.keyframeAnimator(initialValue: CGFloat.zero, repeating: true) { view, value in
        let sign: CGFloat = index == 0 ? -1 : 1
        view
          .rotationEffect(.degrees(-12 * value))
          .offset(x: sign * height * 0.12 * value, y: sign * height * 0.08 * value)
          .opacity(1 - 0.3 * value)
      } keyframes: { _ in
        CubicKeyframe(1, duration: index == 0 ? 0.38 : 0.5)
        CubicKeyframe(0, duration: index == 0 ? 0.62 : 0.5)
      }
    } else {
      content
    }
  }
}

struct ChatGrip: View {
  @Environment(AppState.self) private var appState
  @Environment(\.chatPaneHold) private var hold

  var body: some View {
    Button { appState.trafficChat.swapPanes() } label: {
      VStack(spacing: 2) {
        ForEach(0 ..< 3, id: \.self) { _ in
          HStack(spacing: 2) {
            Circle().frame(width: 2.5, height: 2.5)
            Circle().frame(width: 2.5, height: 2.5)
          }
        }
      }
      .foregroundStyle(.secondary)
      .frame(width: 20, height: 28)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .overlay {
      if let hold {
        ChatPaneGripArea(hold: hold) { appState.trafficChat.swapPanes() }
      }
    }
    .hoverHighlight()
    .pointerStyle(hold?.motion.held == nil ? .grabIdle : .grabActive)
    .lensTooltip("Swap panes")
    .accessibilityLabel("Swap panes")
  }
}

struct ChatAttachmentLabel: View {
  let row: ChatAttachment

  var body: some View {
    HStack(spacing: 6) {
      Label("#\(row.number)", systemImage: "paperclip")
      MethodBadge(method: row.method)
      Text(verbatim: row.url.path(percentEncoded: true)).lineLimit(1).truncationMode(.middle)
    }
    .font(.appMonoSmall).foregroundStyle(.secondary)
  }
}

struct ChatRoute: View {
  let target: ChatAttachment
  var includeNumber = true
  var selected = false

  var body: some View {
    HStack(spacing: 8) {
      if includeNumber {
        Text(verbatim: "#\(target.number)").font(.appMonoSmall).foregroundStyle(.secondary)
      }
      MethodBadge(method: target.method)
      Text(verbatim: includeNumber ? target.url.path(percentEncoded: true) : target.route)
        .lineLimit(1)
        .truncationMode(.middle)
        .font(.appMono)
        .frame(maxWidth: .infinity, alignment: .leading)
      if !includeNumber {
        Image(systemName: "arrow.right").font(.appCaption)
      }
      StatusBadge(statusCode: target.status)
      if includeNumber, let duration = target.duration, duration.isFinite, duration >= 0 {
        Text(verbatim: Duration.seconds(duration).formatted(.units(
          allowed: [.seconds, .milliseconds],
          width: .abbreviated,
          maximumUnitCount: 1,
        )))
        .font(.appMonoSmall)
        .foregroundStyle(.secondary)
      }
      Image(systemName: includeNumber ? "arrow.up.right" : "chevron.right")
        .font(.appCaption).foregroundStyle(.secondary)
    }
    .padding(.horizontal, 10)
    .frame(height: 36)
    .background(selected ? Color.accentColor.opacity(0.12) : .primary.opacity(0.045))
    .overlay(alignment: .leading) {
      if selected {
        Rectangle().fill(.tint).frame(width: 2)
      }
    }
    .contentShape(Rectangle())
    .hoverHighlight()
  }
}

struct ChatEvidence: View {
  @Environment(AppState.self) private var appState
  let evidence: ChatMeasurements
  var attach: (ChatAttachment) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let source = evidence.source {
        Text(verbatim: evidence.counts)
          .font(.appBody.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
          .lensTooltip(verbatim: source)
      }
      if !evidence.references.isEmpty {
        if evidence.showsRecentErrors {
          Text("Recent errors").font(.appCaption).foregroundStyle(.secondary)
        }
        VStack(spacing: 1) {
          ForEach(evidence.references, id: \.id) { row in
            Button {
              AppTelemetry.track(.referenceOpened)
              appState.showInTraffic(row.id)
            } label: {
              ChatRoute(target: row, selected: appState.selectedTransaction?.id == row.id)
            }
            .buttonStyle(.plain)
            .disabled(appState.trafficMirror.transaction(byId: row.id) == nil)
            .contextMenu {
              Button("Attach request") { attach(row) }
            }
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.08)))
      }
    }
  }
}

struct ChatFindingsView: View {
  @Environment(AppState.self) private var appState
  let findings: ChatFindings
  var attach: (ChatAttachment) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Searched bodies, hosts and paths for: \(findings.search.labels.joined(separator: ", "))")
        .font(.appCaption).foregroundStyle(.secondary).textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
      if !findings.matches.isEmpty {
        VStack(spacing: 1) {
          ForEach(findings.matches, content: row)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.08)))
      }
      if findings.count > findings.matches.count {
        Text("Showing the latest \(findings.matches.count).").font(.appCaption).foregroundStyle(.secondary)
      }
      if findings.unchecked > 0 {
        Text(findings.unchecked == 1 ? "1 request not checked" : "\(findings.unchecked.formatted()) requests not checked")
          .font(.appCaption).foregroundStyle(.secondary)
      }
    }
  }

  private func row(_ match: ChatFindings.Match) -> some View {
    let captured = appState.trafficMirror.transaction(byId: match.id)
    return Button {
      AppTelemetry.track(.referenceOpened)
      appState.showInTraffic(match.id)
    } label: {
      VStack(spacing: 0) {
        ChatRoute(target: match.request, selected: appState.selectedTransaction?.id == match.id)
        if !match.body.excerpts.isEmpty || !match.missing.isEmpty {
          details(match)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.025))
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(captured == nil)
    .contextMenu {
      Button("Attach request") { attach(match.request) }
        .disabled(captured?.connectionState != .completed)
    }
    .accessibilityIdentifier("chatFinding")
  }

  private func details(_ match: ChatFindings.Match) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(Array(match.body.excerpts.enumerated()), id: \.offset) { _, excerpt in
        Text(excerpt.attributed).font(.appMonoSmall).foregroundStyle(.secondary).lineLimit(3)
      }
      Group {
        if !match.body.occurrences.isEmpty {
          Text("Matches in this body: \(match.body.occurrences.map(\.summary).joined(separator: ", "))")
        }
        if !match.missing.isEmpty {
          Text("Not in this request: \(match.missing.joined(separator: ", "))")
        }
      }
      .font(.appCaption).foregroundStyle(.secondary)
    }
    .multilineTextAlignment(.leading)
  }
}

extension ChatBodyMatches.Occurrence {
  var summary: String {
    "\(label) × \(count)\(isTruncated ? "+" : "")"
  }
}

extension ChatExcerpt {
  fileprivate var attributed: AttributedString {
    segments.reduce(into: AttributedString()) { result, segment in
      var part = AttributedString(segment.text)
      if segment.isMatch {
        part.foregroundColor = .primary
        part.inlinePresentationIntent = .stronglyEmphasized
      }
      result += part
    }
  }
}
