import AppKit
import CustomDump
import ProxyEngine
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import TransactionDetailUI

@MainActor
struct BodyViewLogicTests {
  private func makeBodyView(contentTypeHeader: String?) -> BodyView {
    BodyView(
      bodyData: nil,
      contentType: .unknown,
      contentTypeHeader: contentTypeHeader,
      contentEncodingHeader: nil,
      baseURL: URL(string: "https://example.com")!,
    )
  }

  @Test
  func `detects UTF-8 charset`() {
    let view = makeBodyView(contentTypeHeader: "text/html; charset=utf-8")
    #expect(view.detectedEncoding == .utf8)
  }

  @Test
  func `detects ISO-8859-1 charset`() {
    let view = makeBodyView(contentTypeHeader: "text/html; charset=iso-8859-1")
    #expect(view.detectedEncoding == .isoLatin1)
  }

  @Test
  func `detects latin1 alias`() {
    let view = makeBodyView(contentTypeHeader: "text/html; charset=latin1")
    #expect(view.detectedEncoding == .isoLatin1)
  }

  @Test
  func `detects Windows-1252 charset`() {
    let view = makeBodyView(contentTypeHeader: "text/html; charset=windows-1252")
    #expect(view.detectedEncoding == .windowsCP1252)
  }

  @Test
  func `detects Shift-JIS charset`() {
    let view = makeBodyView(contentTypeHeader: "text/html; charset=shift_jis")
    #expect(view.detectedEncoding == .shiftJIS)

    let view2 = makeBodyView(contentTypeHeader: "text/html; charset=sjis")
    #expect(view2.detectedEncoding == .shiftJIS)
  }

  @Test
  func `detects EUC-JP charset`() {
    let view = makeBodyView(contentTypeHeader: "text/html; charset=euc-jp")
    #expect(view.detectedEncoding == .japaneseEUC)
  }

  @Test
  func `defaults to UTF-8 for unknown charset`() {
    let view = makeBodyView(contentTypeHeader: "text/html; charset=unknown-encoding")
    #expect(view.detectedEncoding == .utf8)
  }

  @Test
  func `defaults to UTF-8 when no charset`() {
    let view = makeBodyView(contentTypeHeader: "text/html")
    #expect(view.detectedEncoding == .utf8)
  }

  @Test
  func `defaults to UTF-8 when nil header`() {
    let view = makeBodyView(contentTypeHeader: nil)
    #expect(view.detectedEncoding == .utf8)
  }

  @Test
  func `handles quoted charset value`() {
    let view = makeBodyView(contentTypeHeader: #"text/html; charset="utf-8""#)
    #expect(view.detectedEncoding == .utf8)
  }

  @Test
  func `charset is case insensitive`() {
    let view = makeBodyView(contentTypeHeader: "text/html; charset=UTF-8")
    #expect(view.detectedEncoding == .utf8)
  }

  @Test
  func `extracts title from HTML`() {
    let view = makeBodyView(contentTypeHeader: nil)
    let html = "<html><head><title>Test Page</title></head></html>"
    let summary = view.htmlSummary(for: html)
    #expect(summary?.title == "Test Page")
  }

  @Test
  func `extracts title and description`() {
    let view = makeBodyView(contentTypeHeader: nil)
    let html = """
      <html><head>
        <title>My Site</title>
        <meta name="description" content="A cool site">
      </head></html>
      """
    let summary = view.htmlSummary(for: html)
    #expect(summary?.title == "My Site")
    #expect(summary?.description == "A cool site")
  }

  @Test
  func `returns nil for HTML without title`() {
    let view = makeBodyView(contentTypeHeader: nil)
    let html = "<html><body>No title here</body></html>"
    #expect(view.htmlSummary(for: html) == nil)
  }

  @Test
  func `returns nil for empty title`() {
    let view = makeBodyView(contentTypeHeader: nil)
    let html = "<html><head><title></title></head></html>"
    #expect(view.htmlSummary(for: html) == nil)
  }

  @Test
  func `first match extracts capture group`() {
    let view = makeBodyView(contentTypeHeader: nil)
    let result = view.firstMatch(pattern: "id=(\\d+)", in: "user?id=42&name=test")
    #expect(result == "42")
  }

  @Test
  func `first match returns nil for no match`() {
    let view = makeBodyView(contentTypeHeader: nil)
    #expect(view.firstMatch(pattern: "xyz=(\\w+)", in: "abc=123") == nil)
  }
}

@MainActor
struct HeldBodyViewTests {
  @Test
  func `an image is a picture, and never its bytes as letters`() async throws {
    let png = try PictureFile.data(.png, width: 64, height: 48)
    let view = BodyView(
      bodyData: png,
      contentType: .image("png"),
      contentTypeHeader: "image/png",
      contentEncodingHeader: nil,
      baseURL: nil,
    )
    let host = NSHostingView(rootView: view.frame(width: 300, height: 200))
    host.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.close() }

    for _ in 0 ..< 600 {
      #expect(!hasTextView(in: host))
      guard AccessibilityTree.elements(.image, in: host).isEmpty else { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(AccessibilityTree.labels(.image, in: host) == ["Image"])
  }

  private func hasTextView(in view: NSView) -> Bool {
    view is BaseBodyTextView || view.subviews.contains(where: hasTextView)
  }
}

@MainActor
struct BodyPreparationBenchmark {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_BODY_BENCHMARK"] == "1"))
  func `json body`() async throws {
    let record = #"{"name":"Lens","ok":true,"note":"\#(String(repeating: "x", count: 480))"}"#
    for kib in [1, 100, 1024, 10240] {
      let count = max(1, kib * 1024 / (record.utf8.count + 1))
      let data = Data(("[" + Array(repeating: record, count: count).joined(separator: ",") + "]").utf8)
      var preparation = [Double]()
      var display = [Double]()
      var mainActorDelay = [Double]()
      let input = HTTPBodyInput(
        data: data,
        contentType: .json,
        contentTypeHeader: "application/json",
        contentEncodingHeader: nil,
      )
      for iteration in 0 ... 5 {
        let start = ContinuousClock.now
        let probe = Task { @MainActor in ContinuousClock.now }
        let prepared = await input.open()?.body
        let json = try #require(prepared?.json)
        let ready = ContinuousClock.now
        autoreleasepool {
          let (text, mapping, offsets) = JSONBodyView.Coordinator.buildDisplayed(prepared: json, folded: [])
          let end = ContinuousClock.now
          #expect(text.length == json.source.utf16.count)
          #expect(mapping.count == json.rawLines.count)
          #expect(offsets == json.lineStartLocations)
          if iteration > 0 {
            preparation.append((ready - start) / .milliseconds(1))
            display.append((end - ready) / .milliseconds(1))
          }
        }
        let started = await probe.value
        if iteration > 0 {
          mainActorDelay.append((started - start) / .milliseconds(1))
        }
      }
      // swiftlint:disable:next no_direct_standard_out_logs
      print("BODY_BENCHMARK bytes=\(data.count) samples=5 prepare_ms=\(preparation.sorted()[2]) "
        + "display_ms=\(display.sorted()[2]) main_actor_delay_ms=\(mainActorDelay.sorted()[2])")
    }
  }
}

@MainActor
struct FormBodyTests {
  @Test
  func `a form is its fields in the order they were sent, repeated names and empty values with them`() throws {
    let form = try #require(FormBody(Data("team=core&page=2&team=web&&flag&note=&next=a=b".utf8)))
    expectNoDifference(form.fields, [
      URLQueryItem(name: "team", value: "core"),
      URLQueryItem(name: "page", value: "2"),
      URLQueryItem(name: "team", value: "web"),
      URLQueryItem(name: "flag", value: nil),
      URLQueryItem(name: "note", value: ""),
      URLQueryItem(name: "next", value: "a=b"),
    ])
  }

  @Test
  func `names and values are decoded, and a plus is a space`() throws {
    let form = try #require(FormBody(Data("full+name=J%C3%BCrgen%20M%2b&q=%ED%95%9C%EA%B8%80&a%3Db=1%262".utf8)))
    expectNoDifference(form.fields, [
      URLQueryItem(name: "full name", value: "Jürgen M+"),
      URLQueryItem(name: "q", value: "한글"),
      URLQueryItem(name: "a=b", value: "1&2"),
    ])
  }

  @Test(arguments: [
    "",
    "&&",
    "no field in it",
    "a=1&b=%4",
    "a=1&b=%zz",
    "discount=50%",
    "name=caf%E9",
    #"{"query":"a=b"}"#,
    "\n[\"a=b\"]",
    "<note to='Ann'/>",
  ])
  func `what can't be read as a form isn't one`(text: String) {
    #expect(FormBody(Data(text.utf8)) == nil)
  }

  @Test
  func `bytes that aren't UTF-8 and a body too long for rows aren't read`() {
    #expect(FormBody(Data([0x61, 0x3D, 0xE9])) == nil)
    let full = "a=" + String(repeating: "x", count: FormBody.longest - 2)
    #expect(FormBody(Data(full.utf8))?.fields.count == 1)
    #expect(FormBody(Data((full + "x").utf8)) == nil)
  }

  @Test
  func `Pretty shows a form as rows, and as its text while something is looked for in it`() async throws {
    let page = try await formPage("team=core+web&team=")
    guard case let .form(rows, text) = page.shownContent(isSearched: false) else {
      Issue.record("\(page.content)")
      return
    }
    expectNoDifference(rows, [KVRow(id: 0, key: "team", value: "core web"), KVRow(id: 1, key: "team", value: "")])
    #expect(text == "team=core+web&team=")
    #expect(page.isText)
    #expect(shownText(of: page, isSearched: true) == "team=core+web&team=")
  }

  @Test
  func `Raw, a form that can't be read and one that isn't whole are text`() async throws {
    let raw = try await formPage("a=1", mode: .raw)
    #expect(shownText(of: raw) == "a=1")
    let broken = try await formPage("a=1&b=%4")
    #expect(shownText(of: broken) == "a=1&b=%4")
    let start = try await formPage("a=1&b=2", isWhole: false)
    #expect(shownText(of: start) == "a=1&b=2")
  }

  private func formPage(
    _ text: String,
    mode: ResponseBodyMode = .pretty,
    isWhole: Bool = true,
  ) async throws -> BodyPage {
    let input = HTTPBodyInput(
      data: Data(text.utf8),
      contentType: .formUrlEncoded,
      contentTypeHeader: "application/x-www-form-urlencoded",
      contentEncodingHeader: nil,
      isWhole: isWhole,
    )
    let made = await input.open()?.body
    let body = try #require(made)
    #expect(body.text == text)
    let request = BodyRequest(
      subject: BodySubject(transactionID: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)), part: .request),
      endpoint: BodyEndpoint(part: .request, host: "api.example.com", route: "POST /login"),
      input: input,
      head: [],
      mode: mode,
      isDump: false,
    )
    return BodyPage(request, body, opening: .top)
  }

  private func shownText(of page: BodyPage, isSearched: Bool = false) -> String? {
    if case let .text(text) = page.shownContent(isSearched: isSearched) {
      return text
    }
    return nil
  }
}

@MainActor
struct HTTPBodyPreparationTests {
  private func input(_ text: String, type: ContentType = .json, encoding: String? = nil) -> HTTPBodyInput {
    HTTPBodyInput(data: Data(text.utf8), contentType: type, contentTypeHeader: nil, contentEncodingHeader: encoding)
  }

  @Test
  func `first layout reuses only the current small JSON document`() throws {
    let cache = SmallJSONBody()
    let first = input(#"{"id":1}"#)
    let json = try #require(cache.document(for: first)?.json)
    let repeatLayout = try #require(cache.document(for: first)?.json)
    #expect(json.fullHighlighted === repeatLayout.fullHighlighted)

    let replacement = try #require(cache.document(for: input(#"{"id":2}"#))?.json)
    #expect(replacement.source != json.source)
    #expect(cache.document(for: input(#"{"id":2}"#, encoding: "gzip")) == nil)
    #expect(cache.document(for: input(#"{"id":2}"#, type: .plainText)) == nil)
    #expect(cache.document(for: input("[" + String(repeating: " ", count: 511) + "]")) == nil)
    #expect(cache.document(for: input("{broken"))?.text == "{broken")
  }

  @Test
  func `unfolded JSON reuses highlighted text and keeps UTF-16 line starts`() async throws {
    let source = #"{"값":"한글👩‍💻","a":[1,2],"emoji":"🌿"}"#
    let prepared = await input(source, type: .binary).open()?.body
    let json = try #require(prepared?.json)
    #expect(json.source == JSONPrettyPrinter.prettyPrint(Data(source.utf8)))
    let (text, mapping, offsets) = JSONBodyView.Coordinator.buildDisplayed(prepared: json, folded: [])
    #expect(text === json.fullHighlighted)
    #expect(text.string == json.source)
    #expect(mapping == Array(json.rawLines.indices))
    #expect(offsets == lineStarts(in: text.string))
  }

  @Test
  func `folded spans preserve neighbouring lines nested counts and trailing commas`() async throws {
    let source = #"{"a":"🌿","b":[{"id":1},{"id":2}],"c":"텍스트","d":[3],"e":"끝"}"#
    let prepared = await input(source).open()?.body
    let json = try #require(prepared?.json)
    let first = try #require(json.rawLines.firstIndex { $0.contains("\"b\"") })
    let last = try #require(json.rawLines.firstIndex { $0.contains("\"d\"") })
    let (text, mapping, offsets) = JSONBodyView.Coordinator.buildDisplayed(
      prepared: json,
      folded: [first, first + 1, last],
    )
    #expect(json.foldRegions[0]?.childCount == 5)
    #expect(json.foldRegions[first]?.childCount == 2)
    #expect(json.foldRegions[first + 1]?.childCount == 1)
    #expect(text.string.contains("[ ← 2 → ],"))
    #expect(text.string.contains("[ ← 1 → ],"))
    #expect(text.string.contains("텍스트"))
    #expect(!text.string.contains("\"id\""))
    #expect(mapping == [0, 1, first, last - 1, last, json.rawLines.count - 2, json.rawLines.count - 1])
    #expect(offsets == lineStarts(in: text.string))
    let (root, rootMapping, rootOffsets) = JSONBodyView.Coordinator.buildDisplayed(prepared: json, folded: [0, first])
    #expect(root.string == "{ ← 5 → }")
    #expect(rootMapping == [0])
    #expect(rootOffsets == [0])
  }

  @Test
  func `empty malformed unsupported and non-UTF-8 bodies retain fallbacks`() async {
    let empty = await input("").open()?.body
    #expect(empty == nil)
    let invalid = await input("{broken").open()?.body
    #expect(invalid?.json == nil)
    #expect(invalid?.text == "{broken")
    let unsupported = await input("bytes", encoding: "not-supported").open()?.body
    #expect(unsupported?.decoded.status == .unsupported(["not-supported"]))
    #expect(unsupported?.text == nil)
    #expect(unsupported?.json == nil)
    let latin = HTTPBodyInput(
      data: Data([0x63, 0x61, 0x66, 0xE9]),
      contentType: .plainText,
      contentTypeHeader: "text/plain; charset=iso-8859-1",
      contentEncodingHeader: nil,
    )
    let result = await latin.open()?.body
    #expect(result?.text == "café")
  }

  @Test
  func `cancelled selection does not publish a prepared document`() async {
    let old = input(#"{"id":1}"#)
    let job = Task { @MainActor in
      await old.open() == nil
    }
    job.cancel()
    #expect(await job.value)
    let current = await input(#"{"id":2}"#).open()?.body
    #expect(current?.json?.source.contains("2") == true)
  }

  @Test
  func `raw modes decode gzip once and preserve original JSON and headers`() async throws {
    let wire = try #require(Data(base64Encoded: "H4sIAAAAAAAA/6tWqlKyMtRRSlSyMqoFANz3NgUNAAAA"))
    let input = HTTPBodyInput(
      data: wire,
      contentType: .json,
      contentTypeHeader: "application/json",
      contentEncodingHeader: "gzip",
    )
    let result = await input.open()?.body
    let bytes = try #require(result?.decoded.renderableData)
    #expect(result?.json != nil)
    let headers = ["HTTP/1.1 200 OK", "Content-Encoding: gzip", ""]
    let expected = headers.joined(separator: "\n") + "\n" + #"{"z":1,"a":2}"#
    let response = RawBodyInput(prefix: headers, source: .response(input))
    let body = RawBodyInput(prefix: headers, source: .decoded(bytes, "application/json"))
    #expect(await response.makeText() == expected)
    #expect(await body.makeText() == expected)
  }

  @Test
  func `raw response preserves header only and unsupported body summaries`() async {
    let prefix = ["HTTP/1.1 200 OK", ""]
    let empty = RawBodyInput(prefix: prefix, source: .response(input("")))
    let unsupported = RawBodyInput(prefix: prefix, source: .response(input("data", encoding: "not-supported")))
    #expect(await empty.makeText() == "HTTP/1.1 200 OK\n")
    #expect(await unsupported.makeText() == "HTTP/1.1 200 OK\n\n<4 bytes>")
  }

  @Test
  func `small JSON bounds wire size and nesting and rejects encoded data`() {
    let record = #"{"a":1}"#
    #expect(input(record).isSmallJSON)
    #expect(input("[" + String(repeating: " ", count: 510) + "]").isSmallJSON)
    #expect(!input("[" + String(repeating: " ", count: 511) + "]").isSmallJSON)
    #expect(!input(String(repeating: "[", count: 17) + String(repeating: "]", count: 17)).isSmallJSON)
    #expect(!input(record, type: .plainText).isSmallJSON)
    #expect(!input(record, encoding: "gzip").isSmallJSON)
    let gzip = HTTPBodyInput(
      data: Data([0x1F, 0x8B, 0x08]),
      contentType: .json,
      contentTypeHeader: "application/json",
      contentEncodingHeader: nil,
    )
    #expect(!gzip.isSmallJSON)
  }

  private func lineStarts(in text: String) -> [Int] {
    [0] + text.utf16.enumerated().compactMap { index, unit in unit == 10 ? index + 1 : nil }
  }
}
