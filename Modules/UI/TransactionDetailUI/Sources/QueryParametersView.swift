import SwiftUI

struct QueryParametersView: View {
  let queryItems: [URLQueryItem]

  var body: some View {
    Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
      ForEach(Array(queryItems.enumerated()), id: \.offset) { _, item in
        GridRow {
          Text(item.name)
            .font(.system(.body, design: .monospaced))
            .fontWeight(.bold)
            .textSelection(.enabled)
            .gridColumnAlignment(.trailing)

          if let value = item.value {
            Text(value)
              .font(.system(.body, design: .monospaced))
              .textSelection(.enabled)
              .gridColumnAlignment(.leading)
          } else {
            Text("—")
              .font(.system(.body, design: .monospaced))
              .foregroundStyle(.secondary)
              .gridColumnAlignment(.leading)
          }
        }
      }
    }
  }
}
