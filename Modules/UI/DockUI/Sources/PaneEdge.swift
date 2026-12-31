import DesignTokens
import MotionUI
import SwiftUI

extension EnvironmentValues {
  @Entry public var isPaneResizing: Bool = false
}

public struct PaneEdge: View {
  public enum Mark {
    case grabber
    case line
  }

  public enum Change: Equatable {
    case resized(CGFloat)
    case closed
    case ended
    case cancelled
    case standard
  }

  let side: Edge
  let mark: Mark
  let length: CGFloat
  let range: PaneRange
  let standard: CGFloat
  let canClose: Bool
  let isClosed: Bool
  let label: LocalizedStringKey
  let identifier: String
  let changed: (Change) -> Void

  @State private var drag: Drag?
  @State private var glide: PaneGlide = .init()
  @State private var isHovered = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let step: CGFloat = 40

  public init(
    _ side: Edge,
    mark: Mark,
    length: CGFloat,
    range: PaneRange,
    standard: CGFloat,
    canClose: Bool = false,
    isClosed: Bool = false,
    label: LocalizedStringKey,
    identifier: String,
    changed: @escaping (Change) -> Void,
  ) {
    self.side = side
    self.mark = mark
    self.length = length
    self.range = range
    self.standard = standard
    self.canClose = canClose
    self.isClosed = isClosed
    self.label = label
    self.identifier = identifier
    self.changed = changed
  }

  public var body: some View {
    PaneEdgeMark(mark: mark, isLevel: isLevel, isStrong: !isClosed && (isHovered || drag != nil))
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .overlay { PaneEdgeGrip(isLevel: isLevel, glide: glide, happened: handMoved) }
      .pointerStyle(isLevel ? .rowResize : .columnResize)
      .onHover { isHovered = $0 }
      .allowsHitTesting(canMove && !isClosed)
      .modifier(PaneEdgeAccessibility(
        label: label,
        length: length,
        identifier: identifier,
        isHidden: isClosed || !canMove,
        stepped: stepped,
        standardChosen: standardChosen,
      ))
      .onChange(of: isClosed) { _, isClosed in
        if isClosed, drag == nil {
          giveUpGlide()
        }
      }
      .onDisappear { disappeared() }
  }

  private var canMove: Bool {
    canClose || hasRoom
  }

  private var hasRoom: Bool {
    range.limit > range.minimum
  }

  private var isLevel: Bool {
    side == .top || side == .bottom
  }

  private struct Drag {
    let start: CGFloat
    let slack: CGFloat
    var isShut = false
  }

  private func handMoved(_ event: PaneEdgeGrip.Event) {
    switch event {
    case let .dragged(distance): dragged(by: distance)
    case .letGo: letGo()
    case .takenBack: takenBack()
    case .doubleClicked: go(to: range.fitted(standard), then: .standard)
    }
  }

  private func dragged(by distance: CGFloat) {
    let drag = drag ?? dragBegan(at: distance)
    let length = range.dragged(from: drag.start, by: growth(for: distance - drag.slack))
    self.drag?.isShut = canClose && length == nil
    guard let length else {
      changed(canClose ? .closed : .resized(range.minimum))
      return
    }
    changed(.resized(length))
  }

  private func dragBegan(at distance: CGFloat) -> Drag {
    let isCaught = glide.isUnderWay
    if isCaught {
      glide.stop()
      changed(.ended)
    }
    let drag = Drag(start: length, slack: isCaught ? distance : 0)
    self.drag = drag
    return drag
  }

  private func growth(for distance: CGFloat) -> CGFloat {
    side == .top || side == .trailing ? distance : -distance
  }

  private func letGo() {
    if let drag {
      self.drag = nil
      changed(drag.isShut ? .ended : rested)
    }
  }

  private var rested: Change {
    hasRoom ? .ended : .cancelled
  }

  private func takenBack() {
    if let drag {
      self.drag = nil
      go(to: drag.start, then: .cancelled)
    }
  }

  private func disappeared() {
    if drag != nil {
      drag = nil
      changed(.cancelled)
    }
    giveUpGlide()
    isHovered = false
  }

  private func go(to end: CGFloat, then last: Change) {
    glide.go(
      from: length,
      to: end,
      reduceMotion: reduceMotion,
      moved: { changed(.resized($0)) },
      arrived: { changed(last) },
    )
  }

  private func giveUpGlide() {
    if glide.isUnderWay {
      glide.stop()
      changed(.cancelled)
    }
  }

  private func stepped(_ direction: AccessibilityAdjustmentDirection) {
    settle(at: length + (direction == .increment ? Self.step : -Self.step), then: rested)
  }

  private func standardChosen() {
    settle(at: standard, then: .standard)
  }

  private func settle(at length: CGFloat, then last: Change) {
    glide.stop()
    changed(.resized(range.fitted(length)))
    changed(last)
  }
}

private struct PaneEdgeMark: View {
  let mark: PaneEdge.Mark
  let isLevel: Bool
  let isStrong: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    switch mark {
    case .grabber:
      Capsule()
        .fill(Color.lensFillNeutral)
        .frame(width: isLevel ? 24 : 2, height: isLevel ? 2 : 24)
        .animation(.lensHover.unlessReduced(reduceMotion)) { $0.opacity(isStrong ? 1 : 0.6) }

    case .line:
      ZStack {
        Rectangle()
          .fill(Color(nsColor: .separatorColor))
        Rectangle()
          .fill(Color.lensFillNeutral)
          .animation(.lensHover.unlessReduced(reduceMotion)) { $0.opacity(isStrong ? 1 : 0) }
      }
      .frame(width: isLevel ? nil : 1, height: isLevel ? 1 : nil)
    }
  }
}

private struct PaneEdgeAccessibility: ViewModifier {
  let label: LocalizedStringKey
  let length: CGFloat
  let identifier: String
  let isHidden: Bool
  let stepped: (AccessibilityAdjustmentDirection) -> Void
  let standardChosen: () -> Void

  func body(content: Content) -> some View {
    content
      .accessibilityElement()
      .accessibilityLabel(label)
      .accessibilityValue(Text(verbatim: "\(Int(length))"))
      .accessibilityAdjustableAction(stepped)
      .accessibilityAction(named: "Standard Size", standardChosen)
      .accessibilityHidden(isHidden)
      .accessibilityIdentifier(identifier)
  }
}

#if DEBUG
#Preview {
  @Previewable @State var height: CGFloat = 200

  VStack(spacing: 0) {
    Color.lensBackgroundLower
    PaneEdge(
      .top,
      mark: .grabber,
      length: height,
      range: PaneRange(minimum: 80, limit: 260),
      standard: 160,
      label: "Resize detail dock",
      identifier: "preview",
    ) { change in
      if case let .resized(length) = change {
        height = length
      }
    }
    .frame(height: 10)
    Color.lensBackgroundFloated
      .frame(height: height)
  }
  .frame(width: 480, height: 400)
}
#endif
