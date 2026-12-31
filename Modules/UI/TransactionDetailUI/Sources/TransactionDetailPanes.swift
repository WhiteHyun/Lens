import ButtonsUI
import DesignTokens
import LensFoundation
import ProxyEngine
import SwiftUI
import ThemeUI
import TooltipUI

nonisolated enum RequestSegment: String, Hashable, Identifiable, CaseIterable {
  case general
  case query
  case headers
  case body
  case cookies

  var id: String {
    rawValue
  }

  var title: String {
    switch self {
    case .general: String(localized: "General")
    case .query: String(localized: "Query Params")
    case .headers: String(localized: "Headers")
    case .body: String(localized: "Body")
    case .cookies: String(localized: "Cookies")
    }
  }

  static let inStrip: [RequestSegment] = [.body, .headers, .query, .cookies, .general]

  var stripTitle: String {
    self == .query ? String(localized: "Query") : title
  }

  var viewbarTitle: String {
    switch self {
    case .general: String(localized: "General")
    case .query: String(localized: "Query Parameters")
    case .headers: String(localized: "Request Headers")
    case .body: String(localized: "Request Body")
    case .cookies: String(localized: "Cookies")
    }
  }
}

nonisolated enum ResponseSegment: String, Hashable, Identifiable, CaseIterable {
  case body
  case headers
  case cookies
  case raw

  var id: String {
    rawValue
  }

  var title: String {
    switch self {
    case .body: String(localized: "Body")
    case .headers: String(localized: "Headers")
    case .cookies: String(localized: "Cookies")
    case .raw: String(localized: "Raw")
    }
  }

  var viewbarTitle: String {
    switch self {
    case .body: String(localized: "Response Body")
    case .headers: String(localized: "Response Headers")
    case .cookies: "Set-Cookie"
    case .raw: String(localized: "Raw Response")
    }
  }
}

nonisolated struct ResponsePaneSelection: Equatable {
  private(set) var segment: ResponseSegment = .body
  private(set) var transactionID: UUID?

  func segment(for transactionID: UUID) -> ResponseSegment {
    if segment == .raw, self.transactionID != transactionID {
      return .body
    }
    return segment
  }

  mutating func select(_ segment: ResponseSegment, for transactionID: UUID) {
    self.segment = segment
    self.transactionID = segment == .raw ? transactionID : nil
  }

  mutating func update(for transactionID: UUID) {
    select(segment(for: transactionID), for: transactionID)
  }
}

public struct RequestPane: View {
  let transaction: HttpTransaction
  @Binding var sections: DetailSections
  var compact = false

  public init(transaction: HttpTransaction, sections: Binding<DetailSections>, compact: Bool = false) {
    self.transaction = transaction
    _sections = sections
    self.compact = compact
  }

  @State private var rawHeadersTransactionID: UUID?
  @Environment(\.lensThemePalette) private var palette

  private var headersRaw: Bool {
    rawHeadersTransactionID == transaction.id
  }

  private var queryItems: [URLQueryItem] {
    URLComponents(url: transaction.url, resolvingAgainstBaseURL: true)?.queryItems ?? []
  }

  private var requestCookies: [CookiePair] {
    CookieParser.requestCookies(from: transaction.requestHeaders)
  }

  static func generalRows(of transaction: HttpTransaction) -> [KVRow] {
    let comps = URLComponents(url: transaction.url, resolvingAgainstBaseURL: true)
    var rows = [
      (String(localized: "Method"), transaction.method),
      (String(localized: "URL"), transaction.url.absoluteString),
      (String(localized: "Scheme"), comps?.scheme ?? (transaction.isHTTPS ? "https" : "http")),
      (String(localized: "Host"), transaction.host),
      (String(localized: "Path"), transaction.url.path.isEmpty ? "/" : transaction.url.path),
      (String(localized: "Client"), transaction.clientAddress ?? ""),
    ]
    if let app = transaction.clientApp {
      rows.append((String(localized: "App"), app.bundleIdentifier.map { "\(app.name) (\($0))" } ?? app.name))
      if let simulator = app.simulator {
        rows.append((String(localized: "Simulator"), simulator.description))
      }
    }
    return KVRow.plainRows(rows, wrapValues: true)
  }

  private func count(for segment: RequestSegment) -> Int? {
    switch segment {
    case .general, .body: nil
    case .query: queryItems.isEmpty ? nil : queryItems.count
    case .headers: transaction.requestHeaders.isEmpty ? nil : transaction.requestHeaders.count
    case .cookies: requestCookies.isEmpty ? nil : requestCookies.count
    }
  }

  public var body: some View {
    let contents = RequestContents(transaction)
    let segment = $sections[requestOpeningOn: contents.opening]
    DetailPaneLayout(
      railTitle: String(localized: "Request"),
      railIdentifier: "Request",
      segments: compact ? RequestSegment.inStrip : RequestSegment.allCases,
      selection: segment,
      label: compact ? \.stripTitle : \.title,
      holding: { contents[$0] },
      compact: compact,
      bodyOwnsViewbar: segment.wrappedValue == .body,
      viewbar: { viewbar(for: $0) },
      content: { content(for: $0) },
    )
    .onChange(of: transaction.id) { _, _ in
      rawHeadersTransactionID = nil
    }
  }

  @ViewBuilder
  private func viewbar(for segment: RequestSegment) -> some View {
    if !compact || segment == .headers {
      DetailViewbar(title: segment.viewbarTitle, count: compact ? nil : count(for: segment)) {
        if segment == .headers {
          Button {
            rawHeadersTransactionID = headersRaw ? nil : transaction.id
          } label: {
            Text("Raw")
              .font(.appCaption.weight(.medium))
              .foregroundStyle(headersRaw ? AnyShapeStyle(palette.fillAccent) : AnyShapeStyle(.tertiary))
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .lensTooltip("Show the headers as a raw block")

          ViewbarCopyButton(rowID: transaction.id) {
            TransactionCopyService.headersText(transaction.requestHeaders)
          }
        }
      }
    }
  }

  @ViewBuilder
  private func content(for segment: RequestSegment) -> some View {
    switch segment {
    case .general:
      KVTable(rows: Self.generalRows(of: transaction), transactionID: transaction.id)

    case .body:
      RequestBodyView(transaction: transaction)

    case .query:
      if queryItems.isEmpty {
        PaneEmptyHint(text: "No query parameters")
      } else {
        KVTable(
          rows: KVRow.plainRows(queryItems.map { ($0.name, $0.value ?? "") }),
          transactionID: transaction.id,
          variableKind: .query,
        )
      }

    case .headers:
      if transaction.requestHeaders.isEmpty {
        PaneEmptyHint(text: "No headers")
      } else if headersRaw {
        PlainTextView(text: TransactionCopyService.headersText(transaction.requestHeaders))
          .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
          .padding(14)
          .background(Color.lensBackgroundLower)
      } else {
        KVTable(
          rows: KVRow.headerRows(transaction.requestHeaders),
          transactionID: transaction.id,
          variableKind: .requestHeader,
        )
      }

    case .cookies:
      if requestCookies.isEmpty {
        PaneEmptyHint(text: "No cookies")
      } else {
        KVTable(
          rows: KVRow.plainRows(requestCookies.map { ($0.name, $0.value) }),
          transactionID: transaction.id,
          variableKind: .requestCookie,
        )
      }
    }
  }
}

public struct ResponsePane: View {
  let transaction: HttpTransaction
  @Binding var sections: DetailSections
  var compact = false

  public init(transaction: HttpTransaction, sections: Binding<DetailSections>, compact: Bool = false) {
    self.transaction = transaction
    _sections = sections
    self.compact = compact
  }

  @State private var rawHeadersTransactionID: UUID?
  @Environment(\.lensThemePalette) private var palette

  private var headersRaw: Bool {
    rawHeadersTransactionID == transaction.id
  }

  private var segment: ResponseSegment {
    segmentBinding.wrappedValue
  }

  private var segmentBinding: Binding<ResponseSegment> {
    $sections[responseOf: transaction.id]
  }

  private var modified: ModifiedResponse? {
    sections.version == .modified ? transaction.modifiedResponse : nil
  }

  private var contents: ResponseContents {
    ResponseContents(transaction, modified: modified)
  }

  private var shownHeaders: [(String, String)]? {
    modified?.headers ?? transaction.responseHeaders
  }

  private var responseHeaders: [(String, String)] {
    shownHeaders ?? []
  }

  private var responseCookies: [CookiePair] {
    CookieParser.responseCookies(from: responseHeaders)
  }

  private func count(for segment: ResponseSegment) -> Int? {
    switch segment {
    case .body, .raw: nil
    case .headers: responseHeaders.isEmpty ? nil : responseHeaders.count
    case .cookies: responseCookies.isEmpty ? nil : responseCookies.count
    }
  }

  private var mapLocalRuleName: String? {
    transaction.appliedRules.first { $0.kind == .mapLocal }?.ruleName
  }

  public var body: some View {
    let contents = contents
    VStack(spacing: 0) {
      if let mapLocalRuleName {
        MapLocalServedBanner(ruleName: mapLocalRuleName)
        Divider()
      }
      if transaction.modifiedResponse != nil {
        versionLine
        Divider()
      }
      DetailPaneLayout(
        railTitle: String(localized: "Response"),
        railIdentifier: "Response",
        segments: ResponseSegment.allCases,
        selection: segmentBinding,
        label: \.title,
        holding: { contents[$0] },
        compact: compact,
        bodyOwnsViewbar: segment == .body || segment == .raw,
        viewbar: { viewbar(for: $0) },
        content: { content(for: $0) },
      )
    }
    .onChange(of: transaction.id) { _, _ in
      rawHeadersTransactionID = nil
      clampSegmentForTransaction()
    }
    .onAppear { clampSegmentForTransaction() }
  }

  private func clampSegmentForTransaction() {
    $sections.update(for: transaction)
  }

  private var versionLine: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Text(ResponseVersion.caption(showing: modified, originalStatus: transaction.statusCode))
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: AppLayout.Padding.sm)
      Button(modified == nil ? "Show Modified" : "Show Original") { versionButtonTapped() }
        .buttonStyle(.lensQuiet)
        .fixedSize()
        .accessibilityIdentifier("responseVersionToggle")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .background(Color.lensBackgroundLower)
  }

  private func versionButtonTapped() {
    sections.version = modified == nil ? .modified : .original
  }

  @ViewBuilder
  private func viewbar(for segment: ResponseSegment) -> some View {
    switch segment {
    case .headers:
      DetailViewbar(title: segment.viewbarTitle, count: compact ? nil : count(for: segment)) {
        Button {
          rawHeadersTransactionID = headersRaw ? nil : transaction.id
        } label: {
          Text("Raw")
            .font(.appCaption.weight(.medium))
            .foregroundStyle(headersRaw ? AnyShapeStyle(palette.fillAccent) : AnyShapeStyle(.tertiary))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lensTooltip("Show the headers as a raw block")

        copyButton { TransactionCopyService.headersText(responseHeaders) }
      }

    case .cookies:
      DetailViewbar(title: segment.viewbarTitle, count: compact ? nil : count(for: segment)) {
        copyButton { TransactionCopyService.responseCookiesText(responseHeaders) }
      }

    case .body, .raw:
      EmptyView()
    }
  }

  private func copyButton(_ text: @escaping @MainActor () async -> String?) -> some View {
    ViewbarCopyButton(rowID: transaction.id, text: text)
      .id(modified != nil)
      .disabled(shownHeaders == nil)
  }

  @ViewBuilder
  private func content(for segment: ResponseSegment) -> some View {
    switch segment {
    case .body, .raw:
      ResponseBodyView(transaction: transaction, showsModified: modified != nil, isDump: segment == .raw)

    case .headers:
      if responseHeaders.isEmpty {
        PaneEmptyHint(text: contents.hint("No headers"))
      } else if headersRaw {
        PlainTextView(text: TransactionCopyService.headersText(responseHeaders))
          .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
          .padding(14)
          .background(Color.lensBackgroundLower)
      } else {
        KVTable(
          rows: KVRow.headerRows(responseHeaders),
          transactionID: transaction.id,
          variableKind: .responseHeader,
        )
        .id(modified != nil)
      }

    case .cookies:
      if responseCookies.isEmpty {
        PaneEmptyHint(text: contents.hint("No cookies"))
      } else {
        KVTable(
          rows: KVRow.plainRows(responseCookies.map { ($0.name, $0.value) }),
          transactionID: transaction.id,
          variableKind: .responseCookie,
        )
        .id(modified != nil)
      }
    }
  }
}

private struct MapLocalServedBanner: View {
  let ruleName: String

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "arrow.uturn.left.circle")
        .font(.appCaption)
      Text("Served locally by “\(ruleName)” — the upstream server was never contacted.")
        .font(.appCaption)
    }
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .background(Color.lensBackgroundLower)
  }
}

struct DetailPaneLayout<Segment: Hashable & Identifiable, Viewbar: View, Content: View>: View {
  let railTitle: String
  let railIdentifier: String
  let segments: [Segment]
  @Binding var selection: Segment
  let label: (Segment) -> String
  let holding: (Segment) -> SectionContent
  var compact = false
  var bodyOwnsViewbar = false
  @ViewBuilder let viewbar: (Segment) -> Viewbar
  @ViewBuilder let content: (Segment) -> Content

  var body: some View {
    if compact {
      VStack(spacing: 0) {
        SectionStrip(
          title: railTitle,
          identifier: railIdentifier,
          segments: segments,
          selection: $selection,
          label: label,
          holding: holding,
        )
        Divider()
        bodyColumn
      }
    } else {
      HStack(alignment: .top, spacing: 0) {
        DetailRail(
          title: railTitle,
          segments: segments,
          selection: $selection,
          label: label,
          count: { holding($0).count },
        )

        bodyColumn
      }
    }
  }

  private var bodyColumn: some View {
    VStack(spacing: 0) {
      if bodyOwnsViewbar {
        content(selection)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      } else {
        viewbar(selection)
        Divider()
        ScrollView {
          content(selection)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.vertical, 4)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
