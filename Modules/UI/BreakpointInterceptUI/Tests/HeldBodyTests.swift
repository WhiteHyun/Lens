import CodeEditorUI
import CustomDump
import Foundation
import ProxyEngine
import Testing
import zlib
@testable import BreakpointInterceptUI

@MainActor
struct HeldBodyTests {
  private nonisolated static let json = #"{"codec":"br"}"#

  private static func compressed(_ encoding: String, _ type: String = "application/json") throws -> BreakpointInterception {
    let body = try encoding == "br"
      ? #require(Data(base64Encoded: "jwaAeyJjb2RlYyI6ImJyIn0D"))
      : gzip(Data(json.utf8))
    return response(
      [("Content-Type", type), ("Content-Encoding", encoding), ("Content-Length", "\(body.count)"), ("X-Trace", "a")],
      body,
    )
  }

  private static func response(_ headers: [(String, String)], _ body: Data?) -> BreakpointInterception {
    .held(phase: .response, url: "/", headers: headers, body: body, statusCode: 200, statusMessage: "OK")
  }

  @Test(arguments: ["gzip", "br"])
  func `a compressed body opens on its text, and goes on as it was held until that is another one`(
    encoding: String
  ) throws {
    let held = try Self.compressed(encoding)
    let state = ResponseEditState(held)

    #expect(state.body.text == Self.json)
    #expect(state.body.format == .json)
    #expect(!state.isEdited)

    state.body.text += "\n"
    #expect(state.isEdited)
    state.body.text.removeLast()
    #expect(!state.isEdited)

    #expect(state.sent.body == held.body)
    expectNoDifference(lines(state.sent.headers), lines(held.headers))
    #expect(state.headerChanges.struck.isEmpty)
    #expect(state.isShownDecompressed)
    #expect(state.buildRawText()
      .hasSuffix("Content-Encoding: \(encoding)\r\nContent-Length: \(held.body?.count ?? 0)\r\nX-Trace: a\r\n\r\n\(Self.json)"))
  }

  @Test(arguments: ["gzip", "br"])
  func `an edited body goes on without the compression, and every tab says so`(encoding: String) throws {
    let held = try Self.compressed(encoding)
    let state = ResponseEditState(held)
    state.body.text = #"{"codec":"none"}"#

    let resolution = state.buildModifiedInterception(from: held)
    #expect(resolution.body == Data(#"{"codec":"none"}"#.utf8))
    #expect(!resolution.headers.contains { $0.0 == "Content-Encoding" })

    expectNoDifference(
      state.buildRawText().components(separatedBy: "\r\n"),
      ["HTTP/1.1 200 OK", "Content-Type: application/json", "Content-Length: 16", "X-Trace: a", "", #"{"codec":"none"}"#],
    )
    #expect(!state.isShownDecompressed)
    expectNoDifference(struckNames(in: state), ["Content-Encoding", "Content-Length"])
    expectNoDifference(state.headerChanges.added, ["Content-Length: 16"])
  }

  @Test
  func `an edited request leaves its checksums behind and keeps its credentials`() throws {
    let held = try BreakpointInterception.held(
      method: "POST",
      url: "/",
      headers: [
        ("Authorization", "Bearer a"),
        ("Digest", "SHA-256=old"),
        ("content-md5", "old"),
        ("Content-Encoding", "gzip"),
        ("Transfer-Encoding", "chunked"),
      ],
      body: gzip(Data("a=1".utf8)),
    )
    let state = RequestEditState(held)
    state.body.text = "a=2"

    expectNoDifference(lines(state.sent.headers), ["Authorization: Bearer a", "Content-Length: 3"])
    expectNoDifference(
      state.headers.filter { state.headerChanges.struck.contains($0.id) }.map(\.name),
      ["Digest", "content-md5", "Content-Encoding", "Transfer-Encoding"],
    )
    expectNoDifference(state.headerChanges.added, ["Content-Length: 3"])
  }

  @Test
  func `a header typed by hand goes on as it was typed`() throws {
    let state = try ResponseEditState(Self.compressed("gzip", "text/html; charset=euc-kr"))
    state.headers[0].value = "text/html; charset=iso-8859-1"
    state.headers[1].value = "x-lamp"
    state.addHeader()
    state.headers[4].name = "Digest"
    state.headers[4].value = "typed"
    state.body.text = "주문"

    expectNoDifference(lines(state.sent.headers), [
      "Content-Type: text/html; charset=iso-8859-1",
      "Content-Encoding: x-lamp",
      "Content-Length: 6",
      "X-Trace: a",
      "Digest: typed",
    ])
  }

  @Test
  func `an edited body stays in its charset while every character is in there`() throws {
    let type = "text/html; charset=euc-kr"
    let encoding = HTTPCharset.encoding(forContentTypeHeader: type)
    let held = try Self.response([("Content-Type", type)], #require("<b>주문</b>".data(using: encoding)))
    let state = ResponseEditState(held)
    #expect(state.body.text == "<b>주문</b>")

    state.body.text = "<b>취소</b>"
    #expect(state.sent.body == "<b>취소</b>".data(using: encoding))
    expectNoDifference(lines(state.sent.headers), ["Content-Type: text/html; charset=euc-kr", "Content-Length: 11"])

    state.body.text = "<b>취소 🙂</b>"
    #expect(state.sent.body == Data("<b>취소 🙂</b>".utf8))
    expectNoDifference(lines(state.sent.headers), ["Content-Type: text/html; charset=utf-8", "Content-Length: 18"])
    expectNoDifference(struckNames(in: state), ["Content-Type"])
    expectNoDifference(state.headerChanges.added, ["Content-Type: text/html; charset=utf-8", "Content-Length: 18"])
  }

  @Test
  func `a body that isn't in its charset keeps every byte around the edit`() throws {
    let type = "text/html; charset=euc-kr"
    let order = try #require("<b>주문</b>".data(using: HTTPCharset.encoding(forContentTypeHeader: type)))
    let page = order + Data([0x8C, 0x63])
    let state = ResponseEditState(Self.response([("Content-Type", type)], page))

    state.body.text = state.body.text.replacing("<b>", with: "<i>")
    #expect(state.sent.body == Data("<i>".utf8) + page.dropFirst(3))
    expectNoDifference(lines(state.sent.headers), ["Content-Type: \(type)", "Content-Length: \(page.count)"])
  }

  private nonisolated static let image: Data = .init([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0])

  @Test(arguments: [
    ("image/png", image),
    ("application/x-protobuf", Data([0x0A, 0x03, 0x61, 0x62, 0x63, 0x10, 0x01])),
    ("text/plain", Data([0, 1, 2, 0xFF])),
    ("application/octet-stream", Data([0x63, 0x61, 0x66, 0xE9])),
  ])
  func `a body that isn't text says so, and goes on until something is typed over it`(type: String, body: Data) {
    let held = Self.response([("Content-Type", type)], body)
    let state = ResponseEditState(held)

    #expect(state.body.held?.content == .binary)
    #expect(state.body.text.isEmpty)
    #expect(state.body.placeholder != nil)
    #expect(state.buildRawText().hasSuffix("\r\n\r\n<\(body.count) bytes>"))
    #expect(!state.isEdited)

    state.body.text = "text"
    #expect(state.body.placeholder == nil)
    #expect(state.sent.body == Data("text".utf8))

    state.body.text = ""
    #expect(!state.isEdited)
    #expect(state.sent.body == body)
  }

  @Test(arguments: [
    ("text/plain", "text\u{1}\u{2}\u{3}"),
    ("application/octet-stream", "plain"),
    ("image/svg+xml", "<svg/>"),
  ])
  func `text opens as text, whatever its type says`(type: String, text: String) {
    let state = ResponseEditState(Self.response([("Content-Type", type)], Data(text.utf8)))
    #expect(state.body.text == text)
  }

  @Test
  func `plain text under the name of a compression opens as text`() {
    let held = Self.response([("Content-Encoding", "gzip"), ("Content-Length", "14")], Data(Self.json.utf8))
    let state = ResponseEditState(held)

    #expect(state.body.text == Self.json)
    #expect(!state.isEdited)
    #expect(!state.isShownDecompressed)
    expectNoDifference(lines(state.sent.headers), lines(held.headers))

    state.body.text = "{}"
    expectNoDifference(lines(state.sent.headers), ["Content-Length: 2"])
  }

  @Test(arguments: [("lamp", image), ("gzip", Data([0x1F, 0x8B, 0x08, 0x00])), ("br", image)])
  func `a body that can't be decompressed says so and goes on as it was held`(
    encoding: String,
    body: Data,
  ) async {
    let held = Self.response([("Content-Type", "application/json"), ("Content-Encoding", encoding)], body)
    let state = ResponseEditState(held)
    await state.body.reading?.value

    #expect(state.body.held?.content == .compressed(encodings: encoding))
    #expect(state.body.text.isEmpty)
    #expect(state.body.placeholder != nil)
    #expect(!state.isEdited)
    #expect(state.sent.body == body)

    state.body.text = "{}"
    expectNoDifference(lines(state.sent.headers), ["Content-Type: application/json", "Content-Length: 2"])
  }

  @Test(arguments: [true, false])
  func `a long body is read after the message is shown`(isCompressed: Bool) async throws {
    let text = "[" + String(repeating: #"{"name":"Paper lamp"},"#, count: 20000) + "0]"
    let body = isCompressed ? try gzip(Data(text.utf8)) : Data(text.utf8)
    let held = Self.response(
      [("Content-Type", "application/json")] + (isCompressed ? [("Content-Encoding", "gzip")] : []),
      body,
    )
    let state = ResponseEditState(held)
    #expect(state.body.held == nil)
    #expect(state.body.format == .json)
    #expect(!state.isEdited)
    #expect(state.sent.body == body)

    await state.body.reading?.value
    #expect(state.body.text == text)
    #expect(state.body.format == .json)
    #expect(!state.isEdited)
    #expect(state.sent.body == body)
  }

  @Test(arguments: ["204", "304"])
  func `a status without a body sends none, and keeps the text for another one`(status: String) throws {
    let state = try ResponseEditState(Self.compressed("gzip"))
    state.body.text = "edited"
    state.statusCode = status

    #expect(state.sent.body == nil)
    expectNoDifference(struckNames(in: state), ["Content-Encoding", "Content-Length"])
    #expect(state.headerChanges.added.isEmpty)
    #expect(state.buildRawText().hasSuffix("X-Trace: a\r\n\r\n"))

    state.statusCode = "404"
    #expect(state.sent.body == Data("edited".utf8))
  }

  @Test
  func `the answer to a HEAD keeps its headers and has no body`() {
    let held = BreakpointInterception.held(
      phase: .response,
      method: "HEAD",
      url: "/",
      headers: [("Content-Encoding", "gzip"), ("Content-Length", "1042")],
      statusCode: 200,
      statusMessage: "OK",
    )
    let state = ResponseEditState(held)
    #expect(!state.start.allowsBody)

    state.statusMessage = "Fine"
    #expect(state.sent.body == nil)
    expectNoDifference(lines(state.sent.headers), lines(held.headers))
  }

  @Test
  func `an event stream keeps the framing it came with`() {
    let unframed = ResponseEditState(Self.response([("Content-Type", "text/event-stream")], nil))
    unframed.statusCode = "201"
    expectNoDifference(lines(unframed.sent.headers), ["Content-Type: text/event-stream"])

    let held = Self.response([("Transfer-Encoding", "chunked"), ("Content-Type", "text/event-stream")], nil)
    let state = ResponseEditState(held)
    state.headers[0].value = "identity"
    expectNoDifference(lines(state.sent.headers), lines(held.headers))
    expectNoDifference(struckNames(in: state), ["Transfer-Encoding"])
  }

  private func lines(_ headers: [(String, String)]) -> [String] {
    headers.map { "\($0.0): \($0.1)" }
  }

  private func struckNames(in state: ResponseEditState) -> [String] {
    state.headers.filter { state.headerChanges.struck.contains($0.id) }.map(\.name)
  }
}

func gzip(_ data: Data) throws -> Data {
  var file = try Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF]) + ((data as NSData).compressed(using: .zlib) as Data)
  let checksum = data.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
  for number in [UInt32(checksum), UInt32(data.count)] {
    withUnsafeBytes(of: number.littleEndian) { file.append(contentsOf: $0) }
  }
  return file
}
