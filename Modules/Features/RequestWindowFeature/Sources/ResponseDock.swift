import ButtonsUI
import DesignTokens
import DockUI
import SwiftUI

extension EnvironmentValues {
  @Entry public var closeResponseDock: (() -> Void)?
  @Entry public var showsResponseSummary: Bool = false
  @Entry public var showSaveFromResponse: () -> Void = {
  }
}

struct ResponseDock: ViewModifier {
  let isDocked: Bool
  let isOpen: Bool
  let hugsContent: Bool
  let availableHeight: CGFloat
  @Binding var fraction: Double
  let close: () -> Void
  let reopen: () -> Void

  @State private var liveHeight: CGFloat?
  @State private var isDraggedShut = false
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static var edgeHeight: CGFloat {
    10
  }

  private static var standardFraction: CGFloat {
    0.5
  }

  private static var inset: CGFloat {
    8
  }

  private static var minHeight: CGFloat {
    160
  }

  private static var minRequestHeight: CGFloat {
    140
  }

  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous)
  }

  func body(content: Content) -> some View {
    let range = DockGeometry.range(in: availableHeight, minDock: Self.minHeight, minPage: Self.minRequestHeight)
    let openHeight = liveHeight ?? range.fitted(availableHeight * CGFloat(fraction))
    let height = dockHeight(open: openHeight)
    let isClosed = isDocked && !isOpen
    let hasEdge = isDocked && !hugsContent
    VStack(spacing: 0) {
      content
        .environment(\.closeResponseDock, isDocked ? close : nil)
        .padding(.top, hasEdge ? Self.edgeHeight : 0)
    }
    .frame(maxHeight: isDocked ? nil : .infinity, alignment: .top)
    .background(Color.lensBackgroundFloated, in: shape)
    .overlay {
      shape.strokeBorder(LensInk.color(0.12, scheme: colorScheme), lineWidth: 1)
        .allowsHitTesting(false)
    }
    .clipShape(shape)
    .padding([.horizontal, .bottom], Self.inset)
    .fixedSize(horizontal: false, vertical: isDocked && hugsContent)
    .frame(maxWidth: .infinity, minHeight: height, maxHeight: height ?? (isDocked ? nil : .infinity), alignment: .top)
    .clipped()
    .opacity(isClosed ? 0 : 1)
    .allowsHitTesting(!isClosed)
    .disabled(isClosed)
    .accessibilityHidden(isClosed)
    .overlay(alignment: .top) {
      if hasEdge {
        PaneEdge(
          .top,
          mark: .grabber,
          length: openHeight,
          range: range,
          standard: DockGeometry.standardHeight(
            from: openHeight,
            in: availableHeight,
            range: range,
            standard: Self.standardFraction,
          ),
          canClose: true,
          isClosed: isClosed,
          label: "Resize response",
          identifier: "responseDockEdge",
        ) { edgeChanged($0, range: range) }
          .frame(height: Self.edgeHeight)
          .opacity(isClosed ? 0 : 1)
      }
    }
    .animation(reduceMotion ? nil : DockMotion.spring, value: hugsContent)
    .onExitCommand(perform: isDocked && isOpen ? close : nil)
  }

  private func dockHeight(open height: CGFloat) -> CGFloat? {
    guard isDocked else { return nil }
    guard isOpen else { return 0 }
    return hugsContent ? nil : height
  }

  private func edgeChanged(_ change: PaneEdge.Change, range: PaneRange) {
    switch change {
    case let .resized(height):
      if isDraggedShut {
        isDraggedShut = false
        reopen()
      }
      liveHeight = height

    case .closed:
      guard !isDraggedShut else { return }
      isDraggedShut = true
      close()

    case .ended:
      if !isDraggedShut, let liveHeight, availableHeight > 0 {
        fraction = Double(liveHeight / availableHeight)
      }
      edgeLetGo()

    case .cancelled:
      edgeLetGo()

    case .standard:
      if let liveHeight {
        fraction = Double(DockGeometry.standardFraction(
          at: liveHeight,
          in: availableHeight,
          range: range,
          standard: Self.standardFraction,
        ))
      }
      edgeLetGo()
    }
  }

  private func edgeLetGo() {
    liveHeight = nil
    isDraggedShut = false
  }
}
