import ProxyEngine
import SwiftUI

public struct TransactionSideBySidePane<Response: View>: View {
  let transaction: HttpTransaction
  @Binding var sections: DetailSections
  let response: Response

  public init(
    transaction: HttpTransaction,
    sections: Binding<DetailSections>,
    @ViewBuilder response: () -> Response,
  ) {
    self.transaction = transaction
    _sections = sections
    self.response = response()
  }

  public var body: some View {
    SideBySideHalves(
      shareKey: "detailRequestShare",
      initialShare: SideBySideGeometry.standardShare,
      identifier: "sideBySide",
    ) {
      RequestPane(transaction: transaction, sections: $sections, compact: true)
    } response: {
      response
    }
  }
}

extension TransactionSideBySidePane where Response == ResponsePane {
  public init(transaction: HttpTransaction, sections: Binding<DetailSections>) {
    self.init(transaction: transaction, sections: sections) {
      ResponsePane(transaction: transaction, sections: sections, compact: true)
    }
  }
}
