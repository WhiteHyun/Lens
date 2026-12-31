import Foundation
import Testing
@testable import ProxyEngine

struct MultipartFormDataTests {
  private let header = "multipart/form-data; boundary=----LensBoundary7MA4"

  private func body(_ lines: [String]) -> Data {
    Data(lines.joined(separator: "\r\n").utf8)
  }

  private func content(_ part: MultipartFormData.Part, in body: Data) -> String? {
    String(data: body.subdata(in: part.range), encoding: .utf8)
  }

  @Test
  func `fields and a file come out as parts, with where their content is`() throws {
    let body = body([
      "------LensBoundary7MA4",
      #"Content-Disposition: form-data; name="email""#,
      "",
      "user@example.com",
      "------LensBoundary7MA4",
      #"Content-Disposition: form-data; name="avatar"; filename="me.png""#,
      "Content-Type: image/png",
      "",
      "PNGDATA",
      "------LensBoundary7MA4--",
      "",
    ])

    let multipart = try #require(MultipartFormData(body, contentTypeHeader: header))

    #expect(multipart.isComplete)
    #expect(multipart.parts.map(\.name) == ["email", "avatar"])
    #expect(multipart.parts.map(\.filename) == [nil, "me.png"])
    #expect(multipart.parts.map(\.contentType) == [nil, "image/png"])
    #expect(multipart.parts.map { content($0, in: body) } == ["user@example.com", "PNGDATA"])
  }

  @Test
  func `content keeps its own line breaks and anything that only looks like the boundary`() throws {
    let body = body([
      "------LensBoundary7MA4",
      #"Content-Disposition: form-data; name="note""#,
      "",
      "first",
      "------LensBoundary7MA4extra",
      "",
      "last",
      "------LensBoundary7MA4--",
    ])

    let multipart = try #require(MultipartFormData(body, contentTypeHeader: header))

    #expect(multipart.parts.count == 1)
    #expect(content(multipart.parts[0], in: body) == "first\r\n------LensBoundary7MA4extra\r\n\r\nlast")
  }

  @Test
  func `bare LF line ends, a preamble and a quoted boundary are read too`() throws {
    let body = Data(
      "ignored preamble\n--b 1\nContent-Disposition: form-data; name=a\n\nA\n--b 1\nContent-Disposition: form-data; name=b\n\n\n--b 1--\n"
        .utf8
    )

    let multipart = try #require(MultipartFormData(body, contentTypeHeader: #"Multipart/Form-Data; Boundary="b 1""#))

    #expect(multipart.isComplete)
    #expect(multipart.parts.map(\.name) == ["a", "b"])
    #expect(multipart.parts.map { content($0, in: body) } == ["A", ""])
  }

  @Test
  func `a part with no headers is still a part`() throws {
    let body = body(["--x", "", "bare", "--x--"])

    let multipart = try #require(MultipartFormData(body, contentTypeHeader: "multipart/form-data; boundary=x"))

    #expect(multipart.parts == [MultipartFormData.Part(range: 7 ..< 11)])
  }

  @Test
  func `file names keep escaped quotes, Windows paths and the UTF-8 form`() throws {
    let body = body([
      "--x",
      #"Content-Disposition: form-data; name="a"; filename="say \"hi\"; ok.txt""#,
      "",
      "1",
      "--x",
      #"Content-Disposition: form-data; name="b"; filename="C:\Users\me\photo.png""#,
      "",
      "2",
      "--x",
      #"content-disposition: form-data; name="c"; filename="fallback.png"; filename*=UTF-8''%EC%82%AC%EC%A7%84.png"#,
      "",
      "3",
      "--x--",
    ])

    let multipart = try #require(MultipartFormData(body, contentTypeHeader: "multipart/form-data; boundary=x"))

    #expect(multipart.parts.map(\.filename) == [#"say "hi"; ok.txt"#, #"C:\Users\me\photo.png"#, "사진.png"])
  }

  @Test
  func `a body that stops before its closing boundary gives what it has`() throws {
    let whole = body([
      "--x",
      #"Content-Disposition: form-data; name="a""#,
      "",
      "A",
      "--x",
      #"Content-Disposition: form-data; name="file"; filename="big.bin""#,
      "",
      "0123456789",
      "--x--",
    ])
    let cutInContent = whole.prefix(whole.count - 12)
    let cutInHeaders = whole.prefix(70)

    let inContent = try #require(MultipartFormData(Data(cutInContent), contentTypeHeader: "multipart/form-data; boundary=x"))
    #expect(!inContent.isComplete)
    #expect(inContent.parts.map(\.name) == ["a", "file"])
    #expect(inContent.parts.last.flatMap { content($0, in: whole) } == "01234")

    let inHeaders = try #require(MultipartFormData(Data(cutInHeaders), contentTypeHeader: "multipart/form-data; boundary=x"))
    #expect(!inHeaders.isComplete)
    #expect(inHeaders.parts.map(\.name) == ["a"])
  }

  @Test
  func `ranges count from the start of the body, also for a slice of other data`() throws {
    let body = body(["--x", #"Content-Disposition: form-data; name="a""#, "", "value", "--x--"])
    let slice = (Data("padding".utf8) + body).dropFirst(7)

    let multipart = try #require(MultipartFormData(slice, contentTypeHeader: "multipart/form-data; boundary=x"))

    #expect(multipart == MultipartFormData(body, contentTypeHeader: "multipart/form-data; boundary=x"))
    #expect(multipart.parts.first.flatMap { content($0, in: body) } == "value")
  }

  @Test
  func `no boundary in the header, or none in the body, is not multipart`() {
    let body = body(["--x", #"Content-Disposition: form-data; name="a""#, "", "A", "--x--"])

    #expect(MultipartFormData(body, contentTypeHeader: "multipart/form-data") == nil)
    #expect(MultipartFormData(body, contentTypeHeader: nil) == nil)
    #expect(MultipartFormData(body, contentTypeHeader: "multipart/form-data; boundary=other") == nil)
    #expect(MultipartFormData(Data(), contentTypeHeader: "multipart/form-data; boundary=x") == nil)
  }

  @Test
  func `a part in the middle whose headers never end is not multipart`() {
    let body = body(["--x", #"Content-Disposition: form-data; name="a""#, "--x", "", "B", "--x--"])

    #expect(MultipartFormData(body, contentTypeHeader: "multipart/form-data; boundary=x") == nil)
  }

  @Test
  func `a part is text by its Content-Type, or by its bytes when it has none`() {
    let text = Data("hello".utf8)
    let bytes = Data([0x00, 0x01, 0x02, 0xFF, 0x00, 0x00])
    func part(_ contentType: String?) -> MultipartFormData.Part {
      MultipartFormData.Part(contentType: contentType, range: 0 ..< 1)
    }

    #expect(part(nil).isTextual(text))
    #expect(!part(nil).isTextual(bytes))
    #expect(part("application/json").isTextual(bytes))
    #expect(part("text/plain; charset=euc-kr").isTextual(text))
    #expect(!part("image/png").isTextual(text))
    #expect(!part("application/octet-stream").isTextual(text))
    #expect(!part("application/pdf").isTextual(text))
    #expect(!part("multipart/mixed; boundary=y").isTextual(text))
  }
}

extension MultipartFormDataTests {
  @Test
  func `a boundary quoted after a space is read without its quotes`() {
    #expect(MultipartFormData.boundary(inContentTypeHeader: #"multipart/form-data; boundary= "x y""#) == "x y")
    #expect(MultipartFormData.boundary(inContentTypeHeader: "multipart/form-data; boundary = x") == "x")
  }

  @Test
  func `an empty form is multipart with no parts`() {
    let expected = MultipartFormData(parts: [], isComplete: true)

    #expect(MultipartFormData(Data("--x--\r\n".utf8), contentTypeHeader: "multipart/form-data; boundary=x") == expected)
    #expect(MultipartFormData(Data("--x\r\n--x--\r\n".utf8), contentTypeHeader: "multipart/form-data; boundary=x") == expected)
  }
}
