#if DEBUG
import ComposableArchitecture
import LensFoundation
import MapLocalEditorFeature
import ProxyEngine
import SwiftUI

enum MapLocalEditorPreviewFixtures {
  static let trafficPrefill: MapLocalRule = .init(
    name: "GET /orders/23832",
    matchPattern: "https://api.example.com/orders/*",
    matchMethod: "GET",
    responseSource: .inlineBody,
    responseBody: """
      {
        "success": true,
        "orderId": 23832,
        "message": "Order completed successfully"
      }
      """,
    responseContentType: "application/json",
    statusCode: 200,
  )

  @MainActor
  static func editor(_ mode: MapLocalEditorMode) -> some View {
    ScrollView {
      MapLocalEditorView(
        store: Store(initialState: MapLocalEditorFeature.State(mode: mode, spaceId: Space.defaultID, id: UUID())) {
          MapLocalEditorFeature()
        }
      )
      .padding(24)
    }
  }

  static let missingFile: MapLocalRule = .init(
    name: "Checkout offline fallback",
    matchPattern: "*checkout.lens.dev/api/summary*",
    matchMethod: "GET",
    responseSource: .localFile,
    localPath: "/Fixtures/checkout-summary.json",
    statusCode: 200,
  )
}

struct MapLocalEditorDemoView: View {
  @State private var trafficStore: TrafficStore = .init()

  var body: some View {
    MapLocalEditorPreviewFixtures.editor(.create(prefill: MapLocalEditorPreviewFixtures.trafficPrefill))
      .environment(trafficStore)
  }
}

#Preview("Map Local Editor · Wide") {
  MapLocalEditorPreviewFixtures.editor(.create(prefill: MapLocalEditorPreviewFixtures.trafficPrefill))
    .environment(TrafficStore())
    .frame(width: 1120, height: 760)
}

#Preview("Map Local Editor · Compact Dark") {
  MapLocalEditorPreviewFixtures.editor(.edit(MapLocalEditorPreviewFixtures.missingFile))
    .environment(TrafficStore())
    .tint(.orange)
    .preferredColorScheme(.dark)
    .frame(width: 720, height: 860)
}
#endif
