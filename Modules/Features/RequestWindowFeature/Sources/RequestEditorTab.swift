import LensDatabase
import LensFoundation
import ProxyEngine
import TabStripUI

public enum RequestEditorTab: CaseIterable, Hashable, Sendable {
  case params
  case auth
  case headers
  case body
  case captures
}

extension RequestEditor.State {
  var openingTab: RequestEditorTab {
    if hasBody || showsFields && !form.rows.isEmpty {
      return .body
    }
    return query.rows.isEmpty ? .headers : .params
  }

  var hasBody: Bool {
    !bodyString.isEmpty || isBinaryBody
  }

  var sentHeaderCount: Int {
    let effective = effectiveAuth
    let made = effective.map { $0.header != nil && !$0.isReplacedByHeader } ?? false
    let inherited = inheritedHeaders.count {
      !overrides($0.header.name) && !(effective?.replaces(header: $0.header.name) ?? false)
    }
    return ownHeaders.count + inherited + (made ? 1 : 0)
  }

  var sendsAuth: Bool {
    guard let auth = effectiveAuth?.auth else { return false }
    return auth != .none && auth.isComplete
  }

  func badge(of tab: RequestEditorTab) -> LensTabBadge? {
    let count = query.rows.count { $0.component != nil }
    return switch tab {
    case .params: count == 0 ? nil : .count(count)
    case .auth: sendsAuth ? .dot : nil
    case .headers: sentHeaderCount == 0 ? nil : .count(sentHeaderCount)
    case .body: hasBody ? .dot : nil
    case .captures: captures.isEmpty ? nil : .count(captures.count)
    }
  }
}
