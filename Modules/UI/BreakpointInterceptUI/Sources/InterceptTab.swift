import Foundation
import LensFoundation
import ProxyEngine
import TransactionDetailUI

enum RequestInterceptTab: String, CaseIterable, Identifiable {
  case body
  case headers
  case query
  case auth
  case raw

  var id: String {
    rawValue
  }

  var title: String {
    switch self {
    case .body: String(localized: "Body")
    case .headers: String(localized: "Headers")
    case .query: String(localized: "Query")
    case .auth: String(localized: "Auth")
    case .raw: String(localized: "Raw")
    }
  }
}

enum ResponseInterceptTab: String, CaseIterable, Identifiable {
  case body
  case headers
  case raw

  var id: String {
    rawValue
  }

  var title: String {
    switch self {
    case .body: String(localized: "Body")
    case .headers: String(localized: "Headers")
    case .raw: String(localized: "Raw")
    }
  }
}

extension RequestEditState {
  func content(of tab: RequestInterceptTab) -> SectionContent {
    switch tab {
    case .body: body.isEmpty ? .nothing : .something
    case .headers: .items(headers.count(where: \.isSent))
    case .query: .items(address.rows.count(where: { $0.component != nil }))
    case .auth: auth.headerValue == nil ? .nothing : .something
    case .raw: .something
    }
  }
}

extension ResponseEditState {
  func content(of tab: ResponseInterceptTab) -> SectionContent {
    switch tab {
    case .body: held.isStreaming || (start.allowsBody && !body.isEmpty) ? .something : .nothing
    case .headers: .items(headers.count(where: \.isSent))
    case .raw: .something
    }
  }
}
