import LensFoundation
import TabStripUI

public enum CollectionDetailTab: CaseIterable, Hashable, Sendable {
  case auth
  case headers
  case refresh
}

extension CollectionsFeature.State {
  func badge(of tab: CollectionDetailTab) -> LensTabBadge? {
    switch tab {
    case .auth: authDraft.kind == .inherit ? nil : .dot
    case .headers: headerList.isEmpty ? nil : .count(headerList.count)
    case .refresh: refreshPick == nil ? nil : .dot
    }
  }
}
