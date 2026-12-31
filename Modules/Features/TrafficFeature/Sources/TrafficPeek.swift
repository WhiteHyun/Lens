import ButtonsUI
import DesignTokens
import LensFoundation
import MethodBadgeUI
import MotionUI
import ProxyEngine
import SwiftUI
import TooltipUI
import TransactionDetailUI
import WorkspaceChromeUI

@MainActor
@Observable
final class TrafficPeek {
  struct Item: Identifiable {
    let id: UUID = .init()
    let transaction: HttpTransaction
    let point: CGPoint?
  }

  private(set) var item: Item?
  private(set) var closing = false

  func present(_ transaction: HttpTransaction, at point: CGPoint?) {
    guard item == nil else { return }
    item = Item(transaction: transaction, point: point)
  }

  func dismiss() {
    if item != nil {
      closing = true
    }
  }

  func clear() {
    item = nil
    closing = false
  }

  func didClose(_ id: UUID) {
    guard item?.id == id else { return }
    clear()
  }

  func reconcile(with rows: [HttpTransaction]) {
    guard let item, !rows.contains(where: { $0 === item.transaction }) else { return }
    clear()
  }
}

struct TrafficPeekOverlay: View {
  @Environment(\.recordFeatureUse) private var recordFeatureUse
  let peek: TrafficPeek
  let item: TrafficPeek.Item
  var comparison: AnyView?
  @State private var comparing = false
  @State private var sections: DetailSections = .init()

  private var showsComparison: Bool {
    comparing && comparison != nil
  }

  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(TrafficTools.self) private var tools: TrafficTools?
  @Environment(BreakpointEngine.self) private var breakpointEngine: BreakpointEngine?
  @State private var expanded = false
  @State private var swipe: BackSwipe = .init()
  @State private var lastDrag: CGSize = .zero
  @FocusState private var closeFocused: Bool

  private var transaction: HttpTransaction {
    item.transaction
  }

  var body: some View {
    GeometryReader { proxy in
      let preview = PeekMotion.frame(in: proxy.size)
      let inset = showsComparison ? min(72, max(0, preview.minX - AppLayout.Padding.md)) : 0
      let frame = preview.insetBy(dx: -inset, dy: 0)
      let source = PeekMotion.fallback(at: item.point ?? CGPoint(x: frame.midX, y: frame.midY))
      let tug = reduced || !expanded ? 0 : swipe.tug
      let scale = expanded || reduced ? PeekMotion.scale(tug: tug) : min(1, source.width / frame.width)
      ZStack {
        RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg)
          .fill(.black.opacity(0.16))
          .contentShape(Rectangle())
          .onTapGesture { peek.dismiss() }
          .accessibilityHidden(true)

        inspector
          .trafficFields(tools, row: transaction)
          .environment(\.detailKeyWidth, min(200, frame.width / 6))
          .frame(width: frame.width, height: frame.height)
          .background(Color.lensBackgroundFloated)
          .frame(height: expanded || reduced ? frame.height : source.height / scale)
          .clipShape(.rect(cornerRadius: PeekMotion.radius))
          .overlay {
            RoundedRectangle(cornerRadius: PeekMotion.radius).strokeBorder(Color.lensBorderDefault, lineWidth: 0.5)
          }
          .shadow(color: .black.opacity(0.25), radius: 22, y: 14)
          .scaleEffect(scale)
          .position(
            x: expanded || reduced ? frame.midX + tug : source.midX,
            y: expanded || reduced ? frame.midY : source.midY,
          )
      }
      .opacity(expanded ? 1 : 0)
      .background { PeekBackInput(send: handle) }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("trafficPeek")
    .task {
      if !reduced {
        try? await Task.sleep(for: .milliseconds(16))
      }
      guard !Task.isCancelled, peek.item?.id == item.id, !peek.closing else { return }
      withAnimation(PeekMotion.open.unlessReduced(reduced)) { expanded = true }
      closeFocused = true
      recordFeatureUse(.peek)
    }
    .onChange(of: peek.closing, initial: true) { _, closing in
      guard closing else { return }
      withAnimation(PeekMotion.close.unlessReduced(reduced), completionCriteria: .removed) {
        expanded = false
      } completion: {
        peek.didClose(item.id)
      }
    }
  }

  private var inspector: some View {
    VStack(spacing: 0) {
      HStack(spacing: AppLayout.Padding.sm) {
        Button("Close", systemImage: "xmark") { peek.dismiss() }
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
          .keyboardShortcut(.cancelAction)
          .holdsKeyboard($closeFocused)
          .lensTooltip("Close")
          .accessibilityIdentifier("trafficPeekClose")

        HStack(spacing: AppLayout.Padding.sm) {
          MethodBadge(method: transaction.isWebSocket ? "WS" : transaction.method)
          Text(TrafficTransactionRow.pathLabel(transaction))
            .font(.appBody.weight(.semibold))
            .truncationMode(.middle)
            .accessibilityIdentifier("trafficPeekPath")
          Text(TrafficTransactionRow.hostLabel(transaction))
            .font(.appCaption)
            .foregroundStyle(.secondary)
          Spacer(minLength: 0)
          if !showsComparison, let status = RequestStatus(transaction, isPaused: breakpointEngine?.holds(transaction) == true) {
            RequestStatusPill(status: status, isCompact: true)
          }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(headerDrag)
        if comparison != nil {
          Button {
            withAnimation(.lensSnappy.unlessReduced(reduced)) {
              comparing.toggle()
              if comparing {
                recordFeatureUse(.compare)
              }
            }
          } label: {
            Text(comparing ? "Preview" : "Compare")
              .font(.appBody.weight(.medium))
              .fixedSize()
          }
          .buttonStyle(.lensQuiet)
          .accessibilityIdentifier("trafficPeekCompare")
        }
      }
      .padding(.horizontal, AppLayout.Padding.md)
      .frame(height: 44)
      Divider()
      TransactionSideBySidePane(transaction: transaction, sections: $sections) {
        if transaction.isUninspectedTunnel, transaction.connectionState != .failed {
          UninspectedConnectionNotice(host: transaction.url.host(percentEncoded: false))
        } else {
          ResponsePane(transaction: transaction, sections: $sections, compact: true)
        }
      }
      .opacity(showsComparison ? 0 : 1)
      .disabled(showsComparison)
      .accessibilityHidden(showsComparison)
      .allowsHitTesting(!showsComparison)
      .overlay {
        if showsComparison {
          comparison.transition(.opacity)
        }
      }
    }
  }

  private var headerDrag: some Gesture {
    DragGesture(minimumDistance: 2, coordinateSpace: .global)
      .onChanged { value in
        let delta = CGSize(width: value.translation.width - lastDrag.width, height: value.translation.height - lastDrag.height)
        lastDrag = value.translation
        _ = handle(.delta(delta))
      }
      .onEnded { _ in _ = handle(.end(cancelled: false)) }
  }

  private func handle(_ input: PeekBackInput.Input) -> Bool {
    guard expanded, !peek.closing else { return false }
    switch input {
    case .begin:
      swipe = BackSwipe()
      lastDrag = .zero

    case let .delta(delta):
      if swipe.move(by: delta) {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
      }

    case let .end(cancelled):
      lastDrag = .zero
      if swipe.armed, !cancelled {
        peek.dismiss()
      } else {
        withAnimation(PeekMotion.restore.unlessReduced(reduced)) { swipe = BackSwipe() }
      }
    }
    return swipe.axis == .horizontal
  }
}
