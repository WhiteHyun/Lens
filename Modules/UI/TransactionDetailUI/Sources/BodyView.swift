import CoreFoundation
import DesignTokens
import ProxyEngine
import SwiftUI

public struct BodyView: View {
  let bodyData: Data?
  let contentType: ContentType
  let contentTypeHeader: String?
  let contentEncodingHeader: String?
  let baseURL: URL?
  var rawHTTPContext: RawHTTPContext?

  public init(
    bodyData: Data?,
    contentType: ContentType,
    contentTypeHeader: String?,
    contentEncodingHeader: String?,
    baseURL: URL?,
  ) {
    self.bodyData = bodyData
    self.contentType = contentType
    self.contentTypeHeader = contentTypeHeader
    self.contentEncodingHeader = contentEncodingHeader
    self.baseURL = baseURL
  }

  @State private var jsonViewMode: JSONViewMode = .tree
  @State private var htmlViewMode: HTMLViewMode = .source
  @State private var decodedBody: HTTPBodyDecoder.DecodedBody?
  @State private var parsedJSONNode: JSONNode?
  @State private var prettyJSON: String?
  @State private var image: BodyImage?

  var detectedEncoding: String.Encoding {
    HTTPCharset.encoding(forContentTypeHeader: contentTypeHeader)
  }

  public var body: some View {
    Group {
      if let decodedBody {
        VStack(alignment: .leading, spacing: 12) {
          if let notice = decodedBody.notice, decodedBody.renderableData != nil {
            bodyStatusView(notice: notice, decodedBody: decodedBody)
          }

          if let renderableData = decodedBody.renderableData {
            bodyForContentType(renderableData, contentType: decodedBody.contentType)
          } else {
            encodedBodyFallbackView(decodedBody)
          }
        }
      } else if bodyData == nil || bodyData?.isEmpty == true {
        Text("No body")
          .foregroundStyle(.secondary)
          .italic()
      } else {
        Color.clear.frame(height: 1)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .task(id: bodyData) {
      let decoded = HTTPBodyDecoder.inspect(
        bodyData: bodyData,
        contentType: contentType,
        contentTypeHeader: contentTypeHeader,
        contentEncodingHeader: contentEncodingHeader,
      )
      var image: BodyImage?
      if case .image = decoded?.contentType, let bytes = decoded?.renderableData {
        decodedBody = nil
        image = await BodyImage.read(bytes)
        guard !Task.isCancelled else { return }
      }
      self.image = image
      decodedBody = decoded
      if let renderable = decoded?.renderableData {
        parsedJSONNode = JSONNode.parse(renderable)
        prettyJSON = JSONPrettyPrinter.prettyPrint(renderable)
      } else {
        parsedJSONNode = nil
        prettyJSON = nil
      }
    }
  }

  @ViewBuilder
  private func bodyForContentType(_ data: Data, contentType: ContentType) -> some View {
    switch contentType {
    case .json:
      jsonView(data)
    case .formUrlEncoded:
      formView(data)
    case .html:
      htmlView(data)
    case .image, .xml, .plainText, .multipartFormData:
      textOrBytesView(data, contentType: contentType)
    case .binary, .unknown:
      fallbackBodyView(data, contentType: contentType)
    }
  }

  @ViewBuilder
  private func fallbackBodyView(_ data: Data, contentType: ContentType) -> some View {
    if JSONPrettyPrinter.prettyPrint(data) != nil {
      jsonView(data)
    } else {
      textOrBytesView(data, contentType: contentType)
    }
  }

  private func jsonView(_ data: Data) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      jsonToolbar
      if jsonViewMode == .tree, let node = parsedJSONNode ?? JSONNode.parse(data) {
        ScrollView {
          JSONTreeView(node: node)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
      } else if jsonViewMode == .body, let pretty = prettyJSON ?? JSONPrettyPrinter.prettyPrint(data) {
        JSONBodyView(document: .text(pretty))
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      } else {
        rawHTTPView(data)
      }
    }
  }

  private var jsonToolbar: some View {
    HStack(spacing: 8) {
      Picker("View Mode", selection: $jsonViewMode) {
        Label("Tree", systemImage: "list.bullet.indent")
          .tag(JSONViewMode.tree)
        Label("Body", systemImage: "curlybraces")
          .tag(JSONViewMode.body)
        Label("Raw", systemImage: "doc.text")
          .tag(JSONViewMode.raw)
      }
      .pickerStyle(.segmented)
      .frame(maxWidth: 240)

      Spacer()
    }
  }

  @ViewBuilder
  private func textOrBytesView(_ data: Data, contentType: ContentType) -> some View {
    if let text = HTTPBodyString.shownText(of: data, type: contentType, contentTypeHeader: contentTypeHeader) {
      PlainTextView(text: text)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    } else if let image {
      BodyImageView(image: image)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    } else {
      ScrollView([.horizontal, .vertical]) {
        HexDumpView(dump: HexDump(data))
      }
      .defaultScrollAnchor(.topLeading)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  @ViewBuilder
  private func formView(_ data: Data) -> some View {
    if let form = FormBody(data) {
      ScrollView {
        QueryParametersView(queryItems: form.fields)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    } else {
      textOrBytesView(data, contentType: .formUrlEncoded)
    }
  }

  @ViewBuilder
  private func htmlView(_ data: Data) -> some View {
    if let html = decodedString(from: data) {
      VStack(alignment: .leading, spacing: 8) {
        htmlToolbar

        if let summary = htmlSummary(for: html) {
          htmlSummaryView(summary)
        }

        switch htmlViewMode {
        case .source:
          PlainTextView(text: html)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        case .preview:
          HTMLPreviewView(html: html, baseURL: baseURL)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
      }
    } else {
      textOrBytesView(data, contentType: .html)
    }
  }

  private var htmlToolbar: some View {
    HStack(spacing: 8) {
      Picker("HTML View", selection: $htmlViewMode) {
        Label("Source", systemImage: "chevron.left.forwardslash.chevron.right")
          .tag(HTMLViewMode.source)
        Label("Preview", systemImage: "safari")
          .tag(HTMLViewMode.preview)
      }
      .pickerStyle(.segmented)
      .frame(width: 190)

      Spacer()
    }
  }

  private func htmlSummaryView(_ summary: HTMLSummary) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text("HTML document")
        .font(.appCaption)
        .foregroundStyle(.secondary)
      Text(summary.title)
        .font(.appBody.weight(.semibold))
      if let description = summary.description {
        Text(description)
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .lineLimit(2)
      }
    }
  }

  private func bodyStatusView(notice: String, decodedBody: HTTPBodyDecoder.DecodedBody) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(notice)
        .font(.caption)
        .foregroundStyle(.secondary)

      Text(sizeDescription(for: decodedBody))
        .font(.caption2)
        .foregroundStyle(.tertiary)
    }
  }

  private func encodedBodyFallbackView(_ decodedBody: HTTPBodyDecoder.DecodedBody) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("Compressed body")
        .font(.headline)

      if let notice = decodedBody.notice {
        Text(notice)
          .foregroundStyle(.secondary)
      }

      Text(ByteCountFormatter.string(fromByteCount: Int64(decodedBody.rawData.count), countStyle: .file))
        .foregroundStyle(.secondary)
    }
  }

  private func sizeDescription(for decodedBody: HTTPBodyDecoder.DecodedBody) -> String {
    let rawSize = ByteCountFormatter.string(fromByteCount: Int64(decodedBody.rawData.count), countStyle: .file)
    let renderedSize = ByteCountFormatter.string(
      fromByteCount: Int64(decodedBody.renderedData.count),
      countStyle: .file,
    )

    switch decodedBody.status {
    case .identity:
      return rawSize
    case .decoded:
      return String(localized: "\(rawSize) compressed -> \(renderedSize) displayed")
    case .unsupported, .failed:
      return "\(rawSize) captured"
    }
  }

  private func decodedString(from data: Data) -> String? {
    String(data: data, encoding: detectedEncoding)
      ?? String(data: data, encoding: .utf8)
  }

  func htmlSummary(for html: String) -> HTMLSummary? {
    let title = firstMatch(
      pattern: "<title[^>]*>(.*?)</title>",
      in: html,
    )?.decodingHTMLEntities()

    let description = firstMatch(
      pattern: "<meta[^>]*name=[\"']description[\"'][^>]*content=[\"'](.*?)[\"'][^>]*>",
      in: html,
    )?.decodingHTMLEntities()

    guard let title, !title.isEmpty else { return nil }
    return HTMLSummary(title: title, description: description)
  }

  func firstMatch(pattern: String, in text: String) -> String? {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
      return nil
    }

    let range = NSRange(text.startIndex..., in: text)
    guard
      let match = regex.firstMatch(in: text, options: [], range: range),
      match.numberOfRanges > 1,
      let capturedRange = Range(match.range(at: 1), in: text)
    else {
      return nil
    }

    return String(text[capturedRange])
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func rawHTTPView(_ bodyData: Data) -> some View {
    let text = buildRawHTTPString(bodyData: bodyData)
    return PlainTextView(text: text)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private func buildRawHTTPString(bodyData: Data) -> String {
    var parts = [String]()
    if let ctx = rawHTTPContext {
      parts.append(ctx.statusLine)
      for (name, value) in ctx.headers {
        parts.append("\(name): \(value)")
      }
      parts.append("")
    }
    parts.append(decodedString(from: bodyData) ?? "<Unable to decode body>")
    return parts.joined(separator: "\n")
  }
}

struct RawHTTPContext {
  let statusLine: String
  let headers: [(String, String)]
}

private enum JSONViewMode: String {
  case tree
  case body
  case raw
}

private enum HTMLViewMode: String {
  case preview
  case source
}

struct HTMLSummary {
  let title: String
  let description: String?
}

extension String {
  fileprivate func decodingHTMLEntities() -> String {
    guard let data = data(using: .utf8) else { return self }

    let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [
      .documentType: NSAttributedString.DocumentType.html,
      .characterEncoding: String.Encoding.utf8.rawValue,
    ]

    return (try? NSAttributedString(data: data, options: options, documentAttributes: nil).string) ?? self
  }
}
