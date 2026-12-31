import DockUI
import SwiftUI

public struct SideBySideHalves<Request: View, Response: View>: View {
  let identifier: String
  let request: Request
  let response: Response
  @AppStorage private var requestShare: Double
  @State private var draggedWidth: CGFloat?
  @Environment(\.isPaneResizing) private var isPaneResizing
  @Environment(\.detailKeyWidth) private var keyWidth

  public init(
    shareKey: String,
    initialShare: Double,
    identifier: String,
    @ViewBuilder request: () -> Request,
    @ViewBuilder response: () -> Response,
  ) {
    _requestShare = AppStorage(wrappedValue: initialShare, shareKey)
    self.identifier = identifier
    self.request = request()
    self.response = response()
  }

  public var body: some View {
    GeometryReader { geometry in
      let width = geometry.size.width
      let requestWidth = draggedWidth ?? SideBySideGeometry.requestWidth(share: requestShare, in: width)
      let responseWidth = width - SideBySideGeometry.lineWidth - requestWidth
      HStack(alignment: .top, spacing: 0) {
        request
          .environment(\.detailKeyWidth, min(keyWidth, SideBySideGeometry.keyWidth(in: requestWidth)))
          .frame(width: requestWidth)
          .frame(maxHeight: .infinity)
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("\(identifier)RequestPane")

        Color.clear
          .frame(width: SideBySideGeometry.lineWidth)

        response
          .environment(\.detailKeyWidth, min(keyWidth, SideBySideGeometry.keyWidth(in: responseWidth)))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("\(identifier)ResponsePane")
      }
      .environment(\.isPaneResizing, isPaneResizing || draggedWidth != nil)
      .overlay(alignment: .leading) {
        PaneEdge(
          .trailing,
          mark: .line,
          length: requestWidth,
          range: SideBySideGeometry.range(in: width),
          standard: SideBySideGeometry.requestWidth(share: SideBySideGeometry.standardShare, in: width),
          label: "Resize request and response",
          identifier: "\(identifier)Edge",
        ) { edgeChanged($0, in: width) }
          .frame(width: Self.edgeWidth)
          .offset(x: requestWidth + (SideBySideGeometry.lineWidth - Self.edgeWidth) / 2)
      }
    }
  }

  private static var edgeWidth: CGFloat {
    9
  }

  private func edgeChanged(_ change: PaneEdge.Change, in width: CGFloat) {
    switch change {
    case let .resized(requestWidth):
      draggedWidth = requestWidth

    case .ended:
      if let draggedWidth {
        requestShare = SideBySideGeometry.share(ofRequest: draggedWidth, in: width)
      }
      draggedWidth = nil

    case .standard:
      requestShare = SideBySideGeometry.standardShare
      draggedWidth = nil

    case .cancelled, .closed:
      draggedWidth = nil
    }
  }
}
