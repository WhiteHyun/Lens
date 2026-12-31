import ButtonsUI
import DesignTokens
import LensFoundation
import ProxyEngine
import SwiftUI
import TooltipUI

nonisolated enum ResponseBodyMode: String, CaseIterable, Identifiable {
  case pretty
  case raw
  case preview

  var id: String {
    rawValue
  }

  var label: String {
    switch self {
    case .pretty: String(localized: "Pretty")
    case .raw: String(localized: "Raw")
    case .preview: String(localized: "Preview")
    }
  }

  static func modes(for contentType: ContentType) -> [ResponseBodyMode] {
    switch contentType {
    case .html: [.pretty, .raw, .preview]
    case .image, .binary: []
    case .json, .xml, .formUrlEncoded, .multipartFormData, .plainText, .unknown: [.pretty, .raw]
    }
  }
}

struct HTTPBodyView: View {
  let subject: BodySubject
  let endpoint: BodyEndpoint
  let arrival: BodyArrival
  let bodyData: Data?
  var isWhole = true
  let headers: [(String, String)]
  let declaredContentType: ContentType
  let baseURL: URL?
  let rawPrefix: [String]
  var isDump = false
  let emptyHint: LocalizedStringResource
  let copyBody: @MainActor () async -> CopyContent?
  var searchTerms: [BodySearchTerm] = []
  var variableKind: TrafficVariableSource.Kind?

  private struct ModeChoice {
    var transactionID: UUID
    var mode: ResponseBodyMode
  }

  @Environment(\.saveAsVariable) private var saveAsVariable
  @Environment(\.trafficFieldAction) private var trafficFieldAction
  @Environment(\.bodyReadingPlaces) private var sharedPlaces
  @Environment(\.isBodyInView) private var isInView
  @State private var ownPlaces: BodyReadingPlaces = .init()
  @State private var choice: ModeChoice?
  @State private var stage: BodyStage = .init()
  @State private var findController: TextViewerFindController = .init()
  @State private var matchNavigator: BodyMatchNavigator = .init()

  private var places: BodyReadingPlaces {
    sharedPlaces ?? ownPlaces
  }

  private var mode: ResponseBodyMode {
    if isDump {
      return .raw
    }
    if let choice, choice.transactionID == subject.transactionID {
      return choice.mode
    }
    return places.mode(for: subject, of: endpoint)
  }

  private var target: BodyTarget {
    BodyTarget(
      request: BodyRequest(
        subject: subject,
        endpoint: endpoint,
        input: HTTPBodyInput(bodyData, headers: headers, contentType: declaredContentType, isOver: isWhole),
        head: rawPrefix,
        mode: mode,
        isDump: isDump,
        baseURL: baseURL,
      ),
      arrival: arrival,
    )
  }

  private func openingPlan(for request: BodyRequest) -> BodyOpeningPlan {
    BodyOpeningPlan(
      starts: request.isRaw ? [] : places.starts(for: request.subject, of: request.endpoint),
      terms: request.isDump ? [] : searchTerms,
      bodyStart: request.bodyStart,
    )
  }

  var body: some View {
    let target = target
    let picture = stage.picture(of: target) { openingPlan(for: target.request) }
    let showsRows = picture.page.map(isShownAsRows) ?? false
    VStack(spacing: 0) {
      viewbar(for: picture, input: target.request.input)

      Divider()

      bodyRegion(picture)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(showsRows ? 0 : 14)
        .background(showsRows ? Color.clear : Color.lensBackgroundLower)
        .animation(nil, value: showsRows)
    }
    .background {
      BodyFindPlace(
        half: subject.part.half,
        hasText: picture.page?.isText == true,
        controller: findController,
        navigator: matchNavigator,
      )
    }
    .onChange(of: target, initial: true) { _, target in targetDidChange(to: target) }
    .onChange(of: isInView) { targetDidChange(to: target) }
    .onChange(of: stage.page?.id) { pageDidChange() }
    .onChange(of: rowsEndpoint(in: picture), initial: true) { _, endpoint in
      findController.rowsDidChange(to: endpoint)
    }
    .onChange(of: hasTextViewer(for: picture)) { _, hasViewer in
      if !hasViewer {
        places.textGaveWay?()
      }
    }
    .onChange(of: isHintFinal(in: picture)) { _, isFinal in
      if isFinal {
        hintStayed()
      }
    }
  }

  private func hasTextViewer(for picture: BodyPicture) -> Bool {
    (picture.page ?? keptPage).map { $0.isText && !isShownAsRows($0) } ?? false
  }

  private func isHintFinal(in picture: BodyPicture) -> Bool {
    if case .hint = picture {
      return arrival != .awaited
    }
    return false
  }

  private func hintStayed() {
    guard let textGaveWay = places.textGaveWay, findController.hasKeyboard else { return }
    findController.letGoOfKeyboard()
    textGaveWay()
  }

  private func targetDidChange(to target: BodyTarget) {
    if let choice, choice.transactionID != target.request.subject.transactionID {
      self.choice = nil
    }
    stage.targetDidChange(to: target, isInView: isInView) { openingPlan(for: target.request) }
    if !isInView, stage.page == nil {
      places.letGoOfText(of: target.request.subject)
    }
  }

  private func pageDidChange() {
    guard let request = stage.page?.request, !request.isDump else { return }
    places.didShow(request.subject, of: request.endpoint, in: request.mode)
  }

  @ViewBuilder
  private func viewbar(for picture: BodyPicture, input: HTTPBodyInput) -> some View {
    if picture.page?.request.isDump ?? isDump {
      dumpViewbar(canFind: picture.page?.isText == true)
    } else {
      bodyViewbar(for: picture, input: input)
    }
  }

  private func bodyViewbar(for picture: BodyPicture, input: HTTPBodyInput) -> some View {
    let page = picture.page
    let modes = page?.modes ?? ResponseBodyMode.modes(for: declaredContentType)
    let isOthers = page.map { $0.request.subject != subject } ?? false
    let mode = isOthers ? page?.mode ?? .pretty : modes.contains(mode) ? mode : .pretty
    let metadata = Self.metaLabel(for: page?.request.input ?? input, on: page)
    return ViewThatFits(in: .horizontal) {
      HStack(spacing: AppLayout.Padding.md) {
        modeButtons(modes, selected: mode)
        Spacer(minLength: AppLayout.Padding.sm)
        bodyMetadata(metadata).fixedSize()
        viewerActions(for: page)
      }
      VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
        HStack(spacing: AppLayout.Padding.md) {
          modeButtons(modes, selected: mode)
          Spacer(minLength: 0)
          viewerActions(for: page)
        }
        bodyMetadata(metadata)
      }
    }
    .padding(.vertical, AppLayout.Padding.sm)
    .padding(.horizontal, AppLayout.Padding.md)
  }

  static func metaLabel(for input: HTTPBodyInput, on page: BodyPage?) -> String {
    var mime = input.contentTypeHeader?
      .split(separator: ";", maxSplits: 1).first
      .map { $0.trimmingCharacters(in: .whitespaces) } ?? "—"
    if let image = page?.image {
      mime += " · \(image.width)×\(image.height)"
    }
    let size = input.data.map {
      ByteCountFormatter.string(fromByteCount: Int64($0.count), countStyle: .file)
    } ?? "—"
    if let decoded = page?.decoded, case .decoded = decoded.status {
      let decodedSize = ByteCountFormatter.string(fromByteCount: Int64(decoded.renderedData.count), countStyle: .file)
      return String(localized: "\(mime) · Body \(size) encoded · \(decodedSize) decoded")
    }
    return String(localized: "\(mime) · Body \(size)")
  }

  private func modeButtons(_ modes: [ResponseBodyMode], selected: ResponseBodyMode) -> some View {
    HStack(spacing: AppLayout.Padding.md) {
      ForEach(modes) { item in
        Button {
          choice = ModeChoice(transactionID: subject.transactionID, mode: item)
        } label: {
          Text(item.label)
            .font(.appCaption.weight(selected == item ? .semibold : .medium))
            .foregroundStyle(selected == item ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .fixedSize()
  }

  private func bodyMetadata(_ label: String) -> some View {
    Text(label)
      .font(.appCaption)
      .foregroundStyle(.secondary)
      .lineLimit(2)
      .truncationMode(.middle)
      .lensTooltip(verbatim: label)
      .accessibilityIdentifier("httpBodySize")
  }

  private func viewerActions(for page: BodyPage?) -> some View {
    let canFind = page?.isText == true
    return HStack(spacing: AppLayout.Padding.sm) {
      if canFind {
        ViewbarMatchStepper(navigator: matchNavigator)
      }
      ViewbarFindButton(isEnabled: canFind) {
        findController.showFindInterface()
      }
      ViewbarCopyButton(
        rowID: subject.transactionID,
        name: page?.image == nil ? "Copy" : "Copy Image",
        contents: copyBody,
      )
      .id(subject.part)
    }
  }

  private func dumpViewbar(canFind: Bool) -> some View {
    DetailViewbar(title: String(localized: "Raw Response"), count: nil) {
      HStack(spacing: 8) {
        ViewbarFindButton(isEnabled: canFind) { findController.showFindInterface() }
        ViewbarCopyButton(rowID: subject.transactionID) { dumpToCopy() }
          .id(subject.part)
          .disabled(!canFind)
      }
    }
  }

  private func dumpToCopy() -> String? {
    let target = target
    guard
      case let .own(page) = stage.picture(of: target, plan: { openingPlan(for: target.request) }),
      case let .text(text) = page.content
    else { return nil }
    return text
  }

  private func bodyRegion(_ picture: BodyPicture) -> some View {
    ZStack(alignment: .topLeading) {
      if let page = picture.page ?? keptPage, !page.isPreview {
        content(of: page, isHeld: picture.isHeld || picture.page == nil)
          .modifier(OnShow(isOnShow: picture.page != nil))
      }
      if let page = stage.page, case let .html(html) = page.content {
        let isOnShow = picture.page?.id == page.id
        preview(html, of: page, isHeld: picture.isHeld || !isOnShow)
          .modifier(OnShow(isOnShow: isOnShow))
      }
      switch picture {
      case .own, .held, .blank:
        EmptyView()

      case .spinner:
        ProgressView().controlSize(.small)
          .accessibilityLabel("Loading...")
          .transition(.identity)

      case .hint:
        PaneEmptyHint(text: hint)
          .transition(.identity)
      }
    }
  }

  private var keptPage: BodyPage? {
    guard let page = stage.page, !isShownAsRows(page) else { return nil }
    if case .binary = page.content {
      return nil
    }
    return page
  }

  private func shownContent(of page: BodyPage) -> BodyPage.Content {
    page.shownContent(isSearched: !searchTerms.isEmpty || findController.searchedEndpoint == page.request.endpoint)
  }

  private func isShownAsRows(_ page: BodyPage) -> Bool {
    if case .form = shownContent(of: page) {
      return true
    }
    return false
  }

  private func rowsEndpoint(in picture: BodyPicture) -> BodyEndpoint? {
    guard case let .own(page) = picture, isShownAsRows(page) else { return nil }
    return page.request.endpoint
  }

  private func preview(_ html: String, of page: BodyPage, isHeld: Bool) -> some View {
    HTMLPreviewView(html: html, baseURL: page.request.baseURL, isHeld: isHeld) { [stage, id = page.id] in
      stage.previewDidAppear(id)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private var hint: LocalizedStringResource {
    switch arrival {
    case .awaited: "Waiting for the response…"
    case .gone: "The captured body is no longer available."
    case let .failed(reason): reason.sentence
    case .cancelled: "Cancelled before the whole response arrived."
    case .here, .onItsWay, .none: emptyHint
    }
  }

  @ViewBuilder
  private func content(of page: BodyPage, isHeld: Bool) -> some View {
    let showing = BodyShowing(
      page,
      places: places,
      terms: page.request.isDump ? [] : searchTerms,
      isHeld: isHeld,
    )
    switch shownContent(of: page) {
    case let .json(json):
      JSONBodyView(
        document: .prepared(json),
        findController: findController,
        matchNavigator: matchNavigator,
        variableMenu: page.decoded?.renderableData.flatMap(variableMenu),
        showing: showing,
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

    case let .text(text):
      PlainTextView(text: text, findController: findController, matchNavigator: matchNavigator, showing: showing)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

    case let .form(rows, _):
      FormRows(rows: rows, transactionID: page.request.subject.transactionID)
        .allowsHitTesting(!isHeld)
        .id(page.request.subject)
        .transition(.identity)

    case .html:
      EmptyView()

    case let .image(image):
      BodyImageView(image: image)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

    case let .binary(dump):
      ScrollView([.horizontal, .vertical]) {
        HexDumpView(dump: dump)
      }
      .defaultScrollAnchor(.topLeading)
      .scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])
      .allowsHitTesting(!isHeld)
      .id(page.request.subject)
      .transition(.identity)

    case let .undecodable(decoded):
      compressedFallback(decoded)
    }
  }

  private func variableMenu(for json: Data) -> JSONVariableMenu? {
    guard let variableKind else { return nil }
    let field = subject.part == .response ? trafficFieldAction : nil
    guard saveAsVariable != nil || field != nil else { return nil }
    return JSONVariableMenu(json: json, kind: variableKind, save: saveAsVariable, field: field)
  }

  private func compressedFallback(_ decoded: HTTPBodyDecoder.DecodedBody) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("Compressed body").font(.appBody.weight(.semibold))
      if let notice = decoded.notice {
        Text(notice).font(.appCaption).foregroundStyle(.secondary)
      }
      Text(ByteCountFormatter.string(fromByteCount: Int64(decoded.rawData.count), countStyle: .file))
        .font(.appCaption)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
  }
}

private struct OnShow: ViewModifier {
  let isOnShow: Bool

  func body(content: Content) -> some View {
    content
      .opacity(isOnShow ? 1 : 0)
      .allowsHitTesting(isOnShow)
      .accessibilityHidden(!isOnShow)
      .animation(nil, value: isOnShow)
      .transition(.identity)
  }
}

struct ResponseBodyView: View {
  let transaction: HttpTransaction
  var showsModified = false
  var isDump = false

  @Environment(\.bodySearchTerms) private var bodySearchTerms
  @Environment(\.trafficBodyLoader) private var bodies
  @State private var goneRow: UUID?

  private var modified: ModifiedResponse? {
    showsModified ? transaction.modifiedResponse : nil
  }

  private var changedBody: ModifiedResponse? {
    modified.flatMap { transaction.passedItsBodyOn(under: $0) ? nil : $0 }
  }

  private var headers: [(String, String)] {
    modified?.headers ?? transaction.responseHeaders ?? []
  }

  private var isGone: Bool {
    goneRow == transaction.id
  }

  var body: some View {
    let modified = modified
    let changedBody = changedBody
    HTTPBodyView(
      subject: BodySubject(transactionID: transaction.id, part: modified == nil ? .response : .modified),
      endpoint: BodyEndpoint(transaction, part: .response),
      arrival: arrival(of: changedBody),
      bodyData: changedBody == nil ? transaction.responseBody : changedBody?.body,
      isWhole: changedBody != nil || BodyArrival.isResponseOver(transaction),
      headers: headers,
      declaredContentType: contentType(of: modified),
      baseURL: transaction.url,
      rawPrefix: rawPrefix,
      isDump: isDump,
      emptyHint: "No response body",
      copyBody: { await bodyToCopy() },
      searchTerms: bodySearchTerms.response,
      variableKind: .responseJSON,
    )
    .loadingBodies(of: transaction, gone: $goneRow)
  }

  private func arrival(of modified: ModifiedResponse?) -> BodyArrival {
    guard let modified else { return .response(of: transaction, isGone: isGone) }
    return .modified(modified.body, of: transaction, isGone: isGone)
  }

  private func contentType(of modified: ModifiedResponse?) -> ContentType {
    guard let modified else { return transaction.contentType }
    return ContentType(from: HTTPBodyText.header("content-type", in: modified.headers))
  }

  private func bodyToCopy() async -> CopyContent? {
    guard await bodies.loadOrExplain(transaction) else { return nil }
    if let changedBody {
      return await TransactionCopyService.modifiedBody(changedBody)
    }
    return await TransactionCopyService.responseBody(transaction)
  }

  private var rawPrefix: [String] {
    guard let code = modified?.statusCode ?? transaction.statusCode else { return [] }
    let message = modified == nil ? transaction.statusMessage : modified?.statusMessage
    var lines = ["HTTP/1.1 \(code) \(message ?? "")"]
    for (name, value) in headers {
      lines.append("\(name): \(value)")
    }
    lines.append("")
    return lines
  }
}

struct RequestBodyView: View {
  let transaction: HttpTransaction

  @Environment(\.bodySearchTerms) private var bodySearchTerms
  @Environment(\.trafficBodyLoader) private var bodies
  @State private var goneRow: UUID?

  private var requestContentTypeHeader: String? {
    transaction.requestHeaders.first { $0.0.lowercased() == "content-type" }?.1
  }

  var body: some View {
    HTTPBodyView(
      subject: BodySubject(transactionID: transaction.id, part: .request),
      endpoint: BodyEndpoint(transaction, part: .request),
      arrival: .request(of: transaction, isGone: goneRow == transaction.id),
      bodyData: transaction.requestBody,
      headers: transaction.requestHeaders,
      declaredContentType: ContentType(from: requestContentTypeHeader),
      baseURL: transaction.url,
      rawPrefix: rawPrefix,
      emptyHint: "No request body",
      copyBody: { await bodyToCopy() },
      searchTerms: bodySearchTerms.request,
      variableKind: .requestJSON,
    )
    .loadingBodies(of: transaction, gone: $goneRow)
  }

  private func bodyToCopy() async -> CopyContent? {
    guard await bodies.loadOrExplain(transaction) else { return nil }
    return await TransactionCopyService.requestBody(transaction)
  }

  private var rawPrefix: [String] {
    let query = transaction.url.query.map { "?\($0)" } ?? ""
    let path = transaction.url.path.isEmpty ? "/" : transaction.url.path
    var lines = ["\(transaction.method) \(path)\(query) HTTP/1.1"]
    for (name, value) in transaction.requestHeaders {
      lines.append("\(name): \(value)")
    }
    lines.append("")
    return lines
  }
}
