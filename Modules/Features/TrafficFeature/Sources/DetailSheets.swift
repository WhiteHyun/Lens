import ComposableArchitecture
import SwiftUI

public struct DetailSheets {
  var ruleDraft: TransactionRuleDraft?
  var variable: StoreOf<SaveTrafficVariable>?

  var isOpen: Bool {
    ruleDraft != nil || variable != nil
  }

  public init() {
  }
}

extension View {
  public func detailSheets(_ sheets: Binding<DetailSheets>, store: StoreOf<TrafficFeature>) -> some View {
    modifier(DetailSheetsModifier(sheets: sheets, store: store))
  }
}

private struct DetailSheetsModifier: ViewModifier {
  @Binding var sheets: DetailSheets
  let store: StoreOf<TrafficFeature>

  func body(content: Content) -> some View {
    content
      .modifier(TransactionRuleSheet(draft: $sheets.ruleDraft, access: store.access, spaceId: store.activeSpaceId))
      .modifier(SaveTrafficVariableSheet(sheet: $sheets.variable, spaceId: store.activeSpaceId))
  }
}
