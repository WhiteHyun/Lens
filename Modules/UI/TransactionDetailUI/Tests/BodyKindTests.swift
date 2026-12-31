import CoreGraphics
import CustomDump
import Foundation
import ProxyEngine
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import TransactionDetailUI

@MainActor
struct BodyKindTests {
  @Test(arguments: [ResponseBodyMode.pretty, .raw, .preview])
  func `an image is a picture with its size in pixels, and has no modes`(mode: ResponseBodyMode) async throws {
    let png = try PictureFile.data(.png, width: 64, height: 48)
    let page = try await bodyPage(png, "image/png", mode: mode)
    let image = try #require(page.image)
    #expect(image.width == 64)
    #expect(image.height == 48)
    #expect(page.modes == [])
    #expect(page.mode == .pretty)
    #expect(!page.isText)
    let label = HTTPBodyView.metaLabel(for: page.request.input, on: page)
    #expect(label.hasPrefix("image/png · 64×48 · "))
  }

  @Test
  func `a photo that lies on its side in the file is measured as it is seen`() async throws {
    let jpeg = try PictureFile.data(.jpeg, width: 64, height: 48, orientation: 6)
    let page = try await bodyPage(jpeg, "image/jpeg")
    let image = try #require(page.image)
    #expect(image.width == 48)
    #expect(image.height == 64)
    #expect(image.picture.width == 48)
    #expect(image.picture.height == 64)
  }

  @Test
  func `an image is as large as it is, or as its place`() throws {
    let png = try PictureFile.data(.png, width: 64, height: 48)
    let image = try #require(BodyImage(png))
    let host = NSHostingController(rootView: BodyImageView(image: image))
    #expect(host.sizeThatFits(in: CGSize(width: 400, height: 300)) == CGSize(width: 64, height: 48))
    #expect(host.sizeThatFits(in: CGSize(width: 32, height: 24)) == CGSize(width: 32, height: 24))
  }

  @Test
  func `an image that isn't whole is bytes`() async throws {
    let png = try PictureFile.data(.png, width: 64, height: 48)
    let jpeg = try PictureFile.data(.jpeg, width: 64, height: 48)
    let arriving = try await bodyPage(png, "image/png", isOver: false)
    let shorter = try await bodyPage(png, "image/png", length: png.count + 1)
    let cutPNG = try await bodyPage(png.dropLast(12), "image/png")
    let cutJPEG = try await bodyPage(jpeg.dropLast(2), "image/jpeg")
    let start = try await bodyPage(png.prefix(9), "image/png")
    for page in [arriving, shorter, cutPNG, cutJPEG, start] {
      #expect(hexDump(of: page) != nil)
      #expect(page.modes == [])
    }
    let whole = try await bodyPage(png, "image/png", length: png.count)
    #expect(whole.image != nil)
  }

  @Test
  func `a GIF without its end is bytes`() throws {
    let gif = try PictureFile.data(.gif, width: 64, height: 48)
    #expect(BodyImage(gif) != nil)
    #expect(BodyImage(gif + Data([0x00, 0x00])) != nil)
    #expect(BodyImage(gif.dropLast()) == nil)
  }

  @Test
  func `a photo ends where its own pixels do`() throws {
    let jpeg = try PictureFile.data(.jpeg, width: 64, height: 48)
    let film = Data([0xFF, 0xDA, 0x00, 0x01])
    #expect(BodyImage(jpeg + film) != nil)

    var cut = jpeg.prefix(2)
    cut.append(Data([0xFF, 0xE2, 0x00, 0x06, 0xFF, 0xDA, 0xFF, 0xD9]))
    cut.append(jpeg.dropFirst(2).dropLast(2))
    #expect(BodyImage(cut) == nil)
  }

  @Test
  func `WebP, HEIC and AVIF files are as long as they say`() {
    var webP = Data("RIFF".utf8)
    webP.append(Data([12, 0, 0, 0]))
    webP.append(Data("WEBPVP8 ".utf8))
    webP.append(Data([0, 0, 0, 0]))
    #expect(BodyImage.isWhole(webP, type: UTType.webP.identifier))
    #expect(!BodyImage.isWhole(webP.dropLast(), type: UTType.webP.identifier))

    var heic = Data([0, 0, 0, 12])
    heic.append(Data("ftypheic".utf8))
    heic.append(Data([0, 0, 0, 1]))
    heic.append(Data("mdat".utf8))
    heic.append(Data([0, 0, 0, 0, 0, 0, 0, 20, 1, 2, 3, 4]))
    #expect(BodyImage.isWhole(heic, type: UTType.heic.identifier))
    #expect(!BodyImage.isWhole(heic.dropLast(), type: UTType.heic.identifier))
    var open = heic
    open.append(Data([0, 0, 0, 0]))
    open.append(Data("free".utf8))
    #expect(BodyImage.isWhole(open, type: UTType.heic.identifier))
  }

  @Test
  func `an image with too many pixels isn't read`() throws {
    let height = 8000
    let most = BodyImage.mostPixels / height
    let large = try PictureFile.data(.png, width: most + 1, height: height)
    #expect(BodyImage(large) == nil)
  }

  @Test
  func `a very large image is kept smaller than it says`() throws {
    let png = try PictureFile.data(.png, width: BodyImage.longestSide * 2, height: 64)
    let image = try #require(BodyImage(png))
    #expect(image.width == BodyImage.longestSide * 2)
    #expect(image.picture.width == BodyImage.longestSide)
  }

  @Test
  func `a text sent as an image is text`() async throws {
    let page = try await bodyPage(Data("Not Found".utf8), "image/png")
    #expect(shownText(of: page) == "Not Found")
    #expect(page.modes == [.pretty, .raw])
  }

  @Test(arguments: ["application/x-protobuf", "application/octet-stream", nil])
  func `bytes that aren't text are hex, and have no modes`(type: String?) async throws {
    let page = try await bodyPage(Data([0x0A, 0x04, 0x4C, 0x65, 0x6E, 0x73, 0x10, 0x00, 0xFF]), type)
    let dump = try #require(hexDump(of: page))
    #expect(dump.text == "00000000: 0a 04 4c 65 6e 73 10 00 ff  ..Lens...")
    #expect(page.modes == [])
    #expect(!page.isText)
  }

  @Test
  func `a file that only begins as text is bytes`() async throws {
    let start = Data(("%PDF-1.7\n" + String(repeating: "/Type /Page\n", count: 200)).utf8)
    let file = try await bodyPage(start + Data([0x00, 0xE2, 0x9C]), "application/pdf")
    #expect(hexDump(of: file)?.length == start.count + 3)
    let text = try await bodyPage(start, "application/pdf")
    #expect(shownText(of: text) != nil)
  }

  @Test(arguments: ["text/plain", nil])
  func `Korean without its charset is still text`(type: String?) async throws {
    let page = try await bodyPage(Data([0xB0, 0xA1, 0xB3, 0xAA]), type)
    #expect(shownText(of: page) != nil)
    #expect(page.modes == [.pretty, .raw])
  }

  @Test
  func `JSON sent as bytes is still JSON`() async throws {
    let page = try await bodyPage(Data(#"{"a":1}"#.utf8), "application/octet-stream")
    guard case .json = page.content else {
      Issue.record("\(page.content)")
      return
    }
    #expect(page.modes == [.pretty, .raw])
  }

  @Test
  func `SVG and HTML are as before`() async throws {
    let svg = try await bodyPage(Data("<svg/>".utf8), "image/svg+xml")
    #expect(shownText(of: svg) == "<svg/>")
    #expect(svg.modes == [.pretty, .raw])
    let html = try await bodyPage(Data("<p>a</p>".utf8), "text/html")
    #expect(shownText(of: html) == "<p>a</p>")
    #expect(html.modes == [.pretty, .raw, .preview])
  }

  @Test
  func `the names of a multipart body's parts can be read, whatever is in them`() async throws {
    var body = Data("--x\r\nContent-Disposition: form-data; name=\"avatar\"\r\n\r\n".utf8)
    body.append(Data([0x00, 0x01, 0xFF]))
    body.append(Data("\r\n--x--".utf8))
    let page = try await bodyPage(body, "multipart/form-data; boundary=x")
    #expect(shownText(of: page)?.contains("name=\"avatar\"") == true)
    #expect(page.modes == [.pretty, .raw])
  }

  @Test
  func `the Raw text of a response has only the size of what isn't text`() async throws {
    let png = try PictureFile.data(.png, width: 64, height: 48)
    let head = ["HTTP/1.1 200 OK", "Content-Type: image/png", ""]
    let image = RawBodyInput(prefix: head, source: .response(bodyInput(png, "image/png")))
    #expect(await image.makeText() == head.joined(separator: "\n") + "\n<\(png.count) bytes>")
    let bytes = RawBodyInput(prefix: head, source: .response(bodyInput(Data([0x00, 0x01, 0x02]), nil)))
    #expect(await bytes.makeText()?.hasSuffix("\n<3 bytes>") == true)
    let text = RawBodyInput(prefix: head, source: .response(bodyInput(Data("a,b".utf8), "text/csv")))
    #expect(await text.makeText()?.hasSuffix("\na,b") == true)
  }

  private func bodyInput(_ bytes: Data, _ type: String?, length: Int? = nil, isOver: Bool = true) -> HTTPBodyInput {
    var headers = [(String, String)]()
    if let type {
      headers.append(("Content-Type", type))
    }
    if let length {
      headers.append(("content-length", String(length)))
    }
    return HTTPBodyInput(bytes, headers: headers, contentType: ContentType(from: type), isOver: isOver)
  }

  private func bodyPage(
    _ bytes: Data,
    _ type: String?,
    length: Int? = nil,
    isOver: Bool = true,
    mode: ResponseBodyMode = .pretty,
  ) async throws -> BodyPage {
    let input = bodyInput(bytes, type, length: length, isOver: isOver)
    let made = await input.open()?.body
    let body = try #require(made)
    let id = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
    let request = BodyRequest(
      subject: BodySubject(transactionID: id, part: .response),
      endpoint: BodyEndpoint(part: .response, host: "api.example.com", route: "GET /files"),
      input: input,
      head: [],
      mode: mode,
      isDump: false,
    )
    return BodyPage(request, body, opening: .top)
  }

  private func shownText(of page: BodyPage) -> String? {
    if case let .text(text) = page.content {
      return text
    }
    return nil
  }

  private func hexDump(of page: BodyPage) -> HexDump? {
    if case let .binary(dump) = page.content {
      return dump
    }
    return nil
  }
}

struct HexDumpTests {
  @Test
  func `bytes are written 16 in a line, with their letters under each other`() {
    let dump = HexDump(Data("Lens writes 16. \u{0}\u{7F}é".utf8))
    expectNoDifference(dump.text.components(separatedBy: "\n"), [
      "00000000: 4c 65 6e 73 20 77 72 69 74 65 73 20 31 36 2e 20  Lens writes 16. ",
      "00000010: 00 7f c3 a9                                      ....",
    ])
    #expect(dump.shownLength == 20)
    #expect(dump.length == 20)
  }

  @Test
  func `only the first 4 KB of a body are written, and it says how much there is`() {
    let dump = HexDump(Data(repeating: 0x41, count: 1_200_000))
    #expect(dump.text.split(separator: "\n").count == 256)
    #expect(dump.text.hasSuffix(String(repeating: "A", count: 16)))
    #expect(dump.shownLength == 4096)
    #expect(dump.length == 1_200_000)
    #expect(HexDump(Data(repeating: 0x41, count: 4096)).shownLength == 4096)
  }

  @Test
  func `a slice is counted from its own start`() {
    let bytes = Data([0x00, 0x01, 0x4C, 0x65])
    #expect(HexDump(bytes.dropFirst(2)) == HexDump(Data([0x4C, 0x65])))
    #expect(HexDump(Data()).text.isEmpty)
  }
}
