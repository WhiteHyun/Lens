import DesignTokens
import LensFoundation
import ProxyEngine
import SwiftUI

enum TrafficHighlight {
  static func changes(_ requests: [HttpTransaction], to color: HighlightColor?) -> [HttpTransaction] {
    let others = requests.filter { $0.highlightColor != color }
    return others.isEmpty && color != nil ? requests : others
  }
}

struct TrafficHighlightMenu: View {
  let transactions: [HttpTransaction]
  @Environment(\.coreClient) private var core

  var body: some View {
    if transactions.count > 1 {
      Menu("Highlight \(transactions.count.formatted()) Requests") {
        items(checked: nil)
        Button("Remove Highlight") { highlight(nil) }
      }
    } else if let transaction = transactions.first {
      Menu("Highlight") {
        items(checked: transaction.highlightColor)
        Button("Remove Highlight") { highlight(nil) }
          .disabled(transaction.highlightColor == nil)
      }
    }
  }

  @ViewBuilder
  private func items(checked: HighlightColor?) -> some View {
    ForEach(HighlightColor.allCases, id: \.self) { color in
      Button {
        highlight(color)
      } label: {
        HStack {
          if checked == color {
            Image(systemName: "checkmark")
          }
          Text(color.highlightLabel)
        }
      }
    }
    Divider()
  }

  private func highlight(_ color: HighlightColor?) {
    for request in TrafficHighlight.changes(transactions, to: color) {
      core.setHighlightColor(color, forTransaction: request.id)
    }
  }
}
