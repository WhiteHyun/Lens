import Foundation
import ProxyEngine
import SwiftUI

public nonisolated struct DetailSections: Equatable, Sendable {
  private(set) var request: RequestSegment?
  private(set) var response: ResponsePaneSelection = .init()
  var version: ResponseVersion = .modified

  public init() {
    #if DEBUG
    let environment = ProcessInfo.processInfo.environment
    if environment["LENS_FIGMA_CAPTURE"] == "1", environment["LENS_FIGMA_REQUEST_HEADERS"] == "1" {
      request = .headers
    }
    #endif
  }

  subscript(requestOpeningOn opening: RequestSegment) -> RequestSegment {
    get { request ?? opening }
    set { request = newValue }
  }

  subscript(responseOf transactionID: UUID) -> ResponseSegment {
    get { response.segment(for: transactionID) }
    set { response.select(newValue, for: transactionID) }
  }

  mutating func update(for transactionID: UUID) {
    response.update(for: transactionID)
  }
}

extension Binding<DetailSections> {
  public func update(for transaction: HttpTransaction) {
    var sections = wrappedValue
    sections.update(for: transaction.id)
    if sections != wrappedValue {
      wrappedValue = sections
    }
  }
}

nonisolated enum ResponseVersion: Equatable, Sendable {
  case modified
  case original

  static func caption(
    showing modified: ModifiedResponse?,
    originalStatus: Int?,
  ) -> LocalizedStringResource {
    guard let modified else { return "Original · Before rule edits" }
    return modified.statusCode == originalStatus
      ? "Modified · Sent to client"
      : "Modified · Sent to client · \(String(modified.statusCode))"
  }
}

public nonisolated enum SectionContent: Equatable, Sendable {
  case items(Int)
  case nothing
  case something

  var count: Int? {
    if case let .items(count) = self, count > 0 {
      return count
    }
    return nil
  }
}

struct RequestContents {
  let query: [URLQueryItem]
  let cookies: [CookiePair]
  private let headerCount: Int
  private let hasBody: Bool

  init(_ transaction: HttpTransaction) {
    query = URLComponents(url: transaction.url, resolvingAgainstBaseURL: true)?.queryItems ?? []
    cookies = CookieParser.requestCookies(from: transaction.requestHeaders)
    headerCount = transaction.requestHeaders.count
    hasBody = BodyArrival.request(of: transaction, isGone: false) != .none
  }

  var opening: RequestSegment {
    if hasBody {
      return .body
    }
    return query.isEmpty ? .headers : .query
  }

  subscript(segment: RequestSegment) -> SectionContent {
    switch segment {
    case .general: .something
    case .query: .items(query.count)
    case .headers: .items(headerCount)
    case .body: hasBody ? .something : .nothing
    case .cookies: .items(cookies.count)
    }
  }
}

struct ResponseContents {
  let headers: [(String, String)]
  let cookies: [CookiePair]
  let isAwaited: Bool
  private let hasHead: Bool
  private let hasBody: Bool

  init(_ transaction: HttpTransaction, modified: ModifiedResponse? = nil) {
    headers = modified?.headers ?? transaction.responseHeaders ?? []
    cookies = CookieParser.responseCookies(from: headers)
    if let modified, !transaction.passedItsBodyOn(under: modified) {
      hasHead = true
      isAwaited = false
      hasBody = BodyArrival.modified(modified.body, of: transaction, isGone: false) != .none
      return
    }
    hasHead = transaction.responseHeaders != nil || transaction.statusCode != nil
    let isUnderWay = BodyArrival.isAwaitingResponse(transaction)
    isAwaited = !hasHead && isUnderWay
    hasBody = transaction.hasResponseBody || isUnderWay
  }

  subscript(segment: ResponseSegment) -> SectionContent {
    switch segment {
    case .body: hasBody ? .something : .nothing
    case .headers: isAwaited ? .something : .items(headers.count)
    case .cookies: isAwaited ? .something : .items(cookies.count)
    case .raw: hasHead || isAwaited ? .something : .nothing
    }
  }

  func hint(_ none: LocalizedStringResource) -> LocalizedStringResource {
    if hasHead {
      return none
    }
    return isAwaited ? "Waiting for the response…" : "No response"
  }
}
